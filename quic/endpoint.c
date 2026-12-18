#include "key_phase.h"
#include "scheduler.h"
#include <moonbit.h>
// All handles are owned by the same event loop. The endpoint retains
// outstanding STREAM frames after the application releases its handle.
typedef struct {
  Listener *l;
  Conn *c;
  Stream *s;
} Handle;
static void release(void *ptr) {
  Handle *h = ptr;
  Listener *l = h->l;
  if (!l)
    return;
  if (!h->c) {
    l->closed = 1;
    udp_close(&l->udp);
    for (Conn *c = l->head; c; c = c->next)
      c->closed = 1;
  } else {
    if (!h->s)
      h->c->closed = 1;
    else if (!h->c->closed)
      quic_release_stream(h->c, h->s);
    h->c->refs--;
    if (!l->closed && (h->c->closed || h->c->first))
      quic_schedule(h->c);
  }
  if (!--l->refs) {
    while (l->head) {
      Conn *c = l->head;
      l->head = c->next;
      quic_dispose(c);
    }
    quic_pool_clear(l);
    moonbit_decref(l->context);
    hio_wipe(l, sizeof *l);
    free(l);
  }
  *h = (Handle){0};
}
static Handle *handle(Listener *l, Conn *c, Stream *s) {
  Handle *h = moonbit_make_external_object(release, sizeof *h);
  if (l)
    l->refs++;
  if (c)
    c->refs++;
  *h = (Handle){l, c, s};
  return h;
}
static int valid(Handle *h) { return h->l && !h->l->closed && (!h->c || !h->c->closed); }
MOONBIT_FFI_EXPORT int hio_quic_worker_port(int base, int index, int workers) {
  if (base < 1 || base > 65535 || index < 0 || index >= workers)
    return -1;
#ifdef __linux__
  return workers <= HIO_BANK_SIZE ? base : -1;
#else
  return workers <= 65536 - base ? base + index : -1;
#endif
}
MOONBIT_FFI_EXPORT Handle *hio_quic_bind(void *cache, const char *host, int port, const char *alpn,
                                         int max_connections, int index, int workers) {
  Listener *l = NULL;
  if (*alpn && strlen(alpn) <= 255 && (hio_is_dynamic(cache) || hio_current_identity(cache)))
    l = calloc(1, sizeof *l);
  if (!l) {
    moonbit_decref(cache);
    return handle(NULL, NULL, NULL);
  }
  l->limit =
      max_connections > 0 && max_connections < MAX_CONNECTIONS ? max_connections : MAX_CONNECTIONS;
  l->udp.fd = BAD_FD;
  strcpy(l->alpn, alpn);
  l->context = cache;
  Handle *h = handle(l, NULL, NULL);
  if (!hio_random(l->secret, 32) || !udp_open(&l->udp, host, port, index, workers))
    release(h);
  return h;
}
MOONBIT_FFI_EXPORT int hio_quic_port(Handle *h) {
  return valid(h) && !h->c ? udp_port(&h->l->udp) : -1;
}
MOONBIT_FFI_EXPORT int hio_quic_fd(Handle *h) {
  if (!valid(h) || h->c)
    return -1;
#ifdef _WIN32
  // SOCKET is pointer-sized. This driver uses nonblocking timer polling.
  return -2;
#else
  return h->l->udp.fd;
#endif
}
MOONBIT_FFI_EXPORT void hio_quic_close(Handle *h) { release(h); }
MOONBIT_FFI_EXPORT int hio_quic_tick(Handle *h) {
  if (!valid(h))
    return -1;
  if (h->c)
    return 0;
  Listener *l = h->l;
  u64 now = clock_ms();
  u8 scratch[MAX_UDP + 1];
  Address addr;
  unsigned i = 0;
  for (; i < 64; i++) {
    u8 *buf = scratch;
    int n = udp_next(&l->udp, &addr, &buf);
    if (n < 0)
      break;
    if (n)
      quic_receive(l, &addr, buf, n, now);
  }
  int delay = schedule_tick(l, now);
  return i == 64 ? 1 : delay;
}
MOONBIT_FFI_EXPORT u64 hio_quic_connection_id(Handle *h) { return h->c ? h->c->local_id : 0; }
MOONBIT_FFI_EXPORT u64 hio_quic_next_ready(Handle *h) {
  return valid(h) && !h->c ? schedule_next_event(h->l) : 0;
}
MOONBIT_FFI_EXPORT int hio_quic_pending(Handle *h) {
  if (!valid(h) || h->s)
    return 0;
  return h->c ? h->c->pending : h->l->pending;
}
MOONBIT_FFI_EXPORT Handle *hio_quic_child(Handle *h, int kind) {
  if (valid(h) && !h->s) {
    if (!h->c && kind == 0) {
      Conn *c = schedule_accept(h->l);
      if (c)
        return handle(h->l, c, NULL);
    } else if (h->c && h->c->phase == 2) {
      Stream *s = NULL;
      if (kind == 1 && h->c->max_uni)
        s = quic_stream(h->c, 3);
      if (kind == 2) {
        s = h->c->streams;
        while (s && (s->taken || !s->readable || s->reset))
          s = s->next;
      }
      if (s && !s->taken && !s->reset) {
        s->taken = 1;
        if (kind == 2)
          h->c->pending--;
        return handle(h->l, h->c, s);
      }
    }
  }
  return handle(NULL, NULL, NULL);
}
MOONBIT_FFI_EXPORT int hio_quic_kind(Handle *h) {
  if (!valid(h))
    return -1;
  if (!h->s)
    return 0;
  return h->s->id == 3 ? 2 : (h->s->id & 2) ? 1 : 3;
}
MOONBIT_FFI_EXPORT moonbit_bytes_t hio_quic_peer(Handle *h) {
  char ip[INET6_ADDRSTRLEN] = {0};
  if (valid(h) && h->c)
    udp_peer(&h->l->udp, &h->c->addr, ip);
  unsigned n = strlen(ip);
  moonbit_bytes_t out = moonbit_make_bytes(n, 0);
  if (n)
    memcpy(out, ip, n);
  return out;
}
MOONBIT_FFI_EXPORT int hio_quic_update(Handle *h) {
  return valid(h) && h->c && !h->s && phase_request(h->c);
}
MOONBIT_FFI_EXPORT int hio_quic_mtu(Handle *h) {
  return valid(h) && h->c ? (int)h->c->path.confirmed : -1;
}
MOONBIT_FFI_EXPORT int hio_quic_handshake(Handle *h) {
  return valid(h) && h->c ? (h->c->phase == 2) : -1;
}
MOONBIT_FFI_EXPORT moonbit_bytes_t hio_quic_take_sni(Handle *h) {
  const char *name = valid(h) && h->c ? quic_take_sni(h->c) : NULL;
  unsigned len = name ? (unsigned)strlen(name) : 0;
  moonbit_bytes_t out = moonbit_make_bytes(len, 0);
  if (len)
    memcpy(out, name, len);
  return out;
}
static void flush_now(Conn *c, u64 now) {
  int delay = quic_flush(c, now);
  if (c->closed)
    quic_schedule(c);
  else
    timer_arm(c, now + delay);
}
MOONBIT_FFI_EXPORT int hio_quic_resume(Handle *h, void *context) {
  if (!valid(h) || !h->c)
    return 0;
  Conn *c = h->c;
  u64 now = clock_ms();
  if (!quic_resume_sni(c, context, now)) {
    if (c->closed)
      quic_schedule(c);
    return 0;
  }
  // The listener can be asleep polling for input. Send the first flight now.
  flush_now(c, now);
  return !c->closed;
}
MOONBIT_FFI_EXPORT int hio_quic_read(Handle *h, u8 *dst, int cap) {
  if (!valid(h) || !h->s || h->s->reset || cap <= 0 || h->s->id == 3)
    return -1;
  unsigned queued = h->c->queued;
  int n = quic_read_stream(h->c, h->s, dst, cap);
  if (h->c->queued != queued || h->c->closed)
    quic_schedule(h->c);
  return n;
}
MOONBIT_FFI_EXPORT int hio_quic_write(Handle *h, const u8 *src, int off, int len) {
  Stream *s = h->s;
  Conn *c = h->c;
  if (!valid(h) || !s || s->reset || s->fin || (s->id & 3) == 2 || off < 0 || len < 0)
    return -1;
  int total = 0;
  do {
    // Under pressure let each stream writer wait for its own ACKs. A fresh
    // connection must still be able to put its first packets on the wire.
    if (c->queued >= MAX_QUEUE || (c->queued >= 8 && c->owner->tx_packets >= TX_PRESSURE))
      break;
    u64 n = len - total;
    if (n > stream_room(c))
      n = stream_room(c);
    if (n > c->credit - c->sent)
      n = c->credit - c->sent;
    if (n > s->credit - s->sent)
      n = s->credit - s->sent;
    if (len && !n)
      break;
    if (!quic_data(c, s->id, s->sent, view(n ? src + off + total : NULL, n), !len))
      return -1;
    if (!len) {
      s->fin = 1;
      total = 1;
      break;
    }
    total += (int)n;
    s->sent += n;
    c->sent += n;
  } while (total < len);
  if (total && c->in_flight < c->window) {
    u64 now = clock_ms();
    // Keep the first datagram of every stream, sparse writes and FIN
    // immediate. Within a burst, fill at most one UDP batch. The worker
    // drains a partial batch on its next tick even if the writer pauses.
    if (!s->fin && total < BASE_UDP / 2 && s->sent > BASE_UDP && c->flight &&
        c->space[APPLICATION].last_sent == now) {
      unsigned pending = c->queued - c->flight;
      if (pending < UDP_BATCH || (pending == UDP_BATCH && c->last->n < 7 * c->path.confirmed / 8)) {
        quic_schedule(c);
        return total;
      }
    }
    flush_now(c, now);
  }
  return total;
}
