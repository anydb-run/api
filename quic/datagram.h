#ifndef ANYDB_QUIC_DATAGRAM_H
#define ANYDB_QUIC_DATAGRAM_H
#include "transport.h"

typedef struct {
  View local, peer, token;
  unsigned level;
  size_t offset, size;
} Envelope;

// v1 long-header types are visible before decryption. No 0-RTT packet
// ever reaches CID lookup, ACK generation, the packet history or streams.
// Skip exactly its Length so later coalesced packets are still processed.
static inline int quic_next_packet(View *v, size_t datagram_size, unsigned cid_size,
                                   Envelope *out) {
  while (v->n && !v->bad) {
    size_t before = v->n;
    unsigned flags = num(v, 1);
    if (!(flags & 0x40))
      return 0;
    Envelope p = {.level = APPLICATION};
    if (flags & 0x80) {
      if (num(v, 4) != 1)
        return 0;
      p.local = vec(v, 1);
      p.peer = vec(v, 1);
      if (v->bad || p.local.n > 20 || p.peer.n > 20)
        return 0;
      unsigned type = flags & 0x30;
      if (type == 0x30)
        return 0; // Retry has no Length.
      if (!type) {
        p.level = INITIAL;
        p.token = blob(v);
        if (datagram_size < BASE_UDP || p.local.n < 8)
          return 0;
      } else if (type == 0x20)
        p.level = HANDSHAKE;
      u64 n = integer(v);
      if (v->bad || n > v->n)
        return 0;
      p.offset = before - v->n;
      take(v, (size_t)n);
      if (type == 0x10)
        continue;
    } else {
      p.local = take(v, cid_size);
      if (v->bad)
        return 0;
      p.offset = before - v->n;
      take(v, v->n);
    }
    p.size = before - v->n;
    if (p.size - p.offset < 20)
      continue;
    *out = p;
    return 1;
  }
  return 0;
}
#endif
