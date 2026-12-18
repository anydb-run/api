#ifndef ANYDB_QUIC_SCHEDULER_H
#define ANYDB_QUIC_SCHEDULER_H
#include "transport.h"

// One indexed timer per connection. No tombstones, reallocation, or stale
// pointers after a reschedule or close. Slot zero means disarmed.
static inline void timer_put(Listener *l, unsigned i, Conn *c) {
  l->timers[i] = c;
  c->timer_slot = i;
}
static inline void timer_place(Listener *l, unsigned i, Conn *c) {
  if (i > 1 && c->deadline < l->timers[i / 2]->deadline) {
    do {
      timer_put(l, i, l->timers[i / 2]);
      i /= 2;
    } while (i > 1 && c->deadline < l->timers[i / 2]->deadline);
  } else {
    while (2 * i <= l->timer_count) {
      unsigned child = 2 * i;
      if (child < l->timer_count && l->timers[child + 1]->deadline < l->timers[child]->deadline)
        child++;
      if (c->deadline <= l->timers[child]->deadline)
        break;
      timer_put(l, i, l->timers[child]);
      i = child;
    }
  }
  timer_put(l, i, c);
}
static inline void timer_arm(Conn *c, u64 deadline) {
  if (c->timer_slot && c->deadline == deadline)
    return;
  c->deadline = deadline;
  Listener *l = c->owner;
  timer_place(l, c->timer_slot ? c->timer_slot : ++l->timer_count, c);
}
static inline void timer_disarm(Conn *c) {
  unsigned i = c->timer_slot;
  if (!i)
    return;
  Listener *l = c->owner;
  Conn *last = l->timers[l->timer_count];
  l->timers[l->timer_count--] = NULL;
  c->timer_slot = 0;
  if (last != c)
    timer_place(l, i, last);
}

// Coalesce a batch of arrivals, writes and timer expirations into one
// transport operation. Only the worker owning this listener mutates queues.
static inline void quic_schedule(Conn *c) {
  ConnQueue *q = &c->owner->work;
  if (c->work_next || q->tail == c)
    return;
  if (q->tail)
    q->tail->work_next = c;
  else
    q->head = c;
  q->tail = c;
}
static inline Conn *work_pop(Listener *l) {
  Conn *c = l->work.head;
  if (c) {
    l->work.head = c->work_next;
    if (!l->work.head)
      l->work.tail = NULL;
    c->work_next = NULL;
  }
  return c;
}

// A connection is either waiting for accept or providing an application
// event, never both. A consumer need not drain events to release a handle.
static inline void event_push(ConnQueue *q, Conn *c) {
  if (c->event_next || q->tail == c)
    return;
  c->event_prev = q->tail;
  if (q->tail)
    q->tail->event_next = c;
  else
    q->head = c;
  q->tail = c;
}
// Timer-only work (pacing, PTO, EAGAIN retries) does not make receive
// data or flow credit available. Wake readers on input and closure only.
static inline void schedule_input(Conn *c) {
  quic_schedule(c);
  if (c->taken)
    event_push(&c->owner->events, c);
}
static inline void event_remove(ConnQueue *q, Conn *c) {
  if (c->event_prev)
    c->event_prev->event_next = c->event_next;
  else if (q->head == c)
    q->head = c->event_next;
  else
    return;
  if (c->event_next)
    c->event_next->event_prev = c->event_prev;
  else
    q->tail = c->event_prev;
  c->event_prev = c->event_next = NULL;
}
static inline void schedule_open(Conn *c) {
  Listener *l = c->owner;
  c->next = l->head;
  if (l->head)
    l->head->prev = c;
  l->head = c;
  l->count++;
  c->local_id = ++l->next_id;
  c->opening = 1;
  l->opening++;
  event_push(&l->accept, c);
  l->pending++;
  quic_schedule(c);
}
static inline void update_opening(Conn *c) {
  if (c->opening && (c->closed || (c->taken && c->phase == 2))) {
    c->owner->opening--;
    c->opening = 0;
  }
}
static inline Conn *schedule_accept(Listener *l) {
  Conn *c = l->accept.head;
  if (c) {
    event_remove(&l->accept, c);
    l->pending--;
    c->taken = 1;
    update_opening(c);
  }
  return c;
}
static inline u64 schedule_next_event(Listener *l) {
  Conn *c = l->events.head;
  if (!c)
    return 0;
  event_remove(&l->events, c);
  return c->local_id;
}
static inline void schedule_closed(Conn *c) {
  Listener *l = c->owner;
  timer_disarm(c);
  if (!c->taken) {
    event_remove(&l->accept, c);
    l->pending--;
  } else if (c->refs) {
    event_push(&l->events, c);
    return;
  } else
    event_remove(&l->events, c);
  if (c->prev)
    c->prev->next = c->next;
  else
    l->head = c->next;
  if (c->next)
    c->next->prev = c->prev;
  l->count--;
  quic_dispose(c);
}
static inline int schedule_tick(Listener *l, u64 now) {
  // Bound timer work independently of the socket receive batch.
  for (unsigned i = 0; i < 64 && l->timer_count && l->timers[1]->deadline <= now; i++) {
    Conn *c = l->timers[1];
    timer_disarm(c);
    quic_schedule(c);
  }
  Conn *c;
  while ((c = work_pop(l))) {
    int delay = quic_flush(c, now);
    update_opening(c);
    if (c->closed) {
      schedule_closed(c);
      continue;
    }
    timer_arm(c, now + delay);
  }
  if (!l->timer_count)
    return 50;
  u64 next = l->timers[1]->deadline;
  return next <= now ? 1 : next - now > 50 ? 50 : (int)(next - now);
}
#endif
