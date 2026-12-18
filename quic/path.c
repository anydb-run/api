#include "transport.h"
// CID buckets are local to one worker. Hash only the random suffix so
// the optional worker prefix does not skew the table.
static unsigned bucket(View id) { return hio_be32(id.p + id.n - 4) & (ROUTES - 1); }
Route *quic_lookup(Listener *l, View id) {
  if (id.n != (l->udp.lease ? 10 : 8))
    return NULL;
  for (Route *r = l->routes[bucket(id)]; r; r = r->next)
    if (same(id, r->id.b, r->id.n))
      return r;
  return NULL;
}
int quic_new_id(Listener *l, Cid *id) {
  unsigned prefix = l->udp.lease ? 2 : 0;
  id->n = 8 + prefix;
  id->b[0] = l->udp.slot >> 8;
  id->b[1] = l->udp.slot;
  return hio_random(id->b + prefix, 8) && !quic_lookup(l, view(id->b, id->n));
}
void quic_route(Conn *c, Route *r, Cid id) {
  Listener *l = c->owner;
  unsigned index = bucket(view(id.b, id.n));
  *r = (Route){c, l->routes[index], id, c->issued++};
  l->routes[index] = r;
}
void quic_unroute(Route *r) {
  if (!r->conn)
    return;
  Route **link = &r->conn->owner->routes[bucket(view(r->id.b, r->id.n))];
  while (*link != r)
    link = &(*link)->next;
  *link = r->next;
  r->conn = NULL;
}
int quic_issue(Conn *c, Route *r) {
  Cid id = {0};
  u8 token[16], frame[48];
  if (!quic_new_id(c->owner, &id) || !hio_random(token, 16))
    return 0;
  Buf b = {frame, 0, sizeof frame, 0, 1};
  var(&b, 24);
  var(&b, c->issued);
  var(&b, 0);
  cid(&b, id);
  append(&b, token, 16);
  if (!quic_enqueue(c, APPLICATION, view(frame, b.n)))
    return 0;
  quic_route(c, r, id);
  return 1;
}
int quic_retire(Conn *c, const Route *arrival, u64 seq) {
  if (seq >= c->issued || seq == arrival->seq)
    return 0;
  for (unsigned i = 0; i < 2; i++) {
    Route *r = &c->routes[i];
    if (r->seq == seq) {
      quic_unroute(r);
      return quic_issue(c, r);
    }
  }
  return 1; // Duplicate retirement.
}
static int retire_remote(Conn *c, u64 seq) {
  u8 frame[9];
  Buf b = {frame, 0, sizeof frame, 0, 1};
  var(&b, 25);
  var(&b, seq);
  return quic_enqueue(c, APPLICATION, view(frame, b.n));
}
static Remote *spare(Conn *c) {
  Remote *next = NULL;
  for (unsigned i = 0; i < PEER_IDS; i++) {
    Remote *r = &c->remotes[i];
    if (r->id.n && r->seq > c->peer_seq && (!next || r->seq < next->seq))
      next = r;
  }
  return next;
}
static int switch_remote(Conn *c, Remote *next) {
  for (unsigned i = 0; i < PEER_IDS; i++) {
    Remote *old = c->remotes + i;
    if (old->id.n && old->seq == c->peer_seq) {
      old->id.n = 0;
      if (!retire_remote(c, old->seq))
        return 0;
    }
  }
  c->peer = next->id;
  c->peer_seq = next->seq;
  c->retire_before = next->seq;
  return 1;
}
int quic_remote(Conn *c, View *v) {
  u64 seq = integer(v), floor = integer(v);
  View id = vec(v, 1), token = take(v, 16);
  if (!c->peer.n || v->bad || !id.n || id.n > 20 || floor > seq)
    return 0;
  if (floor > c->retire_before)
    c->retire_before = floor;
  Remote *slot = NULL;
  for (unsigned i = 0; i < PEER_IDS; i++) {
    Remote *r = c->remotes + i;
    if (r->id.n && r->seq < c->retire_before) {
      if (!retire_remote(c, r->seq))
        return 0;
      r->id.n = 0;
    }
    if (!r->id.n) {
      if (!slot)
        slot = r;
      continue;
    }
    int same_id = same(id, r->id.b, r->id.n);
    if (r->seq == seq) {
      if (!same_id || !same(token, r->reset, 16))
        return 0;
      slot = r;
    } else if (same_id || (r->seq && same(token, r->reset, 16)))
      return 0;
  }
  if (seq < c->retire_before)
    return retire_remote(c, seq);
  if (!slot)
    return 0;
  slot->id = copy_id(id);
  slot->seq = seq;
  memcpy(slot->reset, token.p, 16);
  return c->peer_seq >= c->retire_before || switch_remote(c, spare(c));
}
// Only authenticated 1-RTT datagrams reach this point. Until a challenge
// is echoed from the candidate address, application traffic stays on the
// validated path and probes have a separate amplification budget.
Candidate *quic_candidate(Conn *c, const Address *addr, size_t bytes, u64 now) {
  Candidate *p = &c->candidate;
  if (!p->expires || p->expires <= now) {
    *p = (Candidate){.addr = *addr, .expires = now + 3 * (quic_pto(c) > 1000 ? quic_pto(c) : 1000)};
    if (!hio_random(p->challenge, 8)) {
      p->expires = 0;
      return NULL;
    }
  } else if (addr->len != p->addr.len || memcmp(&p->addr.addr, &addr->addr, addr->len))
    return NULL;
  p->budget += 3 * bytes;
  return p;
}
static int probe(Conn *c, Candidate *p, u8 type, const u8 *data) {
  Remote *next = spare(c);
  Cid dest = next ? next->id : c->peer;
  unsigned minimal = 30 + dest.n;
  if (p->budget < minimal)
    return 0;
  unsigned size = p->budget >= BASE_UDP ? BASE_UDP : minimal;
  if (quic_path_send(c, &p->addr, dest, type, data, size) != 1)
    return 0;
  p->budget -= size;
  return 1;
}
void quic_validate(Conn *c, u64 now) {
  Candidate *p = &c->candidate;
  if (!p->expires)
    return;
  if (now >= p->expires) {
    p->expires = 0;
    return;
  }
  if (p->respond && probe(c, p, 27, p->reply))
    p->respond = 0;
  if (!p->validated && p->tries < 3 && now >= p->next && probe(c, p, 26, p->challenge)) {
    p->tries++;
    p->next = now + quic_pto(c);
  }
  if (p->validated && p->nonprobing) {
    Remote *next = spare(c);
    if (next && !switch_remote(c, next)) {
      c->closed = 1;
      return;
    }
    c->addr = p->addr;
    p->expires = 0;
    quic_reset_path(c, now);
  }
}
void quic_after_packet(Conn *c, Arrival *a, u64 now) {
  if (a->nonprobing && a->pn + 1 > c->last_nonprobing) {
    c->last_nonprobing = a->pn + 1;
    c->candidate.nonprobing = a->candidate != NULL;
  }
  if (a->candidate)
    quic_validate(c, now);
}
