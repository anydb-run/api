#include "key_phase.h"
void quic_dispose(Conn *c) {
  for (unsigned i = 0; i < 2; i++)
    quic_unroute(c->routes + i);
  while (c->streams) {
    Stream *s = c->streams;
    c->streams = s->next;
    quic_drop_input(&s->in);
    free(s);
  }
  for (int i = 0; i < 2; i++) {
    quic_drop_input(c->crypto + i);
    clear_buf(c->message + i);
  }
  quic_drop_queues(c);
  hio_wipe(c, sizeof *c);
  free(c);
}
static void param(Buf *b, u32 id, u64 value) {
  var(b, id);
  size_t len = begin(b, 1);
  var(b, value);
  end(b, len, 1);
}
static int parameters(Conn *c, View v) {
  unsigned cap =
      c->owner->udp.no_frag ? (c->addr.addr.ss_family == AF_INET6 ? 1452 : MAX_UDP) : BASE_UDP;
  path_init(&c->path, cap);
  u64 seen = 0;
  while (v.n && !v.bad) {
    u64 id = integer(&v);
    View body = blob(&v);
    if (id < 64) {
      if (seen & (1ULL << id))
        return 0;
      seen |= 1ULL << id;
    }
    if (id == 0 || id == 2 || id == 13 || id == 16)
      return 0;
    if (id == 15 && !same(body, c->peer.b, c->peer.n))
      return 0;
    if ((id >= 3 && id <= 11) || id == 14) {
      u64 x = integer(&body);
      if (!done(body))
        return 0;
      if ((id == 3 && x < 1200) || (id == 10 && x > 20) || (id == 11 && x >= 16384) ||
          (id == 14 && x < 2))
        return 0;
      if (id == 3 && x < cap)
        path_init(&c->path, (unsigned)x);
      if (id == 10)
        c->delay_shift = (unsigned)x;
      if (id == 11)
        c->peer_delay = (unsigned)x;
      if (id == 4)
        c->credit = x;
      if (id == 5)
        c->bidi = x;
      if (id == 7)
        c->uni = x;
      if (id == 9)
        c->max_uni = x;
    }
  }
  return done(v) && (seen & (1ULL << 15));
}
static int send_crypto(Conn *c, unsigned level, Buf *b) {
  for (size_t off = 0; off < b->n;) {
    size_t n = b->n - off;
    if (n > CRYPTO_CHUNK)
      n = CRYPTO_CHUNK;
    u8 data[CRYPTO_CHUNK + 20];
    Buf frame = {data, 0, sizeof data, 0, 1};
    var(&frame, 6);
    var(&frame, off);
    var(&frame, n);
    append(&frame, b->p + off, n);
    if (!quic_enqueue(c, level, view(data, frame.n)))
      return 0;
    off += n;
  }
  return 1;
}
static int server_hello(Conn *c, View msg, void *context) {
  // A complete ClientHello selects the current identity. Only the signed
  // flight and traffic keys survive this synchronous call.
  Identity *id = hio_current_identity(context);
  if (!id)
    return 0;
  Buf p = {0}, sh = {0}, flight = {0};
  var(&p, 0);
  cid(&p, c->original);
  param(&p, 1, 30000);
  param(&p, 3, MAX_UDP);
  param(&p, 4, INITIAL_DATA);
  param(&p, 5, INITIAL_STREAM_DATA);
  param(&p, 6, INITIAL_STREAM_DATA);
  param(&p, 7, INITIAL_UNI_DATA);
  param(&p, 8, BIDI_COUNT);
  param(&p, 9, 8);
  param(&p, 14, PEER_IDS);
  var(&p, 15);
  cid(&p, c->local);
  var(&p, 16);
  cid(&p, c->local);
  View remote = {0};
  c->hs.quic_alpn = c->owner->alpn;
  int ok = !p.bad &&
           hio_server_flight(&c->hs, id, msg, 0, view(p.p, p.n), &remote, &sh, &flight) &&
           parameters(c, remote) && send_crypto(c, INITIAL, &sh) &&
           send_crypto(c, HANDSHAKE, &flight);
  clear_buf(&p);
  clear_buf(&sh);
  clear_buf(&flight);
  if (!ok)
    return 0;
  quic_space(c->space + HANDSHAKE, &c->hs.hs_tx, &c->hs.hs_rx);
  c->phase = 1;
  return 1;
}
const char *quic_take_sni(Conn *c) {
  if (c->closed || c->phase || !c->sni.name[0] || c->sni.claimed)
    return NULL;
  c->sni.claimed = 1;
  return c->sni.name;
}
int quic_resume_sni(Conn *c, void *context, u64 now) {
  if (c->closed || c->phase || !c->sni.claimed)
    return 0;
  Buf *b = &c->message[INITIAL];
  memset(&c->sni, 0, sizeof c->sni);
  if (now >= c->started + HANDSHAKE_TIMEOUT_MS || !server_hello(c, view(b->p, b->n), context))
    c->closed = 1;
  clear_buf(b);
  return !c->closed;
}
static int crypto(Conn *c, unsigned l, u64 off, View data) {
  if (l == APPLICATION)
    return 0;
  if (l < (unsigned)c->phase)
    return 1;
  Input *in = c->crypto + l;
  in->owner = c->owner;
  Buf *b = c->message + l;
  // A paused ClientHello is immutable. ACK retransmissions without repeating
  // reassembly, scheduling another lookup or extending the handshake deadline.
  if (l == INITIAL && c->sni.name[0])
    return off <= b->n && data.n <= b->n - off;
  if (!quic_insert(in, off, data, 0, l == INITIAL ? 65536 : 36))
    return 0;
  u8 tmp[1200];
  int n;
  while ((n = quic_input_read(in, tmp, sizeof tmp)) > 0)
    append(b, tmp, n);
  if (b->bad)
    return 0;
  if (b->n < 4)
    return 1;
  size_t total = 4 + (hio_be32(b->p) & 0xffffff);
  if (total > 65536 || b->n > total)
    return 0;
  if (b->n < total)
    return 1;
  View msg = view(b->p, b->n);
  if (l == INITIAL) {
    if (hio_is_dynamic(c->owner->context)) {
      quic_drop_input(in);
      return hio_client_sni(msg, c->sni.name);
    }
    if (!server_hello(c, msg, c->owner->context))
      return 0;
  } else {
    if (!hio_check_finished(&c->hs, msg))
      return 0;
    quic_space(c->space + APPLICATION, &c->hs.tx, &c->hs.rx);
    phase_start(c);
    quic_init_streams(c);
    c->phase = 2;
    if (!quic_enqueue(c, APPLICATION, view("\x1e", 1)) || !quic_issue(c, c->routes + 1))
      return 0;
  }
  quic_drop_input(in);
  clear_buf(b);
  return 1;
}
int quic_frames(Conn *c, unsigned l, View v, u64 now, Arrival *arrival) {
  if (!v.n)
    return 0;
  while (v.n && !v.bad) {
    u64 type = integer(&v);
    if (!type)
      continue;
    if (type != 24 && type != 26 && type != 27)
      arrival->nonprobing = 1;
    if (type == 2 || type == 3) {
      if (!quic_ack(c, l, &v, now))
        return 0;
      if (type == 3) {
        integer(&v);
        integer(&v);
        integer(&v);
      }
      continue;
    }
    if (type == 28 || type == 29)
      return 0;
    c->space[l].ack = 1;
    if (type == 1)
      continue;
    if (type == 6) {
      u64 off = integer(&v);
      View data = blob(&v);
      if (!crypto(c, l, off, data))
        return 0;
      continue;
    }
    if (l != APPLICATION)
      return 0;
    if ((type >= 8 && type <= 15) || type == 4 || type == 5 || type == 17) {
      if (!quic_stream_frame(c, type, &v))
        return 0;
    } else if (type == 16 || type == 19) {
      u64 x = integer(&v), *credit = type == 16 ? &c->credit : &c->max_uni;
      if (x > *credit)
        *credit = x;
    } else if (type == 18 || (type >= 20 && type <= 23)) {
      integer(&v);
      if (type == 21)
        integer(&v);
    } else if (type == 24) {
      if (!quic_remote(c, &v))
        return 0;
    } else if (type == 25) {
      if (!quic_retire(c, arrival->route, integer(&v)))
        return 0;
    } else if (type == 26 || type == 27) {
      View challenge = take(&v, 8);
      if (challenge.bad)
        return 0;
      Candidate *path = arrival->candidate;
      if (type == 26) {
        if (path) {
          memcpy(path->reply, challenge.p, 8);
          path->respond = 1;
        } else
          quic_path_send(c, &c->addr, c->peer, 27, challenge.p, BASE_UDP);
      } else if (path && path->tries && hio_equal(challenge.p, path->challenge, 8))
        path->validated = 1;
    } else
      return 0;
  }
  return done(v);
}
