#include "key_phase.h"
#include "congestion.h"
#include "ack.h"

// Unsent packets are FIFO. Outstanding packets are newest first, in the
// same order as ACK ranges. No scan of unsent data is needed to retire ACKs.
void quic_recovery_init(Conn *c) {
  reset_congestion(c);
  c->delay_shift = 3;
  c->peer_delay = 25;
}
static Packet *allocate_after(Conn *c, Packet *prev, unsigned level) {
  if (c->queued >= MAX_QUEUE * 2)
    return NULL; // allow splitting after PMTU reduction
  Listener *l = c->owner;
  if (l && l->tx_packets >= MAX_TX_PACKETS)
    return NULL;
  Packet *p = l && l->tx_cached ? l->tx_free[--l->tx_cached] : malloc(sizeof *p);
  if (!p)
    return NULL;
  if (l)
    l->tx_packets++;
  p->next = prev ? prev->next : c->first;
  p->copy = NULL;
  p->level = level;
  p->n = p->tries = 0;
  if (prev)
    prev->next = p;
  else
    c->first = p;
  if (!p->next)
    c->last = p;
  c->queued++;
  return p;
}
static void release_packet(Conn *c, Packet *p) {
  c->queued--;
  Listener *l = c->owner;
  if (l) {
    l->tx_packets--;
    if (l->tx_packets < TX_PRESSURE && l->tx_cached < sizeof l->tx_free / sizeof *l->tx_free) {
      memset(p->data, 0, p->n);
      l->tx_free[l->tx_cached++] = p;
      return;
    }
  }
  hio_wipe(p->data, p->n);
  free(p);
}
void quic_drop_queues(Conn *c) {
  Packet *lists[] = {c->first, c->sent_head};
  for (int i = 0; i < 2; i++)
    for (Packet *p = lists[i], *next; p; p = next) {
      next = p->next;
      release_packet(c, p);
    }
}
int quic_enqueue(Conn *c, unsigned level, View frame) {
  if (frame.bad || frame.n > MAX_UDP)
    return 0;
  Packet *p = allocate_after(c, c->last, level);
  if (!p)
    return 0;
  memcpy(p->data, frame.p, frame.n);
  p->n = frame.n;
  return 1;
}
static void stream_frame(Buf *b, u64 id, u64 offset, View data, int fin) {
  var(b, fin ? 15 : 14);
  var(b, id);
  var(b, offset);
  // A two-byte QUIC varint covers the entire datagram and lets subsequent
  // writes grow a short frame in place, even across the 63-byte boundary.
  put(b, 0x4000 | data.n, 2);
  append(b, data.p, data.n);
}
static void stream_length(u8 *length, unsigned n) {
  length[0] = 0x40 | (n >> 8);
  length[1] = n;
}
static int extend_stream(Packet *p, u64 id, u64 offset, View data, int fin) {
  if (!p->n || p->data[0] != 14)
    return 0;
  View v = view(p->data + 1, p->n - 1);
  if (integer(&v) != id)
    return 0;
  u64 start = integer(&v);
  unsigned length = num(&v, 2);
  // A single, contiguous STREAM frame remains splittable after migration.
  if (v.bad || length != (0x4000 | v.n) || start + v.n != offset)
    return 0;
  stream_length(p->data + p->n - v.n - 2, v.n + data.n);
  if (data.n)
    memcpy(p->data + p->n, data.p, data.n);
  p->n += data.n;
  p->data[0] |= fin;
  return 1;
}
int quic_data(Conn *c, u64 id, u64 offset, View data, int fin) {
  Packet *p = c->last;
  int fresh = p && !p->tries && p->level == APPLICATION;
  if (fresh && p->n + data.n + 21 + c->peer.n <= c->path.confirmed &&
      extend_stream(p, id, offset, data, fin))
    return 1;
  // Multiple frames must fit on any path, even with a 20-byte DCID.
  if (!fresh || p->n + data.n + STREAM_HEADER + 41 > BASE_UDP)
    p = allocate_after(c, c->last, APPLICATION);
  if (!p)
    return 0;
  Buf b = {p->data, p->n, sizeof p->data, 0, 1};
  stream_frame(&b, id, offset, data, fin);
  p->n = b.n;
  return !b.bad;
}
// Only STREAM frames may exceed BASE_UDP. Re-encode queued data after a
// decrease, retaining its stream offset and placing FIN on the last part.
// This does not consume any additional flow credit.
static int fit_packet(Conn *c, Packet *p) {
  if (p->level != APPLICATION || p->n + 21 + c->peer.n <= c->path.confirmed)
    return 1;
  View v = view(p->data, p->n);
  u64 type = integer(&v), id = integer(&v), offset = integer(&v);
  View payload = blob(&v);
  if ((type != 14 && type != 15) || !done(v) || payload.n <= stream_room(c))
    return 0;
  View head = take(&payload, stream_room(c));
  // Preserve stream order. Appending the suffix behind the entire send
  // queue stalls readers waiting for the gap before granting more credit.
  Packet *tail = allocate_after(c, p, APPLICATION);
  if (!tail)
    return 0;
  Buf b = {tail->data, 0, sizeof tail->data, 0, 1};
  stream_frame(&b, id, offset + head.n, payload, type == 15);
  if (b.bad)
    return 0;
  tail->n = b.n;
  p->data[0] = 14;
  stream_length(p->data + (head.p - p->data) - 2, head.n);
  p->n -= payload.n;
  hio_wipe(p->data + p->n, payload.n);
  return 1;
}

static void dequeue_flight(Conn *c, Packet **link) {
  Packet *p = *link;
  *link = p->next;
  c->flight--;
  c->space[p->level].flight--;
  c->in_flight -= p->wire;
}
// A PTO copy has an independent packet number and byte charge. An ACK of
// any copy delivers its frames, but the others still count against cwnd
// until individually acknowledged or lost. Only probes pay for this walk.
static void delivered(Packet *p) {
  Packet *q = p->copy;
  while (q && q != p) {
    Packet *next = q->copy;
    hio_wipe(q->data, q->n);
    q->n = 0;
    q->copy = NULL;
    q = next;
  }
  p->copy = NULL;
}
static int needs_retry(Packet *p) {
  if (!p->copy)
    return p->n && !(p->n == 1 && p->data[0] == 1);
  Packet *prev = p->copy;
  while (prev->copy != p)
    prev = prev->copy;
  prev->copy = prev == p->copy ? NULL : p->copy;
  p->copy = NULL;
  return 0;
}
int quic_ack(Conn *c, unsigned level, View *v, u64 now) {
  Space *s = &c->space[level];
  u64 largest = integer(v), delay = integer(v), count = integer(v);
  if (v->bad || largest >= s->next || !v->n || count > (v->n - 1) / 2)
    return 0;
  // Capture the pre-ACK flight size once. Draining a single ACK range
  // must not make its remaining packets look application-limited.
  int limited = !c->first && c->in_flight + MAX_UDP < c->window;
  unsigned before = s->flight;
  int advanced = largest >= s->acked_plus_one;
  if (advanced)
    s->acked_plus_one = largest + 1;
  Packet **link = &c->sent_head;
  u64 last = largest;
  for (unsigned i = 0; i <= count; i++) {
    u64 run = integer(v);
    if (v->bad || run > last)
      return 0;
    u64 first = last - run;
    if (level == APPLICATION)
      path_ack(&c->path, first, last);
    while (*link) {
      Packet *p = *link;
      if (p->level != level || p->pn > last) {
        link = &p->next;
        continue;
      }
      if (p->pn < first)
        break;
      if (advanced && p->pn == largest) {
        u64 ms = level == APPLICATION && delay <= (UINT64_MAX >> c->delay_shift)
                     ? (delay << c->delay_shift) / 1000
                     : 0;
        rtt_sample(c, now, p->at, ms);
      }
      if (level == APPLICATION && p->wire > BASE_UDP)
        path_large_ack(&c->path, p->pn);
      c->timeouts = 0;
      delivered(p);
      increase(c, p, limited, now);
      dequeue_flight(c, link);
      release_packet(c, p);
    }
    if (i == count)
      break;
    u64 gap = integer(v);
    if (v->bad || first < gap + 2)
      return 0;
    last = first - gap - 2;
  }
  if (advanced || (c->loss_due && s->flight != before))
    c->loss_due = now;
  return 1;
}
static u64 pto_base(const Conn *c, unsigned level) {
  if (!c->srtt)
    return 1000;
  return c->srtt + (c->variation_x4 ? c->variation_x4 : 1) +
         (level == APPLICATION ? c->peer_delay : 0);
}
u64 quic_pto(const Conn *c) { return pto_base(c, c->phase == 2 ? APPLICATION : HANDSHAKE); }
// RFC 9002 §6.2. A new flight in another PN space cannot postpone a probe.
// Only the backoff exponent is shared. Time-threshold losses take priority.
static u64 probe_deadline(const Conn *c, unsigned *level) {
  u64 next = UINT64_MAX;
  if (!c->flight || c->loss_due)
    return next;
  for (unsigned i = c->phase == 2 ? APPLICATION : INITIAL; i <= (unsigned)c->phase; i++) {
    const Space *s = &c->space[i];
    if (!s->flight)
      continue;
    u64 at = s->last_sent + (pto_base(c, i) << c->timeouts);
    if (at < next) {
      next = at;
      *level = i;
    }
  }
  return next;
}
static void retry(Conn *c, Packet **link, u64 now) {
  Packet *p = *link;
  dequeue_flight(c, link);
  if (!needs_retry(p)) {
    release_packet(c, p);
    return;
  }
  if (p->level == APPLICATION && (p->tries >= 3 || c->timeouts >= 2) && p->wire > BASE_UDP &&
      c->path.confirmed > BASE_UDP)
    path_fallback(&c->path, now);
  p->next = c->first;
  c->first = p;
  if (!c->last)
    c->last = p;
}
void quic_reset_path(Conn *c, u64 now) {
  while (c->sent_head)
    retry(c, &c->sent_head, now);
  reset_congestion(c);
  c->loss_due = c->timeouts = 0;
  for (unsigned i = 0; i <= APPLICATION; i++)
    c->space[i].last_sent = 0;
  path_init(&c->path, c->path.ceiling);
}
// The first authenticated Handshake packet retires Initial keys. Retiring
// the space releases its congestion credit without simulating an ACK/loss.
void quic_discard_initial(Conn *c, u64 now) {
  Packet **link = &c->sent_head;
  while (*link) {
    Packet *p = *link;
    if (p->level == INITIAL) {
      dequeue_flight(c, link);
      release_packet(c, p);
    } else
      link = &p->next;
  }
  hio_wipe(&c->space[INITIAL], sizeof(Space));
  c->timeouts = 0;
  c->loss_due = now;
}
// RFC 9002 sections 6 and 7. Time and packet thresholds are evaluated
// independently for each PN space. Reduce cwnd once per recovery period.
static void detect_loss(Conn *c, u64 now) {
  u64 rtt = c->latest > c->srtt ? c->latest : c->srtt;
  // Before the first sample, use the RFC 9002 initial RTT. A newly
  // acknowledged ACK-only packet does not itself supply an RTT sample.
  u64 loss_delay = (9 * (rtt ? rtt : 333) + 7) / 8;
  c->loss_due = 0;
  LossRun runs[3] = {0};
  u64 first = 0, last = 0;
  unsigned smallest = 0;
  // Count at most one new burst per loss detection pass.
  Packet **link = &c->sent_head;
  while (*link) {
    Packet *p = *link;
    if (c->phase == 2 && p->level != APPLICATION) {
      dequeue_flight(c, link);
      release_packet(c, p);
      continue;
    }
    u64 acked = c->space[p->level].acked_plus_one;
    if (acked <= p->pn + 1) {
      link = &p->next;
      continue;
    }
    u64 deadline = p->at + loss_delay;
    if (acked <= p->pn + 3 && deadline > now) {
      if (!c->loss_due || deadline < c->loss_due)
        c->loss_due = deadline;
      link = &p->next;
      continue;
    }
    if (p->level == APPLICATION && c->path.confirmed > BASE_UDP) {
      if (!smallest || p->pn + 1 != first) {
        if (smallest)
          path_loss_burst(&c->path, first, last, smallest, now);
        last = p->pn;
        smallest = p->wire;
      } else if (p->wire < smallest)
        smallest = p->wire;
      first = p->pn;
    }
    congestion_loss(c, p, now, &runs[p->level]);
    retry(c, link, now);
  }
  if (smallest)
    path_loss_burst(&c->path, first, last, smallest, now);
}
static void probe_path(Conn *c, u64 now, u64 pto) {
  if (c->phase != 2 || c->sent < BASE_UDP || !c->first || c->in_flight + MAX_UDP > c->window)
    return;
  unsigned target = path_next(&c->path, now);
  if (!target)
    return;
  u64 pn = c->space[APPLICATION].next;
  int rc = quic_send(c, APPLICATION, NULL, target);
  if (rc < 0)
    path_reject(&c->path);
  else if (rc)
    path_sent(&c->path, pn, now, pto);
}
static unsigned wire_size(const Conn *c, const Packet *p) {
  if (p->level != APPLICATION)
    return BASE_UDP;
  unsigned n = p->n + 21 + c->peer.n;
  if (n > c->path.confirmed)
    return c->path.confirmed;
  if (c->space[APPLICATION].ack && n + ACK_RESERVE <= c->path.confirmed)
    n += ACK_RESERVE;
  return n;
}
static void sent(Conn *c, Packet *p, u64 now, unsigned rate) {
  c->first = p->next;
  if (!c->first)
    c->last = NULL;
  Space *s = &c->space[p->level];
  s->flight++;
  p->at = s->last_sent = now;
  p->tries++;
  p->next = c->sent_head;
  c->sent_head = p;
  c->flight++;
  c->in_flight += p->wire;
  if (rate)
    c->pace_credit = c->pace_credit > p->wire ? c->pace_credit - p->wire : 0;
}
// Probe the oldest outstanding frames in the expired space. Prefer frames
// without a second copy. Keep the original in flight even if send blocks.
static int send_probe(Conn *c, unsigned level, u64 now) {
  Packet *source = NULL;
  for (Packet *p = c->sent_head; p; p = p->next) {
    if (p->level == level && p->n && (!source || !p->copy || source->copy))
      source = p;
  }
  if (source && level == APPLICATION && c->timeouts && source->wire > BASE_UDP &&
      c->path.confirmed > BASE_UDP)
    path_fallback(&c->path, now);
  Packet *before = c->first;
  Packet *probe = allocate_after(c, NULL, level);
  if (!probe)
    return -1;
  if (source) {
    memcpy(probe->data, source->data, source->n);
    probe->n = source->n;
  } else {
    probe->data[0] = 1;
    probe->n = 1;
  }
  if (!fit_packet(c, probe))
    return -1;
  int rc = quic_send(c, level, probe, 0);
  if (rc <= 0) {
    // Roll back the temporary probe and optional PMTU suffix. A blocked
    // socket advances neither the backoff nor the last-send timestamp.
    while (c->first != before) {
      Packet *p = c->first;
      c->first = p->next;
      release_packet(c, p);
    }
    if (!before)
      c->last = NULL;
    if (rc < 0 && level == APPLICATION && c->path.confirmed > BASE_UDP) {
      path_fallback(&c->path, now);
      return 0;
    }
    return rc;
  }
  if (source && probe->next != before) {
    // The two smaller STREAM frames now own retransmission of this range.
    delivered(source);
    hio_wipe(source->data, source->n);
    source->n = 0;
  } else if (source) {
    probe->copy = source->copy ? source->copy : source;
    source->copy = probe;
  }
  sent(c, probe, now, 0);
  c->timeouts++;
  return 1;
}
static int transmit(Conn *c, Packet *p, unsigned available, unsigned budget) {
#if UDP_BATCH > 1
  if (p->level == APPLICATION && budget > 1 && p->next && !c->space[APPLICATION].ack) {
    unsigned count = 0;
    for (Packet *q = p; q && count < UDP_BATCH && count < budget; q = q->next) {
      unsigned n = q->n + 21 + c->peer.n;
      if (q->level != APPLICATION || q->tries >= 16 || n > c->path.confirmed || n > available)
        break;
      available -= n;
      count++;
    }
    if (count > 1)
      return quic_send_batch(c, p, count);
  }
#else
  (void)available;
  (void)budget;
#endif
  return quic_send(c, p->level, p, 0);
}
// Earliest work deadline for the worker timer queue. Idle connections
// sleep until an actual deadline instead of polling at a fixed interval.
static int delay_until(Conn *c, u64 now, u64 next) {
  if (c->loss_due && c->loss_due < next)
    next = c->loss_due;
  unsigned level;
  u64 probe = probe_deadline(c, &level);
  if (probe < next)
    next = probe;
  if (c->phase == 2) {
    if (c->keys.expires && c->keys.expires < next)
      next = c->keys.expires;
    Candidate *path = &c->candidate;
    if (path->expires) {
      if (path->expires < next)
        next = path->expires;
      if (!path->validated && path->tries < 3 && path->next > now && path->next < next)
        next = path->next;
    }
    if (c->first && c->path.pending && c->path.deadline > now && c->path.deadline < next)
      next = c->path.deadline;
  }
  return next > now ? (int)(next - now) : 1;
}
int quic_flush(Conn *c, u64 now) {
  u64 next = c->active + 30000;
  if (c->phase < 2 && next > c->started + HANDSHAKE_TIMEOUT_MS)
    next = c->started + HANDSHAKE_TIMEOUT_MS;
  if (now >= next)
    c->closed = 1;
  if (c->closed)
    return 1;
  if (c->candidate.expires)
    quic_validate(c, now);
  if ((c->loss_due && now >= c->loss_due) || (c->phase == 2 && c->space[HANDSHAKE].enabled))
    detect_loss(c, now);
  if (c->phase == 2)
    phase_expire(c, now);
  unsigned level = INITIAL;
  if (probe_deadline(c, &level) <= now) {
    int rc = c->timeouts >= 15 ? -1 : send_probe(c, level, now);
    if (rc < 0)
      c->closed = 1;
    if (rc <= 0)
      return 1;
  } else
    probe_path(c, now, quic_pto(c));
  unsigned rate = c->first ? pace_rate(c, now) : 0;
  unsigned budget = 32;
  while (c->first && budget && !c->closed) {
    Packet *p = c->first;
    if ((c->phase == 2 && p->level != APPLICATION) ||
        (p->level == INITIAL && !c->space[INITIAL].enabled)) {
      c->first = p->next;
      if (!c->first)
        c->last = NULL;
      release_packet(c, p);
      continue;
    }
    unsigned wire = wire_size(c, p);
    unsigned used = c->in_flight + (c->flight && c->path.pending ? c->path.candidate : 0);
    if (used + wire > c->window)
      break;
    unsigned available = c->window - used;
    if (rate && available > c->pace_credit)
      available = c->pace_credit;
    if (available < wire) {
      u64 wake = now + (wire - available + rate - 1) / rate;
      if (wake < next)
        next = wake;
      break;
    }
    if (p->tries >= (p->level == APPLICATION ? 16 : 8) || !fit_packet(c, p)) {
      c->closed = 1;
      break;
    }
    int rc = transmit(c, p, available, budget);
    if (rc < 0 && p->level == APPLICATION && c->path.confirmed > BASE_UDP) {
      path_fallback(&c->path, now);
      continue;
    }
    if (rc < 0 || c->closed) {
      c->closed = 1;
      break;
    }
    // A short batch commits only its sent prefix. The unsent tail stays
    // in FIFO order, with fresh packet numbers on the next attempt.
    if (!rc) {
      next = now + 1;
      break;
    }
    budget -= (unsigned)rc;
    while (rc--)
      sent(c, c->first, now, rate);
  }
  for (unsigned i = 0; i < 3 && !c->closed; i++) {
    if (!c->space[i].ack)
      continue;
    int rc = quic_send(c, i, NULL, 0);
    if (rc < 0)
      c->closed = 1;
    else if (!rc)
      next = now + 1;
  }
  if (c->phase == 2 && c->space[HANDSHAKE].enabled) {
    if (c->space[HANDSHAKE].ack || c->space[INITIAL].ack)
      return 1;
    hio_wipe(c->space, 2 * sizeof(Space));
  }
  if (!budget && c->first)
    return 1;
  return delay_until(c, now, next);
}
