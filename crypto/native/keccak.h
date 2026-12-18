#ifndef ANYDB_KECCAK_H
#define ANYDB_KECCAK_H
#include "hio_crypto.h"
// FIPS 202. Lane indexing is x + 5*y. Explicit byte shifts keep the
// absorption and squeezing order independent of host byte order.
typedef struct {
  u64 a[25];
  unsigned pos, rate;
} Sponge;
static inline u64 rol64(u64 x, unsigned n) { return (x << n) | (x >> (64 - n)); }
static void permute(u64 a[25]) {
  static const u64 rc[24] = {0x1,
                             0x8082,
                             0x800000000000808aULL,
                             0x8000000080008000ULL,
                             0x808b,
                             0x80000001,
                             0x8000000080008081ULL,
                             0x8000000000008009ULL,
                             0x8a,
                             0x88,
                             0x80008009,
                             0x8000000a,
                             0x8000808b,
                             0x800000000000008bULL,
                             0x8000000000008089ULL,
                             0x8000000000008003ULL,
                             0x8000000000008002ULL,
                             0x8000000000000080ULL,
                             0x800a,
                             0x800000008000000aULL,
                             0x8000000080008081ULL,
                             0x8000000000008080ULL,
                             0x80000001,
                             0x8000000080008008ULL};
  static const u8 r[] = {0,  1,  62, 28, 27, 36, 44, 6,  55, 20, 3,  10, 43,
                         25, 39, 41, 45, 15, 21, 8,  18, 2,  61, 56, 14};
  for (int i = 0; i < 24; i++) {
    u64 c[5], b[25];
    for (int x = 0; x < 5; x++)
      c[x] = a[x] ^ a[x + 5] ^ a[x + 10] ^ a[x + 15] ^ a[x + 20];
    for (int x = 0; x < 5; x++) {
      u64 d = c[(x + 4) % 5] ^ rol64(c[(x + 1) % 5], 1);
      for (int y = 0; y < 5; y++) {
        int j = x + 5 * y;
        u64 v = a[j] ^ d;
        b[y + 5 * ((2 * x + 3 * y) % 5)] = j ? rol64(v, r[j]) : v;
      }
    }
    for (int y = 0; y < 25; y += 5)
      for (int x = 0; x < 5; x++)
        a[x + y] = b[x + y] ^ ((~b[y + (x + 1) % 5]) & b[y + (x + 2) % 5]);
    a[0] ^= rc[i];
  }
}
static void sponge_start(Sponge *s, const u8 *in, size_t n, unsigned rate, unsigned suffix) {
  *s = (Sponge){.rate = rate};
  for (size_t i = 0; i < n; i++) {
    unsigned j = s->pos++;
    s->a[j / 8] ^= (u64)in[i] << (8 * (j % 8));
    if (s->pos == rate) {
      permute(s->a);
      s->pos = 0;
    }
  }
  s->a[s->pos / 8] ^= (u64)suffix << (8 * (s->pos % 8));
  s->a[rate / 8 - 1] ^= 1ULL << 63;
  s->pos = rate;
}
static void squeeze(Sponge *s, u8 *out, size_t n) {
  for (size_t i = 0; i < n; i++) {
    if (s->pos == s->rate) {
      permute(s->a);
      s->pos = 0;
    }
    unsigned j = s->pos++;
    out[i] = s->a[j / 8] >> (8 * (j % 8));
  }
}
static void sponge(const u8 *in, size_t n, unsigned rate, unsigned suffix, u8 *out, size_t size) {
  Sponge s;
  sponge_start(&s, in, n, rate, suffix);
  squeeze(&s, out, size);
  hio_wipe(&s, sizeof s);
}
#endif
