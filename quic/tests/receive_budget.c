// cc -std=c11 -D_DEFAULT_SOURCE -O2 quic/tests/receive_budget.c quic/stream.c -o /tmp/quic-budget
#include "../transport.h"
#include <assert.h>

int quic_enqueue(Conn *c, unsigned level, View frame) {
  assert(level == APPLICATION && frame.n);
  while (frame.n) {
    u64 type = integer(&frame);
    if (type == 4)
      return 1;
    if (type == 16)
      assert(integer(&frame) == c->rx_limit);
    else if (type == 17) {
      Stream *s = quic_stream(c, integer(&frame));
      assert(s && !s->in.fin && !s->detached && integer(&frame) == s->rx_limit);
    } else
      assert(type == 18 && integer(&frame) == c->max_bidi);
  }
  return done(frame);
}

static int frame(Conn *c, unsigned id, unsigned off, u64 type) {
  Buf b = {0};
  var(&b, id);
  if (type == 4)
    var(&b, 0);
  var(&b, off);
  if (type != 4)
    put(&b, 42, 1);
  View v = view(b.p, b.n);
  int ok = quic_stream_frame(c, type, &v);
  assert(done(v));
  clear_buf(&b);
  return ok;
}

static void test_shared_limit(void) {
  Listener worker = {.rx_blocks = MAX_RX_BLOCKS - 2}, other = {0};
  Conn a = {.owner = &worker}, b = {.owner = &worker};
  quic_init_streams(&a);
  quic_init_streams(&b);
  Stream *first = quic_stream(&a, 0), *second = quic_stream(&b, 0);
  assert(first && second);
  assert(frame(&a, 0, 4095, 12));
  assert(frame(&b, 0, 0, 13));
  assert(worker.rx_blocks == MAX_RX_BLOCKS);
  // Duplicates and gap fills in charged blocks still work at capacity.
  assert(frame(&a, 0, 4095, 12));
  u8 data[4096] = {0};
  assert(quic_insert(&first->in, 0, view(data, 4095), 0, MAX_DATA));
  Input handshake = {.owner = &worker}, independent = {.owner = &other};
  assert(!quic_insert(&handshake, 0, view(data, 1), 0, 65536));
  assert(!handshake.head && worker.rx_blocks == MAX_RX_BLOCKS);
  assert(quic_insert(&independent, 0, view(data, 1), 0, 65536));
  assert(other.rx_blocks == 1);
  quic_drop_input(&independent);
  assert(!other.rx_blocks);
  assert(quic_read_stream(&a, first, data, 4096) == 4096 && data[4095] == 42);
  assert(worker.rx_blocks == MAX_RX_BLOCKS - 1);
  assert(quic_insert(&handshake, 0, view(data, 1), 0, 65536));
  assert(quic_read_stream(&b, second, data, 1) == 1 && data[0] == 42);
  assert(quic_read_stream(&b, second, data, 1) == -2);
  assert(worker.rx_blocks == MAX_RX_BLOCKS - 1);
  quic_drop_input(&handshake);
  assert(worker.rx_blocks == MAX_RX_BLOCKS - 2);
  quic_release_stream(&b, second);
  assert(frame(&a, 0, 4096, 4));
  assert(!a.streams && !b.streams);
  quic_pool_clear(&worker);
  quic_pool_clear(&other);
}

static void test_abandon(void) {
  Listener worker = {0};
  Conn c = {.owner = &worker};
  quic_init_streams(&c);
  assert(frame(&c, 0, 8192, 12) && worker.rx_blocks == 1);
  assert(frame(&c, 0, 8193, 4) && !worker.rx_blocks && !c.streams);
  assert(frame(&c, 2, 8192, 12) && worker.rx_blocks == 1);
  Stream *uni = c.streams;
  uni->taken = 1;
  c.pending--;
  quic_release_stream(&c, uni);
  assert(!worker.rx_blocks && !uni->in.head);
  worker.rx_blocks = MAX_RX_BLOCKS;
  assert(frame(&c, 2, 12288, 13) && !uni->in.head && uni->in.fin);
  assert(!frame(&c, 2, 12289, 12)); // final size remains binding
  assert(worker.rx_blocks == MAX_RX_BLOCKS);
  assert(c.received == c.consumed && c.consumed == 8193 + 12289);
  free(uni);
  quic_pool_clear(&worker);
}

static void consume_data(Conn *c, Stream *s, unsigned count) {
  u8 block[4096] = {0};
  for (unsigned n = 0; n < count; n += sizeof block) {
    assert(quic_insert(&s->in, s->in.consumed, view(block, sizeof block), 0, s->rx_limit));
    c->received += sizeof block;
    assert(c->received <= c->rx_limit);
    assert(quic_read_stream(c, s, block, sizeof block) == sizeof block);
  }
}

static void test_adaptive_windows(void) {
  Listener worker = {0};
  Conn c = {.owner = &worker, .active = clock_ms(), .srtt = 1000};
  quic_init_streams(&c);
  Stream *s = quic_stream(&c, 0);
  assert(c.rx_limit == INITIAL_DATA && s->rx_limit == INITIAL_STREAM_DATA);
  consume_data(&c, s, INITIAL_DATA / 2);
  assert(c.rx.size == 2 * INITIAL_DATA && c.rx_limit == c.consumed + c.rx.size);
  assert(s->rx.size == 4 * INITIAL_STREAM_DATA);
  u64 limit = s->rx_limit;
  // Slow consumers and worker pressure defer grants without revoking credit.
  c.srtt = 1;
  s->rx.since = clock_ms() - 10;
  consume_data(&c, s, 384 << 10);
  assert(s->rx.size == 2 * INITIAL_STREAM_DATA && s->rx_limit == limit);
  worker.rx_blocks = MAX_RX_BLOCKS * 3 / 4;
  c.srtt = 1000;
  consume_data(&c, s, INITIAL_STREAM_DATA);
  assert(s->rx.size == INITIAL_STREAM_DATA && s->rx_limit == limit);
  worker.rx_blocks = 0;
  // A known final size needs no further MAX_STREAM_DATA, even across a gap.
  assert(quic_insert(&s->in, limit, view(NULL, 0), 1, limit));
  consume_data(&c, s, INITIAL_STREAM_DATA);
  assert(s->rx_limit == limit && s->in.consumed == limit);
  quic_release_stream(&c, s);
  assert(!c.streams && !worker.rx_blocks);
  quic_pool_clear(&worker);
}

static void test_reset_credit(void) {
  Conn c = {.active = clock_ms(), .srtt = 1000};
  quic_init_streams(&c);
  Stream *s = quic_stream(&c, 0);
  s->taken = 1;
  assert(frame(&c, 0, INITIAL_STREAM_DATA, 4));
  assert(frame(&c, 0, INITIAL_STREAM_DATA, 4));
  assert(c.consumed == INITIAL_STREAM_DATA && s->reset);
  quic_release_stream(&c, s);
  assert(frame(&c, 4, INITIAL_STREAM_DATA, 4));
  assert(c.consumed == INITIAL_DATA / 2 && c.rx_limit == c.consumed + INITIAL_DATA);
  assert(!c.streams && c.rx.size == INITIAL_DATA);
}

static void test_window_cap(void) {
  Conn c = {.active = clock_ms(), .srtt = 1000};
  quic_init_streams(&c);
  Stream *s = quic_stream(&c, 0);
  // Model an established bulk transfer just before both refill thresholds.
  unsigned n = MAX_DATA / 2 - 4096;
  s->rx_limit = c.rx_limit = s->rx.size = c.rx.size = MAX_DATA;
  s->rx.delivered = c.rx.delivered = n;
  s->in.consumed = s->in.high = c.consumed = c.received = n;
  consume_data(&c, s, 4096);
  assert(c.rx.size == MAX_DATA && s->rx.size == MAX_DATA);
  assert(c.rx_limit == c.consumed + MAX_DATA && s->rx_limit == c.rx_limit);
  assert(frame(&c, 0, c.consumed, 4) && !c.streams);
}

int main(void) {
  test_shared_limit();
  test_abandon();
  test_adaptive_windows();
  test_reset_credit();
  test_window_cap();
  return 0;
}
