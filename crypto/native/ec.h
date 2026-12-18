// Compile the same ladder and field operations at a fixed size for each
// NIST curve. WIDTH is the encoded width, WORDS includes any limb padding.
#include "hio_crypto.h"
#define WORDS ((WIDTH + 3) / 4)
typedef struct {
  u32 l[WORDS];
} Num;
typedef struct {
  Num p, rr, one;
  u32 inv;
} Mod;
static const Mod P, N;
static const Num gx, gy, curve_b;
static Num ec_small(u32 a) {
  Num x = {{a}};
  return x;
}
static u32 zero(Num x) {
  u32 a = 0;
  for (int i = 0; i < WORDS; i++)
    a |= x.l[i];
  return 1 ^ ((a | (0u - a)) >> 31);
}
static Num pick(u32 yes, Num a, Num b) {
  volatile u32 m = 0u - yes;
  Num r;
  for (int i = 0; i < WORDS; i++)
    r.l[i] = (a.l[i] & m) | (b.l[i] & ~m);
  return r;
}
static u32 minus(Num a, Num b, Num *r) {
  u64 d = 0;
  for (int i = 0; i < WORDS; i++) {
    d = (u64)a.l[i] - b.l[i] - (d >> 63);
    r->l[i] = d;
  }
  return d >> 63;
}
static Num reduce(const Mod *m, Num x, u32 high) {
  Num y;
  u32 borrow = minus(x, m->p, &y);
  return pick(borrow & (high ^ 1), x, y);
}
static Num add(const Mod *m, Num a, Num b) {
  u64 t = 0;
  Num r;
  for (int i = 0; i < WORDS; i++) {
    t = (u64)a.l[i] + b.l[i] + (t >> 32);
    r.l[i] = t;
  }
  return reduce(m, r, t >> 32);
}
static Num sub(const Mod *m, Num a, Num b) {
  Num x;
  u32 mask = 0u - minus(a, b, &x);
  u64 t = 0;
  for (int i = 0; i < WORDS; i++) {
    t = (u64)x.l[i] + (m->p.l[i] & mask) + (t >> 32);
    x.l[i] = t;
  }
  return x;
}
static Num mul(const Mod *m, Num a, Num b) {
  u32 w[2 * WORDS + 1] = {0};
  for (int i = 0; i < WORDS; i++) {
    u64 t = 0;
    for (int j = 0; j < WORDS; j++) {
      t = (u64)a.l[i] * b.l[j] + w[i + j] + (t >> 32);
      w[i + j] = t;
    }
    w[i + WORDS] = t >> 32;
  }
  for (int i = 0; i < WORDS; i++) {
    u32 q = w[i] * m->inv;
    u64 t = 0;
    for (int j = 0; j < WORDS; j++) {
      t = (u64)q * m->p.l[j] + w[i + j] + (t >> 32);
      w[i + j] = t;
    }
    for (int j = i + WORDS; j < 2 * WORDS + 1; j++) {
      t = (u64)w[j] + (t >> 32);
      w[j] = t;
    }
  }
  Num x;
  memcpy(x.l, w + WORDS, sizeof x);
  return reduce(m, x, w[2 * WORDS]);
}
static Num enc(const Mod *m, Num a) { return mul(m, a, m->rr); }
static Num dec(const Mod *m, Num a) { return mul(m, a, ec_small(1)); }
static u32 bit(Num a, int i) { return (a.l[i / 32] >> (i % 32)) & 1; }
static Num inv(const Mod *m, Num a) {
  Num x = m->one, e;
  minus(m->p, ec_small(2), &e);
  for (int i = 32 * WORDS - 1; i >= 0; i--) {
    x = mul(m, x, x);
    if (bit(e, i))
      x = mul(m, x, a);
  }
  return x;
}
static Num loadbig(const u8 *p) {
  Num a = {0};
  for (int i = 0; i < WIDTH; i++)
    a.l[i / 4] |= (u32)p[WIDTH - i - 1] << (8 * (i % 4));
  return a;
}
typedef struct {
  Num x, y, z;
} Point;
static Num sum(Num a, Num b) { return add(&P, a, b); }
static Num diff(Num a, Num b) { return sub(&P, a, b); }
static Num times(Num a, Num b) { return mul(&P, a, b); }
static Num sq(Num a) { return times(a, a); }
static Num twice(Num a) { return sum(a, a); }
static Point select_pt(u32 c, Point a, Point b) {
  return (Point){pick(c, a.x, b.x), pick(c, a.y, b.y), pick(c, a.z, b.z)};
}
static Point base(void) { return (Point){enc(&P, gx), enc(&P, gy), P.one}; }
static Point dbl(Point p) {
  Num delta = sq(p.z), gamma = sq(p.y), beta = times(p.x, gamma);
  Num t = times(diff(p.x, delta), sum(p.x, delta)), alpha = sum(t, twice(t));
  Num four = twice(twice(beta));
  Num x = diff(sq(alpha), twice(four)), z = twice(times(p.y, p.z));
  Num y = diff(times(alpha, diff(four, x)), twice(twice(twice(sq(gamma)))));
  return (Point){x, y, z};
}
// Mixed addition, q is affine. Handle infinity and coincident points by selection.
static Point plus(Point p, Point q) {
  Num zz = sq(p.z), h = diff(times(q.x, zz), p.x), r = diff(times(q.y, times(p.z, zz)), p.y);
  Num hh = sq(h), hhh = times(h, hh), v = times(p.x, hh);
  Num x = diff(diff(sq(r), hhh), twice(v));
  Point s = {x, diff(times(r, diff(v, x)), times(p.y, hhh)), times(p.z, h)};
  s = select_pt(zero(h) & zero(r), dbl(p), s);
  return select_pt(zero(p.z), q, s);
}
static Point scale(Point q, Num n) {
  Point p = {0};
  for (int i = 32 * WORDS - 1; i >= 0; i--) {
    p = dbl(p);
    p = select_pt(bit(n, i), plus(p, q), p);
  }
  return p;
}
static Point affine(Point p) {
  Num t = inv(&P, p.z), u = sq(t);
  return (Point){times(p.x, u), times(p.y, times(u, t)), P.one};
}
static int scalar(Num x) {
  Num t;
  return minus(x, N.p, &t) & (1 ^ zero(x));
}
int EC_VERIFY(const u8 *sig, const u8 *pk, const u8 *hash) {
  Num x = loadbig(pk + 1), y = loadbig(pk + 1 + WIDTH), t, r = loadbig(sig),
      s = loadbig(sig + WIDTH);
  if (pk[0] != 4 || !minus(x, P.p, &t) || !minus(y, P.p, &t) || !scalar(r) || !scalar(s))
    return 0;
  Point q = {enc(&P, x), enc(&P, y), P.one};
  if (!zero(diff(sq(q.y), sum(times(q.x, diff(sq(q.x), enc(&P, ec_small(3)))), enc(&P, curve_b)))))
    return 0;
  Num w = inv(&N, enc(&N, s)), u = mul(&N, w, reduce(&N, loadbig(hash), 0)), v = mul(&N, w, r);
  Point p = plus(scale(base(), u), affine(scale(q, v)));
  if (zero(p.z))
    return 0;
  Num a = reduce(&N, dec(&P, affine(p).x), 0);
  return hio_equal((u8 *)&a, (u8 *)&r, sizeof r);
}
