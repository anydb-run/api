#include "keccak.h"
// FIPS 203, ML-KEM-768 only. Coefficients are least nonnegative
// representatives. Division by the compile-time q uses a fixed reciprocal.
#define Q 3329u
typedef struct {
  uint16_t v[256];
} Poly;
static const uint16_t roots[128] = {
    1,    1729, 2580, 3289, 2642, 630,  1897, 848,  1062, 1919, 193,  797,  2786, 3260, 569,  1746,
    296,  2447, 1339, 1476, 3046, 56,   2240, 1333, 1426, 2094, 535,  2882, 2393, 2879, 1974, 821,
    289,  331,  3253, 1756, 1197, 2304, 2277, 2055, 650,  1977, 2513, 632,  2865, 33,   1320, 1915,
    2319, 1435, 807,  452,  1438, 2868, 1534, 2402, 2647, 2617, 1481, 648,  2474, 3110, 1227, 910,
    17,   2761, 583,  2649, 1637, 723,  2288, 1100, 1409, 2662, 3281, 233,  756,  2156, 3015, 3050,
    1703, 1651, 2789, 1789, 1847, 952,  1461, 2687, 939,  2308, 2437, 2388, 733,  2337, 268,  641,
    1584, 2298, 2037, 3220, 375,  2549, 2090, 1645, 1063, 319,  2773, 757,  2099, 561,  2466, 2594,
    2804, 1092, 403,  1026, 1143, 2150, 2775, 886,  1722, 1212, 1874, 1029, 2110, 2935, 885,  2154};
// zeta[i] = 17^BitRev7(i). InvNTT uses -zeta in reverse order.
static void ntt(Poly *p, int inverse) {
  int i = inverse ? 127 : 1;
  for (int step = 0; step < 7; step++) {
    int len = inverse ? 2 << step : 128 >> step;
    for (int start = 0; start < 256; start += 2 * len) {
      unsigned z = roots[i];
      i += inverse ? -1 : 1;
      for (int j = start; j < start + len; j++) {
        u32 a = p->v[j], b = p->v[j + len];
        if (!inverse)
          b = b * z % Q;
        p->v[j] = (a + b) % Q;
        p->v[j + len] = inverse ? z * (Q + b - a) % Q : (Q + a - b) % Q;
      }
    }
  }
  if (inverse)
    for (int j = 0; j < 256; j++)
      p->v[j] = p->v[j] * 3303u % Q;
}
static void accumulate(Poly *p, const Poly *a, const Poly *b) {
  for (int j = 0; j < 256; j += 2) {
    u32 z = roots[64 + j / 4];
    if (j & 2)
      z = Q - z;
    u32 x = a->v[j], y = a->v[j + 1], v = b->v[j], w = b->v[j + 1];
    p->v[j] = (p->v[j] + x * v + z * (y * w % Q)) % Q;
    p->v[j + 1] = (p->v[j + 1] + x * w + y * v) % Q;
  }
}
static void sample(Poly *p, const u8 *rho, u8 x, u8 y) {
  u8 in[34];
  memcpy(in, rho, 32);
  in[32] = x;
  in[33] = y;
  Sponge s;
  sponge_start(&s, in, 34, 168, 31);
  for (int i = 0; i < 256;) {
    u8 b[3];
    squeeze(&s, b, 3);
    u32 a = b[0] + 256u * (b[1] & 15), c = (b[1] >> 4) + 16u * b[2];
    if (a < Q)
      p->v[i++] = a;
    if (c < Q && i < 256)
      p->v[i++] = c;
  }
}
static void noise(Poly *p, const u8 *seed, u8 id) {
  u8 in[33], bytes[128];
  memcpy(in, seed, 32);
  in[32] = id;
  sponge(in, 33, 136, 31, bytes, 128);
  for (int i = 0; i < 256; i++) {
    unsigned t = bytes[i / 2] >> (4 * (i & 1));
    p->v[i] = (Q + (t & 1) + ((t >> 1) & 1) - ((t >> 2) & 1) - ((t >> 3) & 1)) % Q;
  }
  hio_wipe(in, sizeof in);
  hio_wipe(bytes, sizeof bytes);
}
static void encode_poly(u8 *p, const Poly *a, int d) {
  unsigned v = 0, bits = 0;
  for (int i = 0; i < 256; i++) {
    u32 x = a->v[i];
    if (d != 12)
      x = (((x << d) + Q / 2) / Q) & ((1u << d) - 1);
    v |= x << bits;
    bits += d;
    while (bits >= 8) {
      *p++ = v;
      v >>= 8;
      bits -= 8;
    }
  }
}
static int decode_poly(Poly *a, const u8 *p, int d) {
  unsigned v = 0, bits = 0;
  for (int i = 0; i < 256; i++) {
    while (bits < (unsigned)d) {
      v |= (unsigned)*p++ << bits;
      bits += 8;
    }
    u32 x = v & ((1u << d) - 1);
    bits -= d;
    v >>= d;
    if (d == 12 && x >= Q)
      return 0;
    a->v[i] = d == 12 ? x : ((x * Q + (1u << (d - 1))) >> d);
  }
  return 1;
}
static void poly_add(Poly *a, const Poly *b) {
  for (int j = 0; j < 256; j++)
    a->v[j] = (a->v[j] + b->v[j]) % Q;
}
static void matrix_row(Poly *out, const u8 *rho, int row, const Poly *vec, int transpose) {
  Poly a;
  for (int j = 0; j < 3; j++) {
    sample(&a, rho, transpose ? row : j, transpose ? j : row);
    accumulate(out, &a, vec + j);
  }
}
static void generate(u8 *ek, u8 *dk, const u8 *seed) {
  u8 in[33], g[64];
  memcpy(in, seed, 32);
  in[32] = 3;
  sponge(in, 33, 72, 6, g, 64);
  Poly s[3], t;
  for (int i = 0; i < 3; i++) {
    noise(&s[i], g + 32, i);
    ntt(&s[i], 0);
    encode_poly(dk + i * 384, &s[i], 12);
  }
  for (int i = 0; i < 3; i++) {
    noise(&t, g + 32, 3 + i);
    ntt(&t, 0);
    matrix_row(&t, g, i, s, 0);
    encode_poly(ek + i * 384, &t, 12);
  }
  memcpy(ek + 1152, g, 32);
  memcpy(dk + 1152, ek, 1184);
  sponge(ek, 1184, 136, 6, dk + 2336, 32);
  memcpy(dk + 2368, seed + 32, 32);
  hio_wipe(g, sizeof g);
  hio_wipe(in, sizeof in);
  hio_wipe(s, sizeof s);
  hio_wipe(&t, sizeof t);
}
static int encrypt_kem(u8 *ct, const u8 *ek, const u8 *m, const u8 *seed) {
  Poly r[3], a, e, v = {0}, t[3];
  for (int i = 0; i < 3; i++)
    if (!decode_poly(&t[i], ek + i * 384, 12))
      return 0;
  for (int i = 0; i < 3; i++) {
    noise(&r[i], seed, i);
    ntt(&r[i], 0);
  }
  for (int i = 0; i < 3; i++) {
    a = (Poly){0};
    matrix_row(&a, ek + 1152, i, r, 1);
    ntt(&a, 1);
    noise(&e, seed, 3 + i);
    poly_add(&a, &e);
    encode_poly(ct + 320 * i, &a, 10);
    accumulate(&v, &t[i], &r[i]);
  }
  ntt(&v, 1);
  noise(&e, seed, 6);
  poly_add(&v, &e);
  decode_poly(&a, m, 1);
  poly_add(&v, &a);
  encode_poly(ct + 960, &v, 4);
  hio_wipe(r, sizeof r);
  hio_wipe(&a, sizeof a);
  hio_wipe(&v, sizeof v);
  hio_wipe(&e, sizeof e);
  return 1;
}
int hio_kem_keygen(u8 *ek, u8 *dk) {
  u8 seed[64];
  int ok = hio_random(seed, 64);
  if (ok)
    generate(ek, dk, seed);
  hio_wipe(seed, 64);
  return ok;
}
int hio_kem_encap(const u8 *ek, u8 *ct, u8 *ss) {
  u8 in[64], g[64];
  if (!hio_random(in, 32))
    return 0;
  sponge(ek, 1184, 136, 6, in + 32, 32);
  sponge(in, 64, 72, 6, g, 64);
  int ok = encrypt_kem(ct, ek, in, g + 32);
  if (ok)
    memcpy(ss, g, 32);
  hio_wipe(in, 64);
  hio_wipe(g, 64);
  return ok;
}
// dk is internal, generated by hio_kem_keygen. Implicit rejection per
// FIPS 203, algorithm 18. Never expose the comparison result to the caller.
void hio_kem_decap(const u8 *dk, const u8 *ct, u8 *ss) {
  Poly s, u, v = {0};
  u8 in[64], g[64], check[1088], fallback[1120];
  for (int i = 0; i < 3; i++) {
    decode_poly(&s, dk + i * 384, 12);
    decode_poly(&u, ct + i * 320, 10);
    ntt(&u, 0);
    accumulate(&v, &s, &u);
  }
  ntt(&v, 1);
  decode_poly(&u, ct + 960, 4);
  for (int j = 0; j < 256; j++)
    u.v[j] = (Q + u.v[j] - v.v[j]) % Q;
  encode_poly(in, &u, 1);
  memcpy(in + 32, dk + 2336, 32);
  sponge(in, 64, 72, 6, g, 64);
  memcpy(fallback, dk + 2368, 32);
  memcpy(fallback + 32, ct, 1088);
  sponge(fallback, 1120, 136, 31, ss, 32);
  encrypt_kem(check, dk + 1152, in, g + 32);
  u8 mask = -(unsigned)hio_equal(ct, check, 1088);
  for (int i = 0; i < 32; i++)
    ss[i] ^= mask & (ss[i] ^ g[i]);
  hio_wipe(&s, sizeof s);
  hio_wipe(&u, sizeof u);
  hio_wipe(&v, sizeof v);
  hio_wipe(check, sizeof check);
  hio_wipe(in, 64);
  hio_wipe(g, 64);
  hio_wipe(fallback, sizeof fallback);
}
#undef Q
