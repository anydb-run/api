// cc -std=c11 -D_DEFAULT_SOURCE -O2 quic/tests/scheduler.c -o /tmp/quic-scheduler
#include "../scheduler.h"
#include <assert.h>

static unsigned flushes, disposals;
int quic_flush(Conn *c, u64 now) {
  flushes++;
  if (c->active && now >= c->active)
    c->closed = 1;
  return c->closed || !c->active ? 30000 : (int)(c->active - now);
}
void quic_dispose(Conn *c) {
  assert(!c->refs && !c->timer_slot);
  disposals++;
  free(c);
}
static Conn *open_connection(Listener *l, u64 expires) {
  Conn *c = calloc(1, sizeof *c);
  assert(c);
  c->owner = l;
  c->active = expires;
  schedule_open(c);
  return c;
}
static Conn *accept_connection(Listener *l) {
  Conn *c = schedule_accept(l);
  assert(c);
  c->refs++;
  return c;
}
static void release_connection(Conn *c) {
  c->refs--;
  c->closed = 1;
  quic_schedule(c);
}
static void test_lifecycle(void) {
  Listener l = {0};
  Conn *a = open_connection(&l, 5000), *b = open_connection(&l, 8000),
       *d = open_connection(&l, 5000);
  b->closed = 1;
  schedule_tick(&l, 0);
  assert(l.opening == 2 && l.pending == 2 && l.count == 2 && disposals == 1);
  assert(l.head == d && !l.head->prev && d->next == a && a->prev == d);
  d->phase = 2;
  assert(accept_connection(&l) == a && l.opening == 2);
  assert(accept_connection(&l) == d && l.opening == 1);
  assert(!l.pending && !schedule_next_event(&l));
  a->phase = 2;
  schedule_input(a);
  schedule_input(d);
  schedule_input(a);
  schedule_tick(&l, 1);
  assert(!l.opening && flushes == 5);
  schedule_input(a);
  schedule_tick(&l, 2);
  assert(schedule_next_event(&l) == a->local_id);
  assert(schedule_next_event(&l) == d->local_id);
  assert(!schedule_next_event(&l));
  release_connection(a);
  schedule_tick(&l, 3);
  assert(!l.events.head && disposals == 2 && l.count == 1);
  u64 id = d->local_id;
  assert(schedule_tick(&l, 4993) == 7);
  schedule_tick(&l, 5000);
  assert(d->closed && l.count == 1 && !l.timer_count);
  assert(schedule_next_event(&l) == id && !schedule_next_event(&l));
  release_connection(d);
  schedule_tick(&l, 5001);
  assert(!l.count && !l.head && !l.timer_count && !l.events.head && !l.events.tail &&
         disposals == 3);
}
static void verify_heap(Listener *l) {
  for (unsigned i = 1; i <= l->timer_count; i++) {
    assert(l->timers[i]->timer_slot == i);
    if (i > 1)
      assert(l->timers[i]->deadline >= l->timers[i / 2]->deadline);
  }
}
static void test_idle_and_rearm(void) {
  Listener l = {0};
  Conn *connections[MAX_CONNECTIONS];
  for (unsigned i = 0; i < MAX_CONNECTIONS; i++) {
    Conn *c = open_connection(&l, 30000);
    c->phase = 2;
    connections[i] = accept_connection(&l);
  }
  assert(schedule_tick(&l, 0) == 50);
  while (schedule_next_event(&l)) {
  }
  assert(l.timer_count == MAX_CONNECTIONS);
  unsigned before = flushes;
  for (unsigned i = 1; i <= 200; i++)
    assert(schedule_tick(&l, i) == 50);
  assert(flushes == before);
  Conn *only = connections[MAX_CONNECTIONS / 2];
  schedule_input(only);
  schedule_input(only);
  schedule_tick(&l, 201);
  assert(flushes == before + 1 && schedule_next_event(&l) == only->local_id &&
         !schedule_next_event(&l));
  // Rearm earlier after a write, then later after an ACK.
  timer_arm(only, 210);
  assert(schedule_tick(&l, 202) == 8);
  timer_arm(only, 30000);
  assert(schedule_tick(&l, 210) == 50 && flushes == before + 1);
  // A send retry can reschedule a timer without waking the reader.
  timer_arm(only, 211);
  assert(schedule_tick(&l, 211) == 50 && flushes == before + 2);
  assert(!schedule_next_event(&l));
  u32 seed = 123;
  for (unsigned i = 0; i < 12000; i++) {
    seed = seed * 1664525U + 1013904223U;
    Conn *c = connections[(seed >> 16) % MAX_CONNECTIONS];
    if (seed % 3 == 0)
      timer_disarm(c);
    else
      timer_arm(c, 500 + seed % 30000);
    verify_heap(&l);
  }
  for (unsigned i = 0; i < MAX_CONNECTIONS; i++) {
    Conn *c = connections[i];
    timer_arm(c, 30000);
    // The application can ignore notifications, even during cleanup.
    event_push(&l.events, c);
  }
  assert(schedule_tick(&l, 30000) == 1 && l.timer_count == MAX_CONNECTIONS - 64);
  for (unsigned i = 0; i < MAX_CONNECTIONS; i++)
    release_connection(connections[i]);
  schedule_tick(&l, 30001);
  assert(!l.count && !l.timer_count && !l.head && !l.events.head && !l.events.tail);
  assert(!schedule_next_event(&l));
}
int main(void) {
  test_lifecycle();
  test_idle_and_rearm();
  return 0;
}
