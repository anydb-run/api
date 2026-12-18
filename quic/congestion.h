#ifndef ANYDB_QUIC_CONGESTION_H
#define ANYDB_QUIC_CONGESTION_H
#include "transport.h"

// The send queue bounds memory independently of the byte window. Keep
// fractional milliseconds in the RTT filters to avoid truncating a stream
// of small corrections to zero on low-latency paths.
enum { INITIAL_WINDOW = 10 * BASE_UDP, MAX_WINDOW = MAX_QUEUE * MAX_UDP };
static void reset_congestion(Conn *c) {
  c->latest = c->min_rtt = c->srtt = c->recovery_start = 0;
  c->sample_start = c->smoothed_x8 = c->variation_x4 = c->pace_at = 0;
  c->pace_credit = INITIAL_WINDOW;
  c->cubic = (Cubic){0};
  c->window = INITIAL_WINDOW;
  c->threshold = UINT_MAX;
}
static void rtt_sample(Conn *c, u64 now, u64 sent, u64 delay) {
  u64 sample = now > sent ? now - sent : 1;
  c->latest = sample;
  if (!c->min_rtt) {
    c->sample_start = now;
    c->min_rtt = c->srtt = sample;
    c->smoothed_x8 = 8 * sample;
    c->variation_x4 = 2 * sample;
    return;
  }
  if (sample < c->min_rtt)
    c->min_rtt = sample;
  if (delay > c->peer_delay)
    delay = c->peer_delay;
  if (sample >= c->min_rtt + delay)
    sample -= delay;
  u64 diff = sample > c->srtt ? sample - c->srtt : c->srtt - sample;
  c->variation_x4 = (3 * c->variation_x4) / 4 + diff;
  c->smoothed_x8 = c->smoothed_x8 - c->srtt + sample;
  c->srtt = (c->smoothed_x8 + 4) / 8;
}
// RFC 9438 §§4.2-4.5. With time in ms and C = 0.4 segments/s^3,
// K^3 = (W_max - cwnd_epoch) * 2500000000 / MSS. Compute the ceiling
// once per epoch. MAX_WINDOW / BASE_UDP < 629, so K < 12 seconds.
enum { CUBIC_BITS = 24, CUBIC_END = 32768 };
static unsigned cubic_k(unsigned gap, unsigned mtu) {
  if (!gap)
    return 0;
  u64 cube = (u64)gap * 2500000000ULL;
  unsigned lo = 0, hi = 12000;
  while (lo < hi) {
    unsigned mid = (lo + hi) / 2;
    if ((u64)mid * mid * mid * mtu < cube)
      lo = mid + 1;
    else
      hi = mid;
  }
  return lo;
}
// At 32.768 s even the largest K and smallest MTU exceed 1.5 * MAX_WINDOW.
// Saturation keeps every signed cubic product in range on long connections.
static unsigned cubic_time(unsigned elapsed, u64 delta) {
  return delta < CUBIC_END - elapsed ? elapsed + (unsigned)delta : CUBIC_END;
}
static unsigned cubic_curve(const Cubic *s, unsigned ms) {
  int64_t d = (int64_t)ms - s->k_ms;
  return s->peak + d * d * d * s->mtu / 2500000000LL;
}
static void cubic_ack(Conn *c, const Packet *p, u64 now) {
  Cubic *s = &c->cubic;
  if (s->mtu != c->path.confirmed) {
    // First eligible ACK after loss, slow start or a change of segment size.
    s->mtu = c->path.confirmed;
    if (s->peak < c->window)
      s->peak = c->window;
    s->k_ms = cubic_k(s->peak - c->window, s->mtu);
    s->estimate = (u64)c->window << CUBIC_BITS;
    s->elapsed = s->fraction = 0;
  } else if (s->last_ack && now > s->last_ack) {
    // Exclude an idle gap even if the application drained a full window
    // and there was no intervening application-limited ACK.
    u64 start = p->at > s->last_ack ? p->at : s->last_ack;
    if (now > start)
      s->elapsed = cubic_time(s->elapsed, now - start);
  }
  s->last_ack = now;

  // Byte-weighted ACK clock. Keep fractional bytes for short packets
  // and large windows. alpha = 3*(1-beta)/(1+beta) = 9/17 until W_prior.
  u64 share = ((u64)p->wire << CUBIC_BITS) / c->window;
  u64 add = share * s->mtu;
  s->estimate += (s->estimate >> CUBIC_BITS) < s->prior ? add * 9 / 17 : add;
  if (((u64)cubic_curve(s, s->elapsed) << CUBIC_BITS) < s->estimate) {
    unsigned friendly = s->estimate >> CUBIC_BITS;
    if (friendly > c->window) {
      c->window = friendly;
      s->fraction = 0;
    }
    return;
  }
  unsigned target = cubic_curve(s, cubic_time(s->elapsed, c->srtt));
  if (target <= c->window)
    return;
  unsigned gap = target - c->window;
  if (gap > c->window / 2)
    gap = c->window / 2;
  u64 credit = s->fraction + share * gap;
  c->window += credit >> CUBIC_BITS;
  s->fraction = credit & ((1u << CUBIC_BITS) - 1);
}
static void increase(Conn *c, const Packet *p, int limited, u64 now) {
  if (limited) {
    c->cubic.last_ack = 0;
    return;
  }
  if ((c->recovery_start && p->at <= c->recovery_start) || c->window >= MAX_WINDOW)
    return;
  if (c->window < c->threshold)
    c->window += p->wire;
  else
    cubic_ack(c, p, now);
  if (c->window > MAX_WINDOW)
    c->window = MAX_WINDOW;
}
// At most one multiplicative decrease per recovery epoch. A run of
// consecutive lost packet numbers proves that no ACK intervened. A gap
// (including a packet without retained history) starts a new run.
typedef struct {
  u64 newest, pn;
  unsigned level;
} LossRun;
static void congestion_loss(Conn *c, const Packet *p, u64 now, LossRun *run) {
  unsigned minimum = 2 * c->path.confirmed;
  if (p->at > c->recovery_start) {
    c->recovery_start = now;
    // Fast convergence adjusts the remembered peak only. beta = 0.7
    // always applies to the pre-loss window, once per recovery epoch.
    unsigned prior = c->window;
    unsigned peak = prior < c->cubic.peak ? prior * 17 / 20 : prior;
    c->cubic = (Cubic){.peak = peak, .prior = prior};
    c->window = prior * 7 / 10;
    if (c->window < minimum)
      c->window = minimum;
    c->threshold = c->window;
  }
  if (!c->sample_start || p->at < c->sample_start)
    return;
  if (run->level != p->level || run->pn != p->pn + 1) {
    run->level = p->level;
    run->newest = p->at;
  }
  run->pn = p->pn;
  u64 period = c->srtt + (c->variation_x4 ? c->variation_x4 : 1) + c->peer_delay;
  if (run->newest - p->at > 3 * period) {
    c->window = minimum;
    c->cubic = (Cubic){0};
    c->min_rtt = c->sample_start = 0;
    c->pace_credit = minimum;
  }
}
// RFC 9002 §7.7. One bucket per path. Short flights can spend the initial
// window immediately. On a sub-tick path, ACK clocking and the worker's
// packet quota bound bursts without injecting a millisecond of latency.
static unsigned pace_rate(Conn *c, u64 now) {
  if (c->phase != 2 || c->srtt < 3) {
    c->pace_at = now;
    c->pace_credit = INITIAL_WINDOW;
    return 0;
  }
  unsigned rate = (c->window < c->threshold ? 2 * c->window : 5 * c->window / 4) / c->srtt;
  if (!rate)
    rate = 1;
  if (now > c->pace_at) {
    unsigned cap = rate + MAX_UDP;
    if (cap < INITIAL_WINDOW)
      cap = INITIAL_WINDOW;
    u64 elapsed = now - c->pace_at;
    c->pace_at = now;
    u64 available = c->pace_credit + elapsed * rate;
    c->pace_credit = available > cap ? cap : (unsigned)available;
  }
  return rate;
}
#endif
