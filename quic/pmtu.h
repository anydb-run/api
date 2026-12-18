#ifndef ANYDB_QUIC_PMTU_H
#define ANYDB_QUIC_PMTU_H
#include <stdint.h>
// Datagram PLPMTUD. Sizes count the UDP payload, including the protected
// QUIC header and tag. A probe is never bundled with reliable data.
enum { BASE_UDP = 1200, MAX_UDP = 1472, PROBE_ATTEMPTS = 3 };
typedef struct {
  unsigned confirmed, ceiling, upper, candidate, attempts;
  uint64_t pn, deadline, resume;
  uint64_t large_ack, last_burst;
  unsigned bursts;
  int pending;
} PathMtu;
static inline void path_init(PathMtu *m, unsigned limit) {
  *m = (PathMtu){0};
  m->confirmed = BASE_UDP;
  m->ceiling = m->upper = limit < BASE_UDP ? BASE_UDP : limit > MAX_UDP ? MAX_UDP : limit;
}
static inline void path_fallback(PathMtu *m, uint64_t now) {
  path_init(m, m->ceiling);
  // Avoid oscillation when a tunnel or radio bearer has just changed.
  m->resume = now + 30000;
}
// Consecutive drops are a single loss event. A newer successful large
// delivery contradicts a size black hole, even when ACKs arrive out of order.
static inline void path_large_ack(PathMtu *m, uint64_t pn) {
  if (pn + 1 > m->large_ack)
    m->large_ack = pn + 1;
  if (pn >= m->last_burst)
    m->bursts = 0;
}
static inline void path_loss_burst(PathMtu *m, uint64_t first, uint64_t last, unsigned smallest,
                                   uint64_t now) {
  if (m->confirmed <= BASE_UDP || smallest <= BASE_UDP || first < m->large_ack)
    return;
  if (!m->bursts || first > m->last_burst + 1)
    m->bursts++;
  if (last > m->last_burst)
    m->last_burst = last;
  if (m->bursts >= 3)
    path_fallback(m, now);
}
static inline void path_ack(PathMtu *m, uint64_t first, uint64_t last) {
  if (!m->pending || m->pn < first || m->pn > last)
    return;
  path_large_ack(m, m->pn);
  m->confirmed = m->candidate;
  m->pending = 0;
  m->candidate = m->attempts = 0;
}
static inline void path_reject(PathMtu *m) {
  m->upper = m->candidate - 1;
  m->pending = 0;
  m->candidate = m->attempts = 0;
}
static inline unsigned path_next(PathMtu *m, uint64_t now) {
  if (m->pending) {
    if (now < m->deadline)
      return 0;
    m->pending = 0;
    if (m->attempts >= PROBE_ATTEMPTS)
      path_reject(m);
  }
  if (now < m->resume || m->confirmed >= m->ceiling)
    return 0;
  if (m->resume) {
    m->upper = m->ceiling;
    m->resume = 0;
  }
  if (m->candidate)
    return m->candidate;
  // Common mobile, IPv6 and IPv4 payload sizes first. Refine to within
  // 16 bytes when an intermediate size works but a larger one does not.
  if (m->upper == m->ceiling) {
    unsigned target = m->confirmed < 1350 ? 1350 : m->confirmed < 1452 ? 1452 : MAX_UDP;
    m->candidate = target < m->upper ? target : m->upper;
  } else if (m->upper - m->confirmed >= 16) {
    m->candidate = (m->upper + m->confirmed + 1) / 2;
  } else {
    m->resume = now + 600000;
  }
  return m->candidate;
}
static inline void path_sent(PathMtu *m, uint64_t pn, uint64_t now, uint64_t pto) {
  m->pending = 1;
  m->pn = pn;
  m->attempts++;
  m->deadline = now + (pto < 1000 ? 1000 : pto);
}
#endif
