#define WIDTH 32
#define EC_VERIFY hio_p256_verify
#include "ec.h"
static const Mod P = {
    {{0xffffffffu, 0xffffffffu, 0xffffffffu, 0x0u, 0x0u, 0x0u, 0x1u, 0xffffffffu}},
    {{0x3u, 0x0u, 0xffffffffu, 0xfffffffbu, 0xfffffffeu, 0xffffffffu, 0xfffffffdu, 0x4u}},
    {{0x1u, 0x0u, 0x0u, 0xffffffffu, 0xffffffffu, 0xffffffffu, 0xfffffffeu, 0x0u}},
    0x1u};
static const Mod N = {
    {{0xfc632551u, 0xf3b9cac2u, 0xa7179e84u, 0xbce6faadu, 0xffffffffu, 0xffffffffu, 0x0u,
      0xffffffffu}},
    {{0xbe79eea2u, 0x83244c95u, 0x49bd6fa6u, 0x4699799cu, 0x2b6bec59u, 0x2845b239u, 0xf3d95620u,
      0x66e12d94u}},
    {{0x39cdaafu, 0xc46353du, 0x58e8617bu, 0x43190552u, 0x0u, 0x0u, 0xffffffffu, 0x0u}},
    0xee00bc4fu};
static const Mod X = {{{0xffffffedu, 0xffffffffu, 0xffffffffu, 0xffffffffu, 0xffffffffu,
                        0xffffffffu, 0xffffffffu, 0x7fffffffu}},
                      {{0x5a4u, 0x0u, 0x0u, 0x0u, 0x0u, 0x0u, 0x0u, 0x0u}},
                      {{0x26u, 0x0u, 0x0u, 0x0u, 0x0u, 0x0u, 0x0u, 0x0u}},
                      0x286bca1bu};

static const Num gx = {{0xd898c296u, 0xf4a13945u, 0x2deb33a0u, 0x77037d81u, 0x63a440f2u,
                        0xf8bce6e5u, 0xe12c4247u, 0x6b17d1f2u}},
                 gy = {{0x37bf51f5u, 0xcbb64068u, 0x6b315eceu, 0x2bce3357u, 0x7c0f9e16u,
                        0x8ee7eb4au, 0xfe1a7f9bu, 0x4fe342e2u}},
                 curve_b = {{0x27d2604bu, 0x3bce3c3eu, 0xcc53b0f6u, 0x651d06b0u, 0x769886bcu,
                             0xb3ebbd55u, 0xaa3a93e7u, 0x5ac635d8u}};
static void storebig(u8 *p, Num a) {
  for (int i = 0; i < 8; i++)
    hio_put32(p + 4 * i, a.l[7 - i]);
}
static void swap(Num *a, Num *b, u32 yes) {
  Num t = *a;
  *a = pick(yes, *b, *a);
  *b = pick(yes, t, *b);
}
int hio_x25519(u8 *out, const u8 *sk, const u8 *pk) {
  u8 s[32];
  memcpy(s, sk, 32);
  s[0] &= 248;
  s[31] = (s[31] & 127) | 64;
  Num x;
  memcpy(x.l, pk, 32);
  x.l[7] &= 0x7fffffff;
  x = enc(&X, reduce(&X, x, 0));
  Num x2 = X.one, z2 = ec_small(0), x3 = x, z3 = X.one, a24 = enc(&X, ec_small(121665));
  u32 prev = 0;
  for (int j = 254; j >= 0; j--) {
    u32 b = (s[j / 8] >> (j % 8)) & 1;
    swap(&x2, &x3, b ^ prev);
    swap(&z2, &z3, b ^ prev);
    prev = b;
    Num A = add(&X, x2, z2), B = sub(&X, x2, z2), AA = mul(&X, A, A), BB = mul(&X, B, B),
        E = sub(&X, AA, BB);
    Num D = mul(&X, A, sub(&X, x3, z3)), C = mul(&X, B, add(&X, x3, z3));
    Num t = add(&X, D, C), r = sub(&X, D, C);
    x3 = mul(&X, t, t);
    z3 = mul(&X, x, mul(&X, r, r));
    x2 = mul(&X, AA, BB);
    z2 = mul(&X, E, add(&X, AA, mul(&X, a24, E)));
  }
  x = dec(&X, mul(&X, x2, inv(&X, z2)));
  memcpy(out, x.l, 32);
  hio_wipe(s, 32);
  return !zero(x);
}

int hio_p256_pub(u8 *out, const u8 *sk) {
  Num d = loadbig(sk);
  if (!scalar(d))
    return 0;
  Point p = affine(scale(base(), d));
  out[0] = 4;
  storebig(out + 1, dec(&P, p.x));
  storebig(out + 33, dec(&P, p.y));
  hio_wipe(&d, sizeof d);
  return 1;
}
int hio_p256_sign(u8 *sig, const u8 *sk, const u8 *hash) {
  Num d = loadbig(sk);
  if (!scalar(d))
    return 0;
  Num k;
  do {
    if (!hio_random((u8 *)&k, 32))
      return 0;
  } while (!scalar(k));
  Num r = reduce(&N, dec(&P, affine(scale(base(), k)).x), 0);
  Num z = enc(&N, reduce(&N, loadbig(hash), 0));
  Num t = add(&N, z, mul(&N, enc(&N, d), enc(&N, r)));
  Num s = dec(&N, mul(&N, inv(&N, enc(&N, k)), t));
  hio_wipe(&k, sizeof k);
  hio_wipe(&d, sizeof d);
  if (zero(s) | zero(r))
    return 0;
  storebig(sig, r);
  storebig(sig + 32, s);
  return 1;
}
