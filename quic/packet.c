#include "datagram.h"
#include "ack.h"
#include "key_phase.h"
#include "scheduler.h"
// RFC 9001 sections 5.2 and 5.8. The v1 salt is zero-padded for the HMAC interface.
static const u8 salt[32] = {0x38, 0x76, 0x2c, 0xf7, 0xf5, 0x59, 0x34, 0xb3, 0x4d, 0x17,
                            0x9a, 0xe6, 0xa4, 0xc8, 0x0c, 0xad, 0xcc, 0xbb, 0x7f, 0x0a};
static void header_key(HioAes *hp, const Traffic *t) {
  u8 k[16];
  hio_label(t->secret, "quic hp", NULL, k, 16);
  hio_aes_init(hp, k);
  hio_wipe(k, 16);
}
void quic_space(Space *s, const Traffic *tx, const Traffic *rx) {
  s->tx = *tx;
  s->rx = *rx;
  header_key(&s->protect, tx);
  header_key(&s->remove, rx);
  s->enabled = 1;
}
static void initial(Space *s, View dcid) {
  u8 x[32], secret[32];
  Traffic tx, rx;
  hio_mac(salt, dcid.p, dcid.n, x);
  hio_label(x, "server in", NULL, secret, 32);
  hio_keys(&tx, secret, 1);
  hio_label(x, "client in", NULL, secret, 32);
  hio_keys(&rx, secret, 1);
  quic_space(s, &tx, &rx);
}
// The token authenticates the address, both client CIDs and the Retry CID.
// No connection or TLS state is allocated on an unvalidated path.
static void token_mac(Listener *l, Address *a, View server, View client, View body, u8 mac[32]) {
  u8 input[256];
  size_t n = 0;
  memcpy(input, &a->addr, a->len);
  n = a->len;
  memcpy(input + n, server.p, server.n);
  n += server.n;
  input[n++] = client.n;
  if (client.n)
    memcpy(input + n, client.p, client.n);
  n += client.n;
  memcpy(input + n, body.p, body.n);
  n += body.n;
  hio_mac(l->secret, input, n, mac);
}
static void retry(Listener *l, Address *a, View orig, View peer, u64 now) {
  static const u8 key[16] = {0xbe, 0x0c, 0x69, 0x0b, 0x9f, 0x66, 0x57, 0x5a,
                             0x1d, 0x76, 0x6b, 0x54, 0xe3, 0x68, 0xc8, 0x4e};
  static const u8 iv[12] = {0x46, 0x15, 0x99, 0xd3, 0x5d, 0x63, 0x2b, 0xf2, 0x23, 0x98, 0x25, 0xbb};
  // Shared-port Retry CIDs keep all eight random bytes. The slot prefix
  // participates in the token MAC, and is never an authentication check.
  u8 buf[160], mac[32];
  Cid id = {0};
  if (!quic_new_id(l, &id))
    return;
  Buf b = {buf, 0, sizeof buf, 0, 1};
  cid(&b, copy_id(orig));
  size_t off = b.n;
  put(&b, 0xf0, 1);
  put(&b, 1, 4);
  cid(&b, copy_id(peer));
  cid(&b, id);
  size_t start = b.n;
  put(&b, now / 1000, 4);
  append(&b, orig.p, orig.n);
  token_mac(l, a, view(id.b, id.n), peer, view(buf + start, b.n - start), mac);
  append(&b, mac, 16);
  HioAes k;
  hio_aes_init(&k, key);
  hio_seal(&k, iv, buf, b.n, buf + b.n, 0);
  udp_send(&l->udp, a, buf + off, (int)(b.n + 16 - off));
}
static Conn *accept_token(Listener *l, Address *a, View local, View peer, View token, u64 now) {
  if (local.n != (l->udp.lease ? 10 : 8) || token.n < 28 || token.n > 40 || l->count >= l->limit)
    return NULL;
  if ((u32)(now / 1000) - hio_be32(token.p) > 10)
    return NULL;
  u8 mac[32];
  token_mac(l, a, local, peer, view(token.p, token.n - 16), mac);
  if (!hio_equal(mac, token.p + token.n - 16, 16))
    return NULL;
  if (l->opening >= 128)
    return NULL;
  Conn *c = calloc(1, sizeof *c);
  if (!c)
    return NULL;
  c->owner = l;
  c->addr = *a;
  c->peer = copy_id(peer);
  c->local = copy_id(local);
  quic_route(c, c->routes, c->local);
  c->remotes[0].id = c->peer;
  c->original = copy_id(view(token.p + 4, token.n - 20));
  c->started = c->active = now;
  quic_recovery_init(c);
  initial(c->space, local);
  schedule_open(c);
  return c;
}
static void nonce(const Traffic *t, u64 pn, u8 iv[12]) {
  memset(iv, 0, 4);
  hio_put64(iv + 4, pn);
  for (int i = 0; i < 12; i++)
    iv[i] ^= t->iv[i];
}
static unsigned encode_packet(Conn *c, unsigned l, Packet *p, unsigned probe, Cid dest, u8 type,
                              const u8 *token, u8 *data, int *with_ack) {
  unsigned limit = probe ? probe : l == APPLICATION ? c->path.confirmed : BASE_UDP;
  Space *s = c->space + l;
  if (l == APPLICATION && s->next - c->keys.tx_first >= (1ULL << 21))
    phase_request(c);
  if (!s->enabled || s->next >= (1ULL << 62) ||
      s->next - (l == APPLICATION ? c->keys.tx_first : 0) >= (1ULL << 22)) {
    c->closed = 1;
    return 0;
  }
  u8 iv[12], mask[16];
  Buf b = {data, 0, MAX_UDP, 0, 1};
  size_t length = 0;
  if (l == APPLICATION) {
    put(&b, 0x43 | ((c->keys.tx_epoch & 1) << 2), 1);
    append(&b, dest.b, dest.n);
  } else {
    put(&b, l == INITIAL ? 0xc3 : 0xe3, 1);
    put(&b, 1, 4);
    cid(&b, c->peer);
    cid(&b, c->local);
    if (l == INITIAL)
      var(&b, 0);
    length = begin(&b, 2);
  }
  size_t off = b.n;
  u64 pn = s->next++;
  put(&b, pn, 4);
  if (p) {
    p->pn = pn;
    append(&b, p->data, p->n);
  }
  if (token) {
    put(&b, type, 1);
    append(&b, token, 8);
  } else if (probe)
    put(&b, 1, 1); // PING, followed by PADDING
  // Leave the ACK pending for a separate packet if it might not fit.
  *with_ack = !probe && s->ack && !b.bad && b.n + ACK_RESERVE + 16 <= limit;
  if (*with_ack)
    ack_frame(s, &b);
  if ((probe || l == INITIAL) && b.n < limit - 16) {
    memset(data + b.n, 0, limit - 16 - b.n);
    b.n = limit - 16;
  }
  if (b.n > limit - 16 || b.bad) {
    c->closed = 1;
    return 0;
  }
  if (length) {
    unsigned n = b.n - off + 16;
    data[length] = 0x40 | (n >> 8);
    data[length + 1] = n;
  }
  nonce(&s->tx, pn, iv);
  hio_seal(&s->tx.aes, iv, data, off + 4, data + off + 4, b.n - off - 4);
  hio_block(&s->protect, data + off + 4, mask);
  data[0] ^= mask[0] & (l == APPLICATION ? 31 : 15);
  for (int i = 0; i < 4; i++)
    data[off + i] ^= mask[i + 1];
  if (p)
    p->wire = (unsigned)b.n + 16;
  return (unsigned)b.n + 16;
}
static int send_packet(Conn *c, unsigned l, Packet *p, unsigned probe, const Address *addr,
                       Cid dest, u8 type, const u8 *token) {
  u8 data[MAX_UDP];
  int with_ack;
  unsigned n = encode_packet(c, l, p, probe, dest, type, token, data, &with_ack);
  if (!n)
    return 0;
  int rc = udp_send(&c->owner->udp, addr, data, (int)n);
  Space *s = c->space + l;
  if (with_ack && rc == 1) {
    s->ack = 0;
    if (l == APPLICATION)
      c->keys.rx_wait_ack = 0;
  }
  return rc;
}
int quic_send(Conn *c, unsigned l, Packet *p, unsigned probe) {
  return send_packet(c, l, p, probe, &c->addr, c->peer, 0, NULL);
}
#if UDP_BATCH > 1
// The caller commits only the prefix accepted by the socket. Never reuse
// packet numbers from an unsent suffix, even after a short send.
int quic_send_batch(Conn *c, Packet *first, unsigned count) {
  Space *s = c->space + APPLICATION;
  if (count == 1 || s->ack || s->next - c->keys.tx_first + count > (1ULL << 21))
    return quic_send(c, APPLICATION, first, 0);
  Udp *udp = &c->owner->udp;
  Packet *p = first;
  for (unsigned i = 0; i < count; i++, p = p->next) {
    int with_ack;
    udp->tx[i].n =
        encode_packet(c, APPLICATION, p, 0, c->peer, 0, NULL, udp->tx[i].data, &with_ack);
    if (!udp->tx[i].n)
      return 0;
  }
  return udp_send_batch(udp, &c->addr, count);
}
#endif
int quic_path_send(Conn *c, const Address *addr, Cid dest, u8 type, const u8 token[8],
                   unsigned size) {
  return send_packet(c, APPLICATION, NULL, size, addr, dest, type, token);
}
static void decode(Conn *c, unsigned l, u8 *data, size_t off, size_t n, u64 now, Route *route,
                   const Address *changed) {
  Space *s = c->space + l;
  if (!s->enabled || n < off + 20 || c->closed)
    return;
  u8 mask[16], iv[12];
  hio_block(&s->remove, data + off + 4, mask);
  data[0] ^= mask[0] & (l == APPLICATION ? 31 : 15);
  unsigned bytes = (data[0] & 3) + 1;
  u64 pn = 0;
  for (unsigned i = 0; i < bytes; i++)
    pn = (pn << 8) | (data[off + i] ^= mask[i + 1]);
  u64 window = 1ULL << (8 * bytes), expected = s->history[0] ? s->largest + 1 : 0;
  pn |= expected & ~(window - 1);
  if (pn + window / 2 <= expected)
    pn += window;
  else if (pn > expected + window / 2 && pn >= window)
    pn -= window;
  if (pn >= (1ULL << 62))
    return;
  if (quic_seen(s, pn))
    return;
  const Traffic *rx = l == APPLICATION ? phase_read(c, (data[0] >> 2) & 1, pn, now) : &s->rx;
  if (!rx)
    return;
  nonce(rx, pn, iv);
  off += bytes;
  n -= off + 16;
  if (!hio_open(&rx->aes, iv, data, off, data + off, n))
    return;
  Arrival arrival = {.route = route, .pn = pn};
  if (changed && !(arrival.candidate = quic_candidate(c, changed, off + n + 16, now)))
    return;
  schedule_input(c);
  if ((data[0] & (l == APPLICATION ? 0x18 : 0x0c)) ||
      (l == APPLICATION && !phase_received(c, rx, pn, now))) {
    c->closed = 1;
    return;
  }
  quic_remember(s, pn);
  if (l == HANDSHAKE && c->space[INITIAL].enabled)
    quic_discard_initial(c, now);
  c->active = now;
  if (!quic_frames(c, l, view(data + off, n), now, &arrival))
    c->closed = 1;
  else if (l == APPLICATION)
    quic_after_packet(c, &arrival, now);
}
void quic_receive(Listener *l, Address *a, u8 *buf, size_t size, u64 now) {
  if (size > MAX_UDP || a->len > sizeof a->addr)
    return;
  View v = view(buf, size);
  Envelope p;
  while (quic_next_packet(&v, size, l->udp.lease ? 10 : 8, &p)) {
    Route *route = quic_lookup(l, p.local);
    Conn *c = route ? route->conn : NULL;
    if (!c && p.level == INITIAL) {
      if (!p.token.n) {
        retry(l, a, p.local, p.peer, now);
        return;
      }
      c = accept_token(l, a, p.local, p.peer, p.token, now);
      if (c)
        route = c->routes;
    }
    if (!c)
      continue;
    int moved = c->addr.len != a->len || memcmp(&c->addr.addr, &a->addr, a->len);
    if (p.level != APPLICATION && (moved || route->seq || !same(p.peer, c->peer.b, c->peer.n)))
      continue;
    decode(c, p.level, buf + (size - v.n - p.size), p.offset, p.size, now, route, moved ? a : NULL);
  }
}
