#include "transport.h"
// Only out-of-order bytes need a bitmap. A block with no holes can be
// appended and drained using just its contiguous prefix length.
static void block_write(Block *p, unsigned i, const u8 *src, unsigned n) {
  unsigned end = i + n;
  if (end <= p->ready)
    return;
  if (i < p->ready) {
    src += p->ready - i;
    i = p->ready;
  }
  if (i == p->ready && p->ready == p->high) {
    memcpy(p->data + i, src, end - i);
    p->high = p->ready = end;
    return;
  }
  int fills = i == p->ready;
  if (end > p->high)
    p->high = end;
  while (i < end) {
    if (!(i & 7) && end - i >= 8 && !p->seen[i >> 3]) {
      unsigned bytes = 8;
      while (i + bytes + 8 <= end && !p->seen[(i + bytes) >> 3])
        bytes += 8;
      memcpy(p->data + i, src, bytes);
      memset(p->seen + (i >> 3), 255, bytes >> 3);
      i += bytes;
      src += bytes;
    } else {
      unsigned mask = 1u << (i & 7);
      if (!(p->seen[i >> 3] & mask)) {
        p->seen[i >> 3] |= mask;
        p->data[i] = *src;
      }
      i++;
      src++;
    }
  }
  if (fills) {
    while (i < p->high && (p->seen[i >> 3] & (1u << (i & 7))))
      i += (!(i & 7) && p->seen[i >> 3] == 255) ? 8 : 1;
    p->ready = i;
  }
}
// Sparse 4 KiB blocks. Duplicates never overwrite data already queued
// for the application, and consumed ranges cannot be reintroduced.
int quic_insert(Input *in, u64 off, View b, int fin, u64 limit) {
  if (b.bad || off > limit || b.n > limit - off)
    return 0;
  u64 end = (off + b.n);
  if ((in->fin && end > in->high) || (fin && end < in->high))
    return 0;
  if (fin)
    in->fin = 1;
  if (end > in->high)
    in->high = end;
  if (end <= in->consumed)
    return 1;
  if (off < in->consumed) {
    take(&b, in->consumed - off);
    off = in->consumed;
  }
  Block **slot = in->tail && off >= in->tail->start ? &in->tail : &in->head;
  while (b.n) {
    u64 start = off & ~4095ULL;
    while (*slot && (*slot)->start < start)
      slot = &(*slot)->next;
    if (!*slot || (*slot)->start != start) {
      Listener *l = in->owner;
      if (l && l->rx_blocks >= MAX_RX_BLOCKS)
        return 0;
      Block *p = l && l->rx_cached ? l->rx_free[--l->rx_cached] : calloc(1, sizeof *p);
      if (!p)
        return 0;
      if (l)
        l->rx_blocks++;
      p->start = start;
      p->next = *slot;
      *slot = p;
      if (!p->next)
        in->tail = p;
    }
    Block *p = *slot;
    unsigned i = off - start, n = 4096 - i;
    if (n > b.n)
      n = b.n;
    block_write(p, i, b.p, n);
    off += n;
    take(&b, n);
  }
  return 1;
}
static void drop_head(Input *in) {
  Block *b = in->head;
  in->head = b->next;
  if (!in->head)
    in->tail = NULL;
  Listener *l = in->owner;
  if (l) {
    l->rx_blocks--;
    if (l->rx_cached < sizeof l->rx_free / sizeof *l->rx_free) {
      memset(b, 0, sizeof *b);
      l->rx_free[l->rx_cached++] = b;
      return;
    }
  }
  hio_wipe(b, sizeof *b);
  free(b);
}
void quic_drop_input(Input *in) {
  while (in->head)
    drop_head(in);
}
int quic_input_read(Input *in, u8 *buf, int cap) {
  int n = 0;
  while (in->head && in->consumed >= in->head->start && n < cap) {
    Block *p = in->head;
    unsigned start = in->consumed - p->start;
    if (start >= p->ready)
      break;
    unsigned count = p->ready - start;
    if (count > (unsigned)(cap - n))
      count = cap - n;
    memcpy(buf + n, p->data + start, count);
    in->consumed += count;
    n += count;
    if (start + count == sizeof p->data)
      drop_head(in);
  }
  if (in->fin && in->consumed == in->high) {
    quic_drop_input(in);
    if (!n)
      return -2;
  }
  return n;
}

// Each slot names exactly one admissible bidirectional stream. Replace
// its number on retirement. A long-lived early request cannot hold up
// other slots, and late retransmits never recreate a completed request.
void quic_init_streams(Conn *c) {
  c->rx_limit = c->rx.size = INITIAL_DATA;
  c->rx.since = c->active;
  c->max_bidi = c->next_bidi = BIDI_COUNT;
  for (unsigned i = 0; i < BIDI_COUNT; i++)
    c->slots[i] = i;
}
static int find_slot(Conn *c, u64 index) {
  unsigned preferred = index % BIDI_COUNT;
  if (c->slots[preferred] == index)
    return (int)preferred;
  for (unsigned i = 0; i < BIDI_COUNT; i++)
    if (c->slots[i] == index)
      return (int)i;
  return -1;
}
Stream *quic_stream(Conn *c, u64 id) {
  for (Stream *s = c->streams; s; s = s->next)
    if (s->id == id)
      return s;
  int slot = -1;
  if (!(id & 3)) {
    if (id / 4 >= c->max_bidi || (slot = find_slot(c, id / 4)) < 0)
      return NULL;
  } else if (id != 3 && ((id & 1) || id / 4 >= 8))
    return NULL;
  Stream *s = calloc(1, sizeof *s);
  if (!s)
    return NULL;
  s->slot = slot;
  s->in.owner = c->owner;
  s->id = id;
  s->credit = id == 3 ? c->uni : c->bidi;
  s->rx_limit = s->rx.size = id & 2 ? INITIAL_UNI_DATA : INITIAL_STREAM_DATA;
  s->rx.since = c->active;
  s->next = c->streams;
  c->streams = s;
  return s;
}
static int retired(Conn *c, u64 id) {
  return !(id & 3) && id / 4 < c->max_bidi && find_slot(c, id / 4) < 0;
}
// Refill after half a window. Count application reads separately from
// abandoned bytes so RESET_STREAM final sizes cannot inflate the window.
static int refill(const Conn *c, RxWindow *w, u64 *limit, unsigned floor,
                  u64 consumed, unsigned delivered) {
  w->delivered += delivered;
  if (consumed + w->size / 2 < *limit)
    return 0;
  u64 now = w->delivered ? clock_ms() : 0;
  int measured = now && w->since && c->srtt;
  int pressure = c->owner && c->owner->rx_blocks >= MAX_RX_BLOCKS * 3 / 4;
  if (pressure || (measured && now - w->since >= 4 * c->srtt)) {
    if (w->size > floor)
      w->size /= 2;
  } else if (measured && now - w->since <= c->srtt &&
             w->delivered >= w->size / 2 && w->size < MAX_DATA) {
    w->size *= 2;
  }
  w->since = now;
  w->delivered = 0;
  // A smaller target delays future grants. Advertised offsets never recede.
  u64 next = consumed + w->size;
  if (next >= (1ULL << 62))
    next = (1ULL << 62) - 1;
  if (next <= *limit)
    return 0;
  *limit = next;
  return 1;
}
static void credit(Conn *c, Stream *s, u64 bytes) {
  c->consumed += bytes;
  unsigned read = s->detached || s->reset ? 0 : (unsigned)bytes;
  u8 data[40];
  Buf b = {data, 0, sizeof data, 0, 1};
  if (refill(c, &c->rx, &c->rx_limit, INITIAL_DATA, c->consumed, read)) {
    var(&b, 16);
    var(&b, c->rx_limit);
  }
  if (read && !s->in.fin &&
      refill(c, &s->rx, &s->rx_limit, s->slot < 0 ? INITIAL_UNI_DATA : INITIAL_STREAM_DATA,
             s->in.consumed, read)) {
    var(&b, 17);
    var(&b, s->id);
    var(&b, s->rx_limit);
  }
  if (c->next_bidi - c->max_bidi >= BIDI_COUNT / 4) {
    c->max_bidi = c->next_bidi;
    var(&b, 18);
    var(&b, c->max_bidi);
  }
  if (b.n && !quic_enqueue(c, APPLICATION, view(data, b.n)))
    c->closed = 1;
}
int quic_read_stream(Conn *c, Stream *s, u8 *dst, int cap) {
  int n = quic_input_read(&s->in, dst, cap);
  if (n > 0)
    credit(c, s, n);
  return n;
}
static int reset_send(Conn *c, Stream *s, u64 code) {
  if (s->fin)
    return 1;
  u8 data[25];
  Buf b = {data, 0, sizeof data, 0, 1};
  var(&b, 4);
  var(&b, s->id);
  var(&b, code);
  var(&b, s->sent);
  s->fin = 1;
  return quic_enqueue(c, APPLICATION, view(data, b.n));
}
static void discard(Conn *c, Stream *s) {
  quic_drop_input(&s->in);
  u64 unread = s->in.high - s->in.consumed;
  s->in.consumed = s->in.high;
  credit(c, s, unread);
}
void quic_release_stream(Conn *c, Stream *s) {
  s->detached = 1;
  if (s->slot >= 0 && !reset_send(c, s, 0)) {
    c->closed = 1;
    return;
  }
  int retire = s->slot >= 0 && s->in.fin;
  if (retire)
    c->slots[s->slot] = c->next_bidi++;
  discard(c, s);
  if (!retire)
    return;
  Stream **link = &c->streams;
  while (*link != s)
    link = &(*link)->next;
  *link = s->next;
  free(s);
}
int quic_stream_frame(Conn *c, u64 type, View *v) {
  u64 id = integer(v);
  if (type == 17 || type == 5) {
    u64 x = integer(v);
    if (v->bad || (id & 3) == 2)
      return 0;
    Stream *s = quic_stream(c, id);
    if (!s)
      return retired(c, id);
    if (type == 5)
      return reset_send(c, s, x);
    if (x > s->credit)
      s->credit = x;
    return 1;
  }
  if (id & 1)
    return 0;
  int reset = type == 4;
  if (reset)
    integer(v);
  u64 off = type & 4 ? integer(v) : 0;
  View data = reset ? view(NULL, 0) : type & 2 ? blob(v) : take(v, v->n);
  if (v->bad)
    return 0;
  Stream *s = quic_stream(c, id);
  if (!s)
    return retired(c, id);
  u64 before = s->in.high;
  u64 end = off + data.n;
  if (end > before && end - before > c->rx_limit - c->received)
    return 0;
  // Keep final-size and flow-control validation for late data on an
  // abandoned stream without allocating buffers no reader can consume.
  if (s->detached || s->reset) {
    off = end;
    data = view(NULL, 0);
  }
  if (!quic_insert(&s->in, off, data, reset || (type & 1), s->rx_limit))
    return 0;
  c->received += s->in.high - before;
  if (reset) {
    if (s->readable && !s->taken && !s->reset)
      c->pending--;
    s->reset = 1;
    if (s->taken && !s->detached)
      discard(c, s);
  } else if (!s->readable && !s->reset) {
    s->readable = 1;
    c->pending++;
  }
  if (s->detached || (s->reset && !s->taken))
    quic_release_stream(c, s);
  return !c->closed;
}
