// cc -std=c11 -Wall -Wextra -Werror quic/tests/pmtu.c -o /tmp/quic-mtu && /tmp/quic-mtu
#include "../pmtu.h"
#include <assert.h>

static void deliver(PathMtu *m, uint64_t pn, unsigned goal) {
  assert(path_next(m, 0) == goal);
  unsigned old = m->confirmed;
  path_sent(m, pn, 0, 100);
  path_ack(m, 0, pn - 1);
  assert(m->confirmed == old && m->pending);
  path_ack(m, pn, pn + 1);
  assert(m->confirmed == goal && !m->pending);
}

int main(void) {
  PathMtu p;
  path_init(&p, 65527);
  deliver(&p, 1, 1350);
  deliver(&p, 2, 1452);
  deliver(&p, 3, 1472);
  assert(path_next(&p, 1) == 0);
  path_loss_burst(&p, 4, 12, 1440, 30);
  path_loss_burst(&p, 13, 15, 1440, 31);
  assert(p.bursts == 1);
  path_large_ack(&p, 16);
  path_loss_burst(&p, 8, 10, 1440, 32);
  assert(!p.bursts);
  path_loss_burst(&p, 18, 20, 1440, 40);
  path_loss_burst(&p, 22, 25, 1440, 41);
  assert(p.confirmed == 1472);
  path_loss_burst(&p, 27, 28, 1440, 42);
  assert(p.confirmed == BASE_UDP);
  path_ack(&p, 1, 100);
  assert(p.confirmed == 1200 && path_next(&p, 30041) == 0);
  assert(path_next(&p, 30042) == 1350);
  path_sent(&p, 100, 30042, 100);
  path_fallback(&p, 30043);
  path_ack(&p, 100, 100);
  assert(p.confirmed == 1200);
  path_init(&p, 1250);
  deliver(&p, 4, 1250);
  assert(path_next(&p, 1) == 0);

  // Exercise every possible path ceiling, including non-standard tunnel sizes.
  for (unsigned cap = 1200; cap <= 1472; cap++) {
    path_init(&p, 1472);
    uint64_t now = 1;
    for (uint64_t pn = 1; pn < 50; pn++) {
      unsigned n = path_next(&p, now);
      if (!n)
        break;
      assert(n > p.confirmed && n <= 1472);
      path_sent(&p, pn, now, 100);
      assert(!path_next(&p, now + 999));
      if (n <= cap)
        path_ack(&p, pn, pn);
      else
        now += 1000;
      assert(p.confirmed <= cap);
    }
    assert(cap - p.confirmed < 16);
  }
  path_init(&p, 1472);
  assert(path_next(&p, 0) == 1350);
  path_reject(&p);
  assert(path_next(&p, 1) < 1350);
  return 0;
}
