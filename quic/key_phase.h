#ifndef ANYDB_QUIC_KEY_PHASE_H
#define ANYDB_QUIC_KEY_PHASE_H
#include "transport.h"
// RFC 9001 section 6. Packet numbers and the header-protection keys never
// reset on a key change. Only a verified packet may commit an RX phase.
static inline void phase_start(Conn *c) {
  hio_wipe(&c->hs, sizeof c->hs);
  hio_next_keys(&c->keys.next, &c->space[APPLICATION].rx, 1);
}
static inline void phase_write(Conn *c) {
  Space *s = &c->space[APPLICATION];
  hio_next_keys(&s->tx, &s->tx, 1);
  c->keys.tx_first = s->next;
  c->keys.tx_epoch++;
}
static inline int phase_request(Conn *c) {
  if (c->phase != 2 || c->keys.tx_epoch != c->keys.rx_epoch || c->keys.rx_wait_ack ||
      c->space[APPLICATION].acked_plus_one <= c->keys.tx_first)
    return 0;
  phase_write(c);
  return 1;
}
static inline void phase_expire(Conn *c, u64 now) {
  if (c->keys.expires && now >= c->keys.expires) {
    hio_wipe(&c->keys.previous, sizeof(Traffic));
    c->keys.expires = 0;
  }
}
static inline const Traffic *phase_read(Conn *c, unsigned phase, u64 pn, u64 now) {
  Space *s = &c->space[APPLICATION];
  if (phase == (c->keys.rx_epoch & 1))
    return &s->rx;
  if (pn < c->keys.rx_first)
    return now < c->keys.expires ? &c->keys.previous : NULL;
  if (s->history[0] && pn <= s->largest)
    return NULL;
  return &c->keys.next;
}
static inline int phase_received(Conn *c, const Traffic *key, u64 pn, u64 now) {
  Space *s = &c->space[APPLICATION];
  if (key == &c->keys.next) {
    if (c->keys.tx_epoch == c->keys.rx_epoch) {
      // A peer can update again after our ACK reaches it, even if its
      // acknowledgment of our packet is still in flight.
      if (c->keys.rx_wait_ack)
        return 0;
      phase_write(c);
    }
    c->keys.rx_epoch++;
    c->keys.rx_wait_ack = 1;
    s->ack = 1; // Confirm the transition even if the first packet only carries an ACK.
    c->keys.previous = s->rx;
    c->keys.expires = now + 3 * quic_pto(c);
    c->keys.rx_first = pn;
    s->rx = c->keys.next;
    hio_next_keys(&c->keys.next, &s->rx, 1);
  } else if (key == &s->rx && pn < c->keys.rx_first) {
    c->keys.rx_first = pn;
  }
  return 1;
}
#endif
