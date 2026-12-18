#ifndef ANYDB_QUIC_ACK_H
#define ANYDB_QUIC_ACK_H
#include "transport.h"

// Bit zero represents the newest authenticated packet. Keep a full send
// window of reordering history, independent of the number of missing runs.
static inline int quic_seen(const Space *s, u64 pn) {
  if (!s->history[0] || pn > s->largest)
    return 0;
  u64 gap = s->largest - pn;
  return gap >= ACK_BITS || (s->history[gap / 64] & (1ULL << (gap % 64)));
}
static inline void quic_remember(Space *s, u64 pn) {
  if (pn > s->largest) {
    u64 gap = pn - s->largest;
    if (gap >= ACK_BITS) {
      memset(s->history, 0, sizeof s->history);
    } else {
      unsigned words = gap / 64, shift = gap % 64;
      for (unsigned i = ACK_BITS / 64; i-- > words;) {
        u64 x = s->history[i - words] << shift;
        if (shift && i > words)
          x |= s->history[i - words - 1] >> (64 - shift);
        s->history[i] = x;
      }
      if (words)
        memset(s->history, 0, words * sizeof(u64));
    }
    s->largest = pn;
  }
  unsigned gap = (unsigned)(s->largest - pn);
  s->history[gap / 64] |= 1ULL << (gap % 64);
}
// Find the next bit of a given value, skipping entire runs at word speed.
static inline unsigned ack_find(const Space *s, unsigned pos, int one) {
  while (pos < ACK_BITS) {
    u64 bits = s->history[pos / 64];
    bits = (one ? bits : ~bits) >> (pos % 64);
    if (bits) {
#if defined(__GNUC__) || defined(__clang__)
      return pos + (unsigned)__builtin_ctzll(bits);
#else
      while (!(bits & 1)) {
        bits >>= 1;
        pos++;
      }
      return pos;
#endif
    }
    pos = (pos / 64 + 1) * 64;
  }
  return ACK_BITS;
}
// Largest ACK takes at most 8 bytes. Each gap or run fits in two bytes.
// Keep the newest ranges when the fixed piggyback allowance is exhausted.
enum { ACK_RESERVE = 80, ACK_RANGES = (ACK_RESERVE - 10) / 4 };
static inline void ack_frame(const Space *s, Buf *b) {
  var(b, 2);
  var(b, s->largest);
  var(b, 0);
  size_t count = b->n;
  var(b, 0);
  unsigned end = ack_find(s, 0, 0);
  var(b, end - 1);
  for (unsigned i = 1; i < ACK_RANGES; i++) {
    unsigned start = ack_find(s, end, 1);
    if (start == ACK_BITS)
      break;
    var(b, start - end - 1);
    end = ack_find(s, start, 0);
    var(b, end - start - 1);
    b->p[count]++;
  }
}
#endif
