#include "../x509/dns.h"
#include "engine.h"
// RFC 8446 section 7.1. The same handshake transcript serves TCP and QUIC.
static const u8 zero32[32] = {0}, base9[32] = {9};
void hio_keys(Traffic *t, const u8 secret[32], int quic) {
  u8 key[16];
  memcpy(t->secret, secret, 32);
  t->seq = 0;
  hio_label(secret, quic ? "quic key" : "key", NULL, key, 16);
  hio_label(secret, quic ? "quic iv" : "iv", NULL, t->iv, 12);
  hio_aes_init(&t->aes, key);
  hio_wipe(key, 16);
}
static void traffic(Handshake *h, int server, int app) {
  u8 x[32], s[32];
  hio_hash_sum(&h->transcript, x);
  Traffic *tx = app ? &h->tx : &h->hs_tx, *rx = app ? &h->rx : &h->hs_rx;
  hio_label(h->secret, app ? "s ap traffic" : "s hs traffic", x, s, 32);
  hio_keys(server ? tx : rx, s, h->quic);
  hio_label(h->secret, app ? "c ap traffic" : "c hs traffic", x, s, 32);
  hio_keys(server ? rx : tx, s, h->quic);
  hio_wipe(s, 32);
  if (app)
    hio_wipe(h->secret, 32);
}
static void extract(Handshake *h, const u8 *shared, size_t n) {
  u8 empty[32], tmp[32];
  hio_sha(NULL, 0, empty);
  if (shared != zero32)
    hio_mac(zero32, zero32, 32, h->secret);
  hio_label(h->secret, "derived", empty, tmp, 32);
  hio_mac(tmp, shared, n, h->secret);
  hio_wipe(tmp, 32);
}
static int cert_digest(Handshake *h, unsigned scheme, u8 *out) {
  static const char context[] = "TLS 1.3, server CertificateVerify";
  u8 input[64 + sizeof context + 32];
  memset(input, 32, 64);
  memcpy(input + 64, context, sizeof context);
  hio_hash_sum(&h->transcript, input + 64 + sizeof context);
  return hio_signature_hash(scheme, view(input, sizeof input), out);
}
static void finished(Handshake *h, const Traffic *t, u8 mac[32]) {
  u8 key[32], digest[32];
  hio_hash_sum(&h->transcript, digest);
  hio_label(t->secret, "finished", NULL, key, 32);
  hio_mac(key, digest, 32, mac);
  hio_wipe(key, 32);
}
static void record_msg(Handshake *h, Buf *b, size_t pos) {
  end(b, pos + 1, 3);
  if (!b->bad)
    hio_hash_add(&h->transcript, b->p + pos, b->n - pos);
}
static int has(View list, int id) {
  int found = 0;
  while (list.n && !list.bad)
    if (num(&list, 2) == (u32)id)
      found = 1;
  return done(list) && found;
}
static int alpn(View e, int h2, const char *quic) {
  View names = vec(&e, 2);
  int protocol = 0;
  while (names.n && !names.bad) {
    View s = vec(&names, 1);
    if (!s.n)
      return -1;
    if (quic) {
      if (same(s, quic, strlen(quic)))
        protocol = 3;
    } else if (h2 && same(s, "h2", 2))
      protocol = 2;
    else if (!protocol && same(s, "http/1.1", 8))
      protocol = 1;
  }
  return done(names) && done(e) && protocol ? protocol : -1;
}
int hio_normalize_sni(View host, char name[254]) { return hio_dns_host(host, name, 1); }
static int client_extensions(View hello, View *sid, View *exts) {
  if (num(&hello, 1) != 1)
    return 0;
  View ch = vec(&hello, 3);
  if (!done(hello) || num(&ch, 2) != 0x303)
    return 0;
  take(&ch, 32);
  *sid = vec(&ch, 1);
  if (sid->n > 32 || !has(vec(&ch, 2), 0x1301) || !same(vec(&ch, 1), "\0", 1))
    return 0;
  *exts = vec(&ch, 2);
  return done(ch);
}
static int next_extension(View *exts, u64 *seen, u32 *type, View *data) {
  *type = num(exts, 2);
  *data = vec(exts, 2);
  if (*type < 64) {
    u64 bit = 1ULL << *type;
    if (*seen & bit)
      return 0;
    *seen |= bit;
  }
  return !exts->bad;
}
int hio_client_sni(View hello, char name[254]) {
  View sid, exts, host = {0};
  if (!client_extensions(hello, &sid, &exts))
    return 0;
  u64 seen = 0;
  while (exts.n) {
    u32 type;
    View e;
    if (!next_extension(&exts, &seen, &type, &e))
      return 0;
    if (type != 0)
      continue;
    View names = vec(&e, 2);
    if (!done(e) || num(&names, 1) != 0)
      return 0;
    host = vec(&names, 2);
    if (!host.n || !done(names))
      return 0;
  }
  return done(exts) && hio_normalize_sni(host, name);
}
int hio_server_flight(Handshake *h, Identity *id, View hello, int h2, View params,
                      View *peer_params, Buf *sh, Buf *flight) {
  View sid, exts;
  if (!client_extensions(hello, &sid, &exts))
    return 0;
  int version = 0, sig = 0, protocol = 0, group = 0, tp = 0;
  int hybrid = 0;
  View peer = {0}, kem = {0};
  u64 seen = 0;
  h->quic = params.n != 0;
  while (exts.n) {
    u32 type;
    View e;
    if (!next_extension(&exts, &seen, &type, &e))
      return 0;
    switch (type) {
    case 42: // early_data is never negotiated, even when a PSK is offered.
      if (e.n)
        return 0;
      break;
    case 43:
      version = has(vec(&e, 1), 0x304) && done(e);
      break;
    case 10: {
      View groups = vec(&e, 2);
      if (!done(e))
        return 0;
      group = has(groups, 29);
      hybrid = has(groups, 0x11ec);
      break;
    }
    case 13:
      sig = has(vec(&e, 2), 0x403) && done(e);
      break;
    case 16:
      protocol = alpn(e, h2, h->quic_alpn);
      break;
    case 57:
      tp = e.n > 0;
      if (peer_params)
        *peer_params = e;
      break;
    case 51: {
      View list = vec(&e, 2);
      while (list.n && !list.bad) {
        int g = num(&list, 2);
        View share = vec(&list, 2);
        if (g == 0x11ec) {
          if (kem.n || share.n != 1216)
            return 0;
          kem = share;
        }
        if (g == 29) {
          if (peer.n || share.n != 32)
            return 0;
          peer = share;
        }
      }
      if (!done(e) || !done(list))
        return 0;
      break;
    }
    }
  }
  if (!done(exts) || !version || !sig || protocol < 0 || (!kem.n && (!group || !peer.n)) ||
      (kem.n && !hybrid) || (h->quic && (!tp || protocol != 3)))
    return 0;
  h->h2 = protocol == 2;
  h->hybrid = kem.n != 0;
  if (h->hybrid)
    peer = view(kem.p + 1184, 32);
  u8 sk[32], pk[32], shared[64], rnd[32], ct[1088];
  size_t k = h->hybrid ? 32 : 0;
  if (!hio_random(rnd, 32) || !hio_random(sk, 32))
    return 0;
  int ok = hio_x25519(pk, sk, base9) && hio_x25519(shared + k, sk, peer.p);
  hio_wipe(sk, 32);
  if (!ok || (h->hybrid && !hio_kem_encap(kem.p, ct, shared))) {
    hio_wipe(shared, sizeof shared);
    return 0;
  }
  hio_hash_init(&h->transcript);
  hio_hash_add(&h->transcript, hello.p, hello.n);
  put(sh, 2, 1);
  begin(sh, 3);
  put(sh, 0x303, 2);
  append(sh, rnd, 32);
  put(sh, sid.n, 1);
  append(sh, sid.p, sid.n);
  LIT(sh, "\x13\x01\x00");
  size_t pos = begin(sh, 2);
  LIT(sh, "\x00\x2b\x00\x02\x03\x04\x00\x33");
  size_t entry = begin(sh, 2);
  put(sh, h->hybrid ? 0x11ec : 29, 2);
  put(sh, h->hybrid ? 1120 : 32, 2);
  if (h->hybrid)
    append(sh, ct, sizeof ct);
  append(sh, pk, 32);
  end(sh, entry, 2);
  end(sh, pos, 2);
  record_msg(h, sh, 0);
  extract(h, shared, k + 32);
  hio_wipe(shared, sizeof shared);
  traffic(h, 1, 0);
  put(flight, 8, 1);
  begin(flight, 3);
  pos = begin(flight, 2);
  if (protocol) {
    const char *p = protocol == 3 ? h->quic_alpn : protocol == 2 ? "h2" : "http/1.1";
    size_t n = strlen(p);
    put(flight, 16, 2);
    put(flight, n + 3, 2);
    put(flight, n + 1, 2);
    put(flight, n, 1);
    append(flight, p, n);
  }
  if (h->quic) {
    put(flight, 57, 2);
    put(flight, params.n, 2);
    append(flight, params.p, params.n);
  }
  end(flight, pos, 2);
  record_msg(h, flight, 0);
  pos = flight->n;
  put(flight, 11, 1);
  begin(flight, 3);
  put(flight, 0, 1);
  put(flight, id->chain.n, 3);
  append(flight, id->chain.p, id->chain.n);
  record_msg(h, flight, pos);
  u8 digest[32];
  if (!cert_digest(h, 0x403, digest))
    return 0;
  Buf sigder = {0};
  if (!hio_sign_der(&sigder, id->key, digest)) {
    clear_buf(&sigder);
    return 0;
  }
  pos = flight->n;
  put(flight, 15, 1);
  begin(flight, 3);
  put(flight, 0x403, 2);
  put(flight, sigder.n, 2);
  append(flight, sigder.p, sigder.n);
  clear_buf(&sigder);
  record_msg(h, flight, pos);
  finished(h, &h->hs_tx, digest);
  pos = flight->n;
  put(flight, 20, 1);
  begin(flight, 3);
  append(flight, digest, 32);
  record_msg(h, flight, pos);
  extract(h, zero32, 32);
  traffic(h, 1, 1);
  return !sh->bad && !flight->bad;
}
int hio_check_finished(Handshake *h, View msg) {
  u8 expected[32];
  finished(h, &h->hs_rx, expected);
  return msg.n == 36 && hio_be32(msg.p) == 0x14000020 && hio_equal(msg.p + 4, expected, 32);
}
void hio_client_hello(Handshake *h, const char *sni, Buf *b) {
  u8 pk[32], rnd[32];
  if (!hio_random(rnd, 32) || !hio_random(h->ephemeral, 32) ||
      !hio_x25519(pk, h->ephemeral, base9)) {
    b->bad = 1;
    return;
  }
  hio_hash_init(&h->transcript);
  put(b, 1, 1);
  begin(b, 3);
  put(b, 0x303, 2);
  append(b, rnd, 32);
  LIT(b, "\x00\x00\x02\x13\x01\x01\x00");
  size_t start = begin(b, 2);
  if (*sni) {
    size_t n = strlen(sni);
    put(b, 0, 2);
    put(b, n + 5, 2);
    put(b, n + 3, 2);
    put(b, 0, 1);
    put(b, n, 2);
    append(b, sni, n);
  }
  LIT(b, "\x00\x2b\x00\x03\x02\x03\x04\x00\x0a\x00\x06\x00\x04\x11\xec\x00\x1d"
         "\x00\x0d\x00\x14\x00\x12\x04\x03\x05\x03\x06\x03\x08\x04\x08\x05\x08\x06\x04\x01\x05\x01"
         "\x06\x01\x00\x33");
  u8 ek[1184];
  if (!hio_kem_keygen(ek, h->kem_key)) {
    b->bad = 1;
    return;
  }
  size_t ext = begin(b, 2), list = begin(b, 2);
  put(b, 0x11ec, 2);
  put(b, 1216, 2);
  append(b, ek, sizeof ek);
  append(b, pk, 32);
  put(b, 29, 2);
  put(b, 32, 2);
  append(b, pk, 32);
  end(b, list, 2);
  end(b, ext, 2);
  end(b, start, 2);
  record_msg(h, b, 0);
}
int hio_client_step(Handshake *h, int stage, View msg, int verify, const char *host,
                    const TrustStore *ca, Buf *response) {
  View src = msg;
  int typ = num(&src, 1);
  View m = vec(&src, 3);
  if (!done(src))
    return 0;
  switch (stage) {
  case 0: {
    if (typ != 2 || num(&m, 2) != 0x303)
      return 0;
    take(&m, 32);
    if (vec(&m, 1).n || num(&m, 2) != 0x1301 || num(&m, 1))
      return 0;
    View ex = vec(&m, 2), peer = {0};
    int version = 0;
    while (ex.n && !ex.bad) {
      u32 id = num(&ex, 2);
      View e = vec(&ex, 2);
      if (id == 43 && !version)
        version = num(&e, 2) == 0x304;
      else if (id == 51 && !peer.n) {
        unsigned g = num(&e, 2);
        if (g != 29 && g != 0x11ec)
          return 0;
        h->hybrid = g == 0x11ec;
        peer = vec(&e, 2);
      } else
        return 0;
      if (!done(e))
        return 0;
    }
    u8 secret[64];
    size_t offset = h->hybrid ? 1088 : 0, k = h->hybrid ? 32 : 0;
    if (!done(m) || !done(ex) || !version || peer.n != offset + 32 ||
        !hio_x25519(secret + k, h->ephemeral, peer.p + offset))
      return 0;
    if (h->hybrid)
      hio_kem_decap(h->kem_key, peer.p, secret);
    hio_wipe(h->kem_key, sizeof h->kem_key);
    hio_wipe(h->ephemeral, 32);
    extract(h, secret, k + 32);
    hio_wipe(secret, sizeof secret);
    hio_hash_add(&h->transcript, msg.p, msg.n);
    traffic(h, 0, 0);
    return 1;
  }
  case 1: {
    if (typ != 8)
      return 0;
    View ext = vec(&m, 2);
    while (ext.n && !ext.bad) {
      unsigned t = num(&ext, 2);
      if (t != 0 && t != 10)
        return 0;
      vec(&ext, 2);
    }
    if (!done(ext) || !done(m))
      return 0;
    break;
  }
  case 2: {
    if (typ != 11 || num(&m, 1))
      return 0;
    View list = vec(&m, 3);
    if (!done(m) || !hio_verify_chain(list, host, ca, verify, &h->peer_pk))
      return 0;
    break;
  }
  case 3: {
    if (typ != 15)
      return 0;
    unsigned scheme = num(&m, 2);
    u8 hash[64];
    if (!cert_digest(h, scheme, hash) ||
        !hio_peer_signature(&h->peer_pk, scheme, vec(&m, 2), hash) || !done(m))
      return 0;
    break;
  }
  case 4: {
    if (!hio_check_finished(h, msg))
      return 0;
    hio_hash_add(&h->transcript, msg.p, msg.n);
    extract(h, zero32, 32);
    traffic(h, 0, 1);
    u8 hash[32];
    finished(h, &h->hs_tx, hash);
    put(response, 0x14000020, 4);
    append(response, hash, 32);
    return !response->bad;
  }
  default:
    return 0;
  }
  hio_hash_add(&h->transcript, msg.p, msg.n);
  return 1;
}

// Both protocols use HKDF-Expand-Label with different labels. The header
// protection key in QUIC is independent of packet protection key updates.
void hio_next_keys(Traffic *out, const Traffic *old, int quic) {
  u8 next[32];
  hio_label(old->secret, quic ? "quic ku" : "traffic upd", NULL, next, sizeof next);
  hio_keys(out, next, quic);
  hio_wipe(next, sizeof next);
}
