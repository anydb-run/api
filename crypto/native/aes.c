#include "hio_crypto.h"
#if (defined(__x86_64__) || defined(_M_X64)) && !defined(__TINYC__)
#include <immintrin.h>
#define X86 1
#if defined(_MSC_VER)
#include <intrin.h>
#endif
#if defined(__clang__) || defined(__GNUC__)
#define HIO_AES_TARGET __attribute__((target("aes,pclmul,sse2")))
#else
#define HIO_AES_TARGET
#endif
#elif defined(__aarch64__) && defined(__ARM_FEATURE_CRYPTO)
#include <arm_neon.h>
#define ARM 1
#define HIO_AES_TARGET
#endif

int hio_accel(void) {
#if X86 && defined(_MSC_VER)
  int c[4];
  __cpuid(c, 1);
  return (c[2] & 0x2000002) == 0x2000002;
#elif X86
  return !!(__builtin_cpu_supports("aes") && __builtin_cpu_supports("pclmul"));
#elif ARM
  return 2;
#else
  return 0;
#endif
}
// A fixed sequence of field operations; no key-indexed lookup table.
static u8 xt(u8 x) { return (u8)((x << 1) ^ (0x1b & -(x >> 7))); }
static u8 gf(u8 a, u8 b) {
  u8 r = 0;
  for (int i = 0; i < 8; i++) {
    r ^= a & -(b & 1);
    b >>= 1;
    a = xt(a);
  }
  return r;
}
static u8 sb(u8 a) {
  u8 s = a;
  for (int i = 0; i < 6; i++)
    s = gf(gf(s, s), a);
  u8 x = gf(s, s);
  u32 r = x | (x << 8);
  return (u8)(x ^ (r >> 7) ^ (r >> 6) ^ (r >> 5) ^ (r >> 4) ^ 0x63);
}
#if X86 || ARM
static HIO_AES_TARGET void fast_block(const u8 *rk, const u8 *p, u8 *o) {
#if X86
  __m128i a =
      _mm_xor_si128(_mm_loadu_si128((const __m128i *)p), _mm_loadu_si128((const __m128i *)rk));
  for (int i = 1; i <= 9; i++)
    a = _mm_aesenc_si128(a, _mm_loadu_si128((const __m128i *)(rk + 16 * i)));
  _mm_storeu_si128((__m128i *)o,
                   _mm_aesenclast_si128(a, _mm_loadu_si128((const __m128i *)(rk + 160))));
#else
  uint8x16_t a = vld1q_u8(p);
  for (int i = 0; i < 9; i++)
    a = vaesmcq_u8(vaeseq_u8(a, vld1q_u8(rk + 16 * i)));
  vst1q_u8(o, veorq_u8(vaeseq_u8(a, vld1q_u8(rk + 144)), vld1q_u8(rk + 160)));
#endif
}
static HIO_AES_TARGET void clmul(u64 x, u64 y, u64 *out) {
#if X86
  __m128i p = _mm_clmulepi64_si128(_mm_cvtsi64_si128(x), _mm_cvtsi64_si128(y), 0);
  _mm_storeu_si128((__m128i *)out, p);
#else
  vst1q_u64(out, vreinterpretq_u64_p128(vmull_p64(x, y)));
#endif
}
static HIO_AES_TARGET void product(u64 *a, const u64 *b) {
  u64 p[2], q[2], r[2];
  clmul(a[0], b[0], p);
  clmul(a[1], b[1], q);
  clmul(a[0] ^ a[1], b[0] ^ b[1], r);
  r[0] ^= p[0] ^ q[0];
  r[1] ^= p[1] ^ q[1];
  // Fold the high half modulo x^128+x^7+x^2+x+1.
  u64 h = q[1], l = q[0] ^ r[1], carry = (h >> 63) ^ (h >> 62) ^ (h >> 57);
  l ^= carry;
  a[0] = p[0] ^ l ^ (l << 1) ^ (l << 2) ^ (l << 7);
  a[1] = p[1] ^ r[0] ^ h ^ (h << 1) ^ (h << 2) ^ (h << 7) ^ (l >> 63) ^ (l >> 62) ^ (l >> 57);
}
#endif
void hio_block(const HioAes *k, const u8 *p, u8 *out) {
#if X86 || ARM
  if (k->accel) {
    fast_block(k->rk, p, out);
    return;
  }
#endif
  u8 t[16], a[16];
  for (int i = 0; i < 16; i++)
    a[i] = p[i] ^ k->rk[i];
  for (int j = 1; j <= 10; j++) {
    for (int i = 0; i < 16; i++)
      t[i] = sb(a[(i + 4 * (i % 4)) % 16]);
    for (int i = 0; i < 16; i++) {
      int c = i & 12;
      u8 x = t[i];
      if (j != 10)
        x ^= t[c] ^ t[c + 1] ^ t[c + 2] ^ t[c + 3] ^ xt(t[i] ^ t[c + ((i + 1) & 3)]);
      a[i] = x ^ k->rk[16 * j + i];
    }
  }
  memcpy(out, a, 16);
}
static u64 reverse_bytes(u64 a) {
  a = ((a & 0x5555555555555555ULL) << 1) | ((a >> 1) & 0x5555555555555555ULL);
  a = ((a & 0x3333333333333333ULL) << 2) | ((a >> 2) & 0x3333333333333333ULL);
  return ((a & 0x0f0f0f0f0f0f0f0fULL) << 4) | ((a >> 4) & 0x0f0f0f0f0f0f0f0fULL);
}
void hio_aes_init(HioAes *k, const u8 *key) {
  k->accel = hio_accel();
  memcpy(k->rk, key, 16);
  u8 rc = 1;
  for (int i = 16; i < 176; i += 16) {
    for (int j = 0; j < 4; j++)
      k->rk[i + j] = k->rk[i + j - 16] ^ sb(k->rk[i - 4 + ((j + 1) & 3)]);
    k->rk[i] ^= rc;
    rc = xt(rc);
    for (int j = i + 4; j < i + 16; j++)
      k->rk[j] = k->rk[j - 4] ^ k->rk[j - 16];
  }
  u8 z[16] = {0};
  hio_block(k, z, (u8 *)k->h);
  for (int i = 0; i < 2; i++)
    k->h[i] = reverse_bytes(k->h[i]);
#if X86 || ARM
  if (k->accel)
    for (int i = 2; i < 8; i += 2) {
      memcpy(k->h + i, k->h + i - 2, 16);
      product(k->h + i, k->h);
    }
#endif
}
#if X86 || ARM
// Expand four GHASH steps using H^4, H^3, H^2 and H. Only the first
// product depends on the previous group.
static HIO_AES_TARGET void ghash4(const HioAes *k, u64 *s, const u8 *data, size_t groups) {
  for (; groups; groups--, data += 64) {
    u64 d[8];
#if ARM
    for (int j = 0; j < 4; j++)
      vst1q_u64(d + 2 * j, vreinterpretq_u64_u8(vrbitq_u8(vld1q_u8(data + 16 * j))));
#else
    memcpy(d, data, 64);
    for (int j = 0; j < 8; j++)
      d[j] = reverse_bytes(d[j]);
#endif
    d[0] ^= s[0];
    d[1] ^= s[1];
    product(d, k->h + 6);
    product(d + 2, k->h + 4);
    product(d + 4, k->h + 2);
    product(d + 6, k->h);
    s[0] = d[0] ^ d[2] ^ d[4] ^ d[6];
    s[1] = d[1] ^ d[3] ^ d[5] ^ d[7];
  }
}
#endif
static void ghash(const HioAes *k, u64 *s, const u8 *data, size_t n) {
#if X86 || ARM
  if (k->accel && n >= 64) {
    ghash4(k, s, data, n / 64);
    data += n & ~(size_t)63;
    n %= 64;
  }
#endif
  while (n) {
    size_t take = n < 16 ? n : 16;
    u64 d[2] = {0};
    memcpy(d, data, take);
    data += take;
    n -= take;
#if ARM
    uint8x16_t r = vrbitq_u8(vreinterpretq_u8_u64(vld1q_u64(d)));
    vst1q_u64(s, veorq_u64(vld1q_u64(s), vreinterpretq_u64_u8(r)));
#else
    s[0] ^= reverse_bytes(d[0]);
    s[1] ^= reverse_bytes(d[1]);
#endif
#if X86 || ARM
    if (k->accel) {
      product(s, k->h);
      continue;
    }
#endif
    u64 v = k->h[0], w = k->h[1], x = 0, y = 0;
    for (int i = 0; i < 128; i++) {
      u64 mask = 0 - ((s[i / 64] >> (i % 64)) & 1);
      x ^= v & mask;
      y ^= w & mask;
      u64 m = 0 - (w >> 63);
      w = (w << 1) | (v >> 63);
      v = (v << 1) ^ (135 & m);
    }
    s[0] = x;
    s[1] = y;
  }
}
static void aes_tag(const HioAes *k, const u8 *iv, const u8 *aad, size_t an, const u8 *buf,
                    size_t n, u8 *tag) {
  u64 s[2] = {0};
  u8 t[16];
  ghash(k, s, aad, an);
  ghash(k, s, buf, n);
  hio_put64(t, an * 8);
  hio_put64(t + 8, n * 8);
  ghash(k, s, t, 16);
  s[0] = reverse_bytes(s[0]);
  s[1] = reverse_bytes(s[1]);
  memcpy(t, iv, 12);
  hio_put32(t + 12, 1);
  hio_block(k, t, tag);
  for (int i = 0; i < 16; i++)
    tag[i] ^= ((u8 *)s)[i];
}
#if X86 || ARM
// Four independent counters hide the round latency. Share each round-key
// load across all four lanes and XOR directly into the record buffer.
static HIO_AES_TARGET void ctr4(const u8 *rk, const u8 iv[12], u8 *buf, size_t blocks) {
  u8 counter[16];
  memcpy(counter, iv, 12);
  for (u32 c = 2; blocks; blocks--, c += 4, buf += 64) {
#if X86
    __m128i a[4], key = _mm_loadu_si128((const __m128i *)rk);
    for (int i = 0; i < 4; i++) {
      hio_put32(counter + 12, c + i);
      a[i] = _mm_xor_si128(key, _mm_loadu_si128((const __m128i *)counter));
    }
    for (int j = 1; j <= 9; j++) {
      key = _mm_loadu_si128((const __m128i *)(rk + 16 * j));
      for (int i = 0; i < 4; i++)
        a[i] = _mm_aesenc_si128(a[i], key);
    }
    key = _mm_loadu_si128((const __m128i *)(rk + 160));
    for (int i = 0; i < 4; i++) {
      __m128i *dst = (__m128i *)(buf + 16 * i);
      _mm_storeu_si128(dst, _mm_xor_si128(_mm_loadu_si128(dst), _mm_aesenclast_si128(a[i], key)));
    }
#else
    uint8x16_t a[4];
    for (int i = 0; i < 4; i++) {
      hio_put32(counter + 12, c + i);
      a[i] = vld1q_u8(counter);
    }
    for (int j = 0; j < 9; j++) {
      uint8x16_t key = vld1q_u8(rk + 16 * j);
      for (int i = 0; i < 4; i++)
        a[i] = vaesmcq_u8(vaeseq_u8(a[i], key));
    }
    uint8x16_t last = vld1q_u8(rk + 144), mask = vld1q_u8(rk + 160);
    for (int i = 0; i < 4; i++) {
      u8 *dst = buf + 16 * i;
      vst1q_u8(dst, veorq_u8(veorq_u8(vld1q_u8(dst), mask), vaeseq_u8(a[i], last)));
    }
#endif
  }
}
#endif
static void ctr(const HioAes *k, const u8 *iv, u8 *buf, size_t n) {
  u8 t[16], b[16];
  memcpy(t, iv, 12);
  u32 c = 2;
#if X86 || ARM
  if (k->accel && n >= 64) {
    size_t blocks = n / 64;
    ctr4(k->rk, iv, buf, blocks);
    buf += blocks * 64;
    c += blocks * 4;
    n %= 64;
  }
#endif
  for (; n; c++) {
    hio_put32(t + 12, c);
    hio_block(k, t, b);
    size_t m = n < 16 ? n : 16;
    for (size_t i = 0; i < m; i++)
      buf[i] ^= b[i];
    n -= m;
    buf += m;
  }
  hio_wipe(b, 16);
}
void hio_seal(const HioAes *k, const u8 *iv, const u8 *aad, size_t an, u8 *buf, size_t n) {
  ctr(k, iv, buf, n);
  aes_tag(k, iv, aad, an, buf, n, buf + n);
}
int hio_open(const HioAes *k, const u8 *iv, const u8 *aad, size_t an, u8 *buf, size_t n) {
  u8 tag[16];
  aes_tag(k, iv, aad, an, buf, n, tag);
  if (!hio_equal(tag, buf + n, 16))
    return 0;
  ctr(k, iv, buf, n);
  return 1;
}
int hio_aead(const u8 *key, const u8 *iv, const u8 *aad, int an, u8 *data, int n, int open,
             int scalar) {
  HioAes k;
  hio_aes_init(&k, key);
  if (scalar)
    k.accel = 0;
  int ok = 1;
  if (open)
    ok = hio_open(&k, iv, aad, an, data, n);
  else
    hio_seal(&k, iv, aad, an, data, n);
  hio_wipe(&k, sizeof k);
  return ok;
}
