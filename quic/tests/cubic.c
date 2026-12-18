// cc -std=c11 -O2 quic/tests/cubic.c -o /tmp/quic-cubic && /tmp/quic-cubic
#include "../congestion.h"
#undef NDEBUG
#include <assert.h>

static void start(Conn *c) {
  reset_congestion(c);
  path_init(&c->path, MAX_UDP);
  c->phase = APPLICATION;
  rtt_sample(c, 51, 1, 0);
}
static void loss(Conn *c, u64 now) {
  LossRun run = {0};
  Packet lost = {.level = APPLICATION, .pn = 10, .at = now - 1};
  congestion_loss(c, &lost, now, &run);
}
static void test_decrease(void) {
  Conn c = {0};
  start(&c);
  assert(pace_rate(&c, 60) == 480);
  Packet p = {.at = 60, .wire = BASE_UDP};
  increase(&c, &p, 1, 100);
  assert(c.window == INITIAL_WINDOW);
  increase(&c, &p, 0, 100);
  assert(c.window == INITIAL_WINDOW + BASE_UDP);
  start(&c);
  loss(&c, 100);
  assert(c.window == 8400 && c.threshold == 8400 && c.cubic.peak == 12000);
  assert(pace_rate(&c, 100) == 210);
  loss(&c, 101);
  increase(&c, &p, 0, 101);
  assert(c.window == 8400 && !c.cubic.mtu);
  loss(&c, 200);
  assert(c.window == 5880 && c.cubic.peak == 7140 && c.cubic.prior == 8400);
  for (unsigned i = 3; i < 10; i++)
    loss(&c, i * 100);
  assert(c.window == 2 * BASE_UDP);
  p.at = 901;
  increase(&c, &p, 0, 951);
  assert(c.window == 3000 && c.cubic.k_ms == 0);
  reset_congestion(&c);
  assert(!c.cubic.peak && !c.cubic.estimate && c.window == INITIAL_WINDOW);
}
static void test_curve(void) {
  Conn c = {0};
  start(&c);
  c.window = 12800;
  loss(&c, 100);
  Packet p = {.at = 110, .wire = BASE_UDP};
  increase(&c, &p, 0, 160);
  assert(c.cubic.k_ms == 2000);
  assert(cubic_curve(&c.cubic, 0) == 8960);
  assert(cubic_curve(&c.cubic, 1000) == 12320);
  assert(cubic_curve(&c.cubic, 2000) == 12800);
  assert(cubic_curve(&c.cubic, 3000) == 13280);
  assert(c.window == 9045); // Reno-friendly alpha = 9/17
  p.at = 160;
  increase(&c, &p, 0, 1160);
  assert(c.cubic.elapsed == 1000 && c.window == 9488);
  unsigned before = c.window;
  increase(&c, &p, 1, 5000);
  p.at = 10000;
  increase(&c, &p, 0, 10050);
  assert(c.cubic.elapsed == 1000 && c.window > before);
  p.at = 50000;
  increase(&c, &p, 0, 50050);
  assert(c.cubic.elapsed == 1050);
  c.path.confirmed = MAX_UDP;
  increase(&c, &p, 0, 50100);
  assert(!c.cubic.elapsed && c.cubic.mtu == MAX_UDP);
}
static void test_limits(void) {
  Conn c = {0};
  start(&c);
  c.window = MAX_WINDOW;
  loss(&c, 100);
  Packet p = {.at = 101, .wire = 32};
  unsigned before = c.window;
  for (unsigned i = 0; i < 100; i++)
    increase(&c, &p, 0, 151);
  assert(c.window > before && c.window < before + 5);
  p.wire = BASE_UDP;
  for (unsigned i = 0; i < MAX_QUEUE; i++) {
    before = c.window;
    increase(&c, &p, 0, UINT64_MAX - 1);
    assert(c.window >= before && c.window <= before + BASE_UDP / 2 && c.window <= MAX_WINDOW);
  }
  assert(c.cubic.elapsed == CUBIC_END && c.window == MAX_WINDOW);
  start(&c);
  c.window = MAX_WINDOW - 10;
  increase(&c, &p, 0, 110);
  assert(c.window == MAX_WINDOW);
}
static void test_persistent(void) {
  Conn c = {0};
  start(&c);
  LossRun run = {0};
  Packet p = {.level = APPLICATION, .pn = 11, .at = 900, .wire = BASE_UDP};
  congestion_loss(&c, &p, 1000, &run);
  p.pn--;
  p.at = 100;
  congestion_loss(&c, &p, 1000, &run);
  assert(c.window == 2400 && c.threshold == 8400 && c.pace_credit == 2400);
  assert(!c.cubic.peak && !c.cubic.prior && !c.cubic.estimate);
  p.at = 1001;
  for (int i = 0; i < 5; i++)
    increase(&c, &p, 0, 1051);
  assert(c.window == 8400 && !c.cubic.mtu);
  increase(&c, &p, 0, 1051);
  assert(c.cubic.k_ms == 0 && c.window > 8400);
}
int main(void) {
  test_decrease();
  test_curve();
  test_limits();
  test_persistent();
  return 0;
}
