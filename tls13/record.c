#include "cache.h"
#include <moonbit.h>

static void release_cache(void *p) {
  Cache *c = p;
  hio_identity_free(c->id);
  c->id = NULL;
}
MOONBIT_FFI_EXPORT void *tls13_cache(void) {
  Cache *c = moonbit_make_external_object(release_cache, sizeof *c);
  memset(c, 0, sizeof *c);
  return c;
}
MOONBIT_FFI_EXPORT void *tls13_sni_cache(void) {
  Cache *c = tls13_cache();
  c->dynamic = 1;
  return c;
}
MOONBIT_FFI_EXPORT int hio_is_dynamic(void *cache) { return ((Cache *)cache)->dynamic; }
static moonbit_bytes_t name_bytes(const char *name) {
  size_t n = strlen(name);
  moonbit_bytes_t bytes = moonbit_make_bytes(n, 0);
  memcpy(bytes, name, n);
  return bytes;
}
MOONBIT_FFI_EXPORT moonbit_bytes_t tls13_normalize_sni(const u8 *host, int n) {
  char name[254];
  return hio_normalize_sni(view(host, n), name) ? name_bytes(name) : moonbit_make_bytes(0, 0);
}

typedef struct {
  Handshake *hs;
  Traffic tx, rx;
  int h2, hybrid;
  Cache *context;
  Buf input, output, messages;
  int reply, waiting;
  int server, offer_h2, stage, ready, failed, closed, verify, tx_kernel, rx_kernel, fd;
  char host[256];
  TrustStore *ca;
} Session;
static int post_handshake(Session *, View);
#ifdef __linux__
#include "ktls_linux.h"
#include "ktls_diag_linux.h"
#else
#include "ktls_none.h"
#endif
// Two bits per direction. 0 userspace, 1 kTLS SW, 2 NIC, 3 kTLS unknown.
MOONBIT_FFI_EXPORT int tls13_record_paths(Session *s) {
  if (!s->ready || s->closed || s->failed)
    return -1;
#ifdef __linux__
  if (s->tx_kernel || s->rx_kernel) {
    int mode = kernel_paths(s->fd);
    int tx = mode & 3, rx = (mode >> 2) & 3;
    return (s->tx_kernel ? (tx ? tx : 3) : 0) | (s->rx_kernel ? ((rx ? rx : 3) << 2) : 0);
  }
#endif
  return 0;
}
static void drop_handshake(Session *s) {
  if (s->hs) {
    hio_wipe(s->hs, sizeof *s->hs);
    free(s->hs);
    s->hs = NULL;
  }
  hio_release_trust(s->ca);
  s->ca = NULL;
}
static void cleanup(void *p) {
  Session *s = p;
  if (s->context)
    moonbit_decref(s->context);
  drop_handshake(s);
  clear_buf(&s->input);
  if (s->output.fixed)
    moonbit_decref(s->output.p);
  else
    clear_buf(&s->output);
  clear_buf(&s->messages);
  hio_wipe(s, sizeof *s);
  s->closed = 1;
  s->fd = -1;
}
MOONBIT_FFI_EXPORT void tls13_close(void *p) { cleanup(p); }
static Session *make(void) {
  Session *s = moonbit_make_external_object(cleanup, sizeof *s);
  memset(s, 0, sizeof *s);
  s->fd = -1;
  return s;
}
static void nonce(const Traffic *t, u8 *iv) {
  memset(iv, 0, 4);
  hio_put64(iv + 4, t->seq);
  for (int i = 0; i < 12; i++)
    iv[i] ^= t->iv[i];
}
// Copy a prefix of the input views directly into records. A view may span
// records and a record may contain bytes from more than one view.
static int emit_views(Session *s, Traffic *t, int type, View *src, size_t size) {
  Buf *b = &s->output;
  if (b->fixed) {
    // Multiple writes before take_output need a growable, coalesced flight.
    Buf prior = *b;
    *b = (Buf){0};
    append(b, prior.p, prior.n);
    moonbit_decref(prior.p);
  } else if (type == 23 && !b->p) {
    // An application write is normally taken immediately. Seal directly
    // into its final MoonBit Bytes, including the per-record overhead.
    size_t cap = size + 22 * ((size + 16383) / 16384);
    *b = (Buf){moonbit_make_bytes_raw((int)cap), 0, cap, 0, 1};
  }
  while (size) {
    size_t n = size < 16384 ? size : 16384, pos = b->n;
    put(b, t ? 23 : type, 1);
    put(b, 0x303, 2);
    put(b, n + (t ? 17 : 0), 2);
    size_t left = n;
    while (left) {
      if (!src->n) {
        src++;
        continue;
      }
      size_t part = src->n < left ? src->n : left;
      append(b, src->p, part);
      src->p += part;
      src->n -= part;
      left -= part;
    }
    if (t) {
      put(b, type, 1);
      append(b, (const u8[16]){0}, 16);
      if (b->bad || t->seq >= (1ULL << 24))
        return 0;
      u8 iv[12];
      nonce(t, iv);
      t->seq++;
      hio_seal(&t->aes, iv, b->p + pos, 5, b->p + pos + 5, n + 1);
    }
    if (b->bad)
      return 0;
    size -= n;
  }
  return 1;
}
static int emit(Session *s, Traffic *t, int type, const u8 *bytes, size_t size) {
  View src = view(bytes, size);
  return emit_views(s, t, type, &src, size);
}
#include "key_update.h"
Identity *hio_current_identity(void *cache) {
  Identity *id = ((Cache *)cache)->id;
  int64_t now = time(NULL);
  return id && id->not_before <= now && now < id->not_after ? id : NULL;
}
// Prepare and validate the whole replacement before changing the shared slot.
int hio_install_identity(Cache *c, Identity *next) {
  if (!next)
    return 0;
  int64_t now = time(NULL);
  if (c->dynamic || now < next->not_before || now >= next->not_after) {
    hio_identity_free(next);
    return 0;
  }
  Identity *old = c->id;
  c->id = next;
  hio_identity_free(old);
  return 1;
}
MOONBIT_FFI_EXPORT int64_t tls13_not_after(Cache *c) { return c->id ? c->id->not_after : 0; }
MOONBIT_FFI_EXPORT int64_t tls13_not_before(Cache *c) { return c->id ? c->id->not_before : 0; }
MOONBIT_FFI_EXPORT void *tls13_new_server(Cache *cache, int h2) {
  Session *s = make();
  s->server = 1;
  s->offer_h2 = h2;
  s->context = cache;
  s->failed = !cache->id && !cache->dynamic;
  return s;
}
MOONBIT_FFI_EXPORT void *tls13_new_client(const char *host, const char *sni, void *ca, int verify) {
  Session *s = make();
  if (strlen(host) >= sizeof s->host || strlen(sni) > 255) {
    s->failed = 1;
    return s;
  }
  strcpy(s->host, host);
  s->ca = verify ? hio_retain_trust(ca) : NULL;
  s->verify = verify;
  Buf b = {0};
  s->hs = calloc(1, sizeof *s->hs);
  if (!s->hs) {
    s->failed = 1;
    return s;
  }
  hio_client_hello(s->hs, sni, &b);
  if (b.bad || !emit(s, NULL, 22, b.p, b.n))
    s->failed = 1;
  clear_buf(&b);
  return s;
}
MOONBIT_FFI_EXPORT int tls13_feed(Session *s, const u8 *data, int off, int n) {
  if (s->closed || s->failed || s->rx_kernel || n < 0 || off < 0)
    return 0;
  append(&s->input, data + off, n);
  if (s->input.bad)
    s->failed = 1;
  return !s->failed;
}
MOONBIT_FFI_EXPORT moonbit_bytes_t tls13_take(Session *s) {
  Buf *b = &s->output;
  if (b->fixed && b->n == b->cap) {
    moonbit_bytes_t bytes = b->p;
    *b = (Buf){0};
    return bytes;
  }
  moonbit_bytes_t bytes = moonbit_make_bytes(b->n, 0);
  if (b->n)
    memcpy(bytes, b->p, b->n);
  if (b->fixed)
    moonbit_decref(b->p);
  clear_buf(b);
  return bytes;
}
MOONBIT_FFI_EXPORT int tls13_h2(Session *s) { return s->ready && s->h2; }
MOONBIT_FFI_EXPORT int tls13_ok(Session *s) { return !s->closed && !s->failed; }
static int server_start(Session *s, Cache *context, View hello) {
  Buf sh = {0}, resp = {0};
  Identity *id = hio_current_identity(context);
  s->hs = calloc(1, sizeof *s->hs);
  int ok = id && s->hs &&
           hio_server_flight(s->hs, id, hello, s->offer_h2, view(NULL, 0), NULL, &sh, &resp) &&
           emit(s, NULL, 22, sh.p, sh.n) && emit(s, &s->hs->hs_tx, 22, resp.p, resp.n);
  moonbit_decref(s->context);
  s->context = NULL;
  clear_buf(&sh);
  clear_buf(&resp);
  if (ok)
    s->stage = 1;
  return ok;
}
MOONBIT_FFI_EXPORT moonbit_bytes_t tls13_requested_name(Session *s) { return name_bytes(s->host); }
MOONBIT_FFI_EXPORT int tls13_select_certificate(Session *s, Cache *context) {
  if (!s->waiting || s->failed || s->closed)
    return 0;
  s->waiting = 0;
  // Borrow the chosen credentials for this synchronous flight only.
  s->failed = !server_start(s, context, view(s->messages.p, s->messages.n));
  s->messages.n = 0;
  return !s->failed;
}
static int dispatch(Session *s, View msg) {
  Handshake *h = s->hs;
  if (s->server) {
    if (s->stage == 0)
      return server_start(s, s->context, msg);
    if (!hio_check_finished(h, msg))
      return 0;
    s->ready = 1;
  } else {
    Buf finished = {0};
    int ok = hio_client_step(h, s->stage, msg, s->verify, s->host, s->ca, &finished);
    if (ok && finished.n) {
      ok = emit(s, &h->hs_tx, 22, finished.p, finished.n);
      s->ready = ok;
    }
    clear_buf(&finished);
    if (!ok)
      return 0;
    s->stage++;
  }
  if (s->ready) {
    s->tx = h->tx;
    s->rx = h->rx;
    s->h2 = h->h2;
    s->hybrid = h->hybrid;
    drop_handshake(s);
  }
  return 1;
}
static int handshake_data(Session *s, View body) {
  Buf *b = &s->messages;
  append(b, body.p, body.n);
  if (b->bad || b->n > 98304)
    return 0;
  while (b->n >= 4) {
    size_t size = (hio_be32(b->p) & 0xffffff) + 4;
    if (size > 65536)
      return 0;
    if (size > b->n)
      break;
    if (!s->stage && size != b->n)
      return 0;
    if (s->server && !s->stage && s->context->dynamic) {
      // Keep the exact handshake bytes until selection for the transcript.
      s->waiting = hio_client_sni(view(b->p, size), s->host);
      return s->waiting;
    }
    if (!dispatch(s, view(b->p, size)))
      return 0;
    consume(b, size);
    if (s->ready && b->n)
      return 0;
  }
  return 1;
}
// Return the next complete application record, 0 on close, -1 on pending
// input, -2 when a handshake flight needs flushing, and -3 on fatal errors.
static int pump(Session *s, u8 *out, int cap) {
  Buf *b = &s->input;
  if (s->closed || s->failed)
    return -3;
  while (b->n >= 5) {
    u8 *p = b->p;
    int type = p[0];
    size_t n = ((unsigned)p[3] << 8) | p[4], wire = n + 5;
    if (!n || n > 16640 || p[1] != 3 || p[2] > 3)
      return -3;
    if (b->n < wire)
      break;
    if (type == 20 && !s->ready && n == 1 && p[5] == 1) {
      consume(b, wire);
      continue;
    }
    if (s->ready || s->stage) {
      Traffic *t = s->ready ? &s->rx : &s->hs->hs_rx;
      if (type != 23 || p[2] != 3 || n < 17 || t->seq >= (1ULL << 24))
        return -3;
      u8 iv[12];
      nonce(t, iv);
      n -= 16;
      if (!hio_open(&t->aes, iv, p, 5, p + 5, n))
        return -3;
      t->seq++;
      while (n && p[4 + n] == 0)
        n--;
      if (!n)
        return -3;
      type = p[4 + n];
      n--;
    }
    if (n > 16384)
      return -3;
    if (type == 21) {
      if (s->ready && n == 2 && p[6] == 0) {
        s->closed = 1;
        return 0;
      }
      return -3;
    }
    if (!s->ready) {
      if (type != 22 || !n || !handshake_data(s, view(p + 5, n)))
        return -3;
      consume(b, wire);
      if (s->ready) {
        clear_buf(&s->messages);
        if (!b->n)
          clear_buf(b);
      }
      if (s->ready || s->output.n || s->waiting)
        return -2;
    } else if (type == 23) {
      if (s->messages.n || n > (size_t)cap)
        return -3;
      if (n)
        memcpy(out, p + 5, n);
      consume(b, wire);
      if (n)
        return (int)n;
    } else if (type == 22 && n) {
      int rc = post_handshake(s, view(p + 5, n));
      consume(b, wire);
      if (rc != -4)
        return rc;
    } else
      return -3;
  }
  return -1;
}
MOONBIT_FFI_EXPORT int tls13_step(Session *s) {
  if (s->failed || s->closed)
    return -1;
  if (s->output.n)
    return 2;
  if (s->ready)
    return 0;
  if (s->waiting)
    return 3;
  int rc = pump(s, NULL, 0);
  if (rc == -3) {
    s->failed = 1;
    return -1;
  }
  return s->waiting ? 3 : s->output.n ? 2 : s->ready ? 0 : 1;
}
// A burst must not pin its largest feed allocation on an idle connection.
// Use libc's bulk zeroing before free. The volatile call keeps the wipe
// observable without imposing a volatile store on every individual byte.
static void release_bulk(Buf *b) {
  if (b->n || b->cap < 4096)
    return;
  void *(*volatile wipe)(void *, int, size_t) = memset;
  wipe(b->p, 0, b->cap);
  free(b->p);
  *b = (Buf){0};
}
MOONBIT_FFI_EXPORT int tls13_read(Session *s, u8 *out, int cap) {
  if (!s->ready || cap < 16384 || s->failed)
    return -3;

  if (s->reply)
    return -2;
  int rc;
  do
    rc = s->rx_kernel ? kernel_read(s, out, cap) : pump(s, out, cap);
  while (rc == -4);
  release_bulk(&s->input);
  release_bulk(&s->messages);
  if (rc == -3)
    s->failed = 1;
  return rc;
}
static int write_application(Session *s, View *src, size_t size) {
  if (!s->ready || s->failed || s->closed || s->reply || s->tx_kernel || !size)
    return 0;
  int n = size > 65536 ? 65536 : (int)size;
  if (!emit_views(s, &s->tx, 23, src, n)) {
    s->failed = 1;
    return 0;
  }
  return n;
}
MOONBIT_FFI_EXPORT int tls13_write(Session *s, const u8 *p, int off, int size) {
  if (off < 0 || size <= 0)
    return 0;
  View src = view(p + off, size);
  return write_application(s, &src, size);
}
MOONBIT_FFI_EXPORT int tls13_writev(Session *s, const u8 *head, int ho, int hn,
                                   const u8 *body, int bo, int bn, const u8 *tail, int to, int tn) {
  View src[] = {view(head + ho, hn), view(body + bo, bn), view(tail + to, tn)};
  return write_application(s, src, (size_t)hn + bn + tn);
}
MOONBIT_FFI_EXPORT int tls13_hybrid(Session *s) { return s->ready && s->hybrid; }
