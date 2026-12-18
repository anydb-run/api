#include <stdint.h>
#include <string.h>
#include <moonbit.h>

#if defined(__aarch64__)
#include <arm_neon.h>
#elif defined(__x86_64__)
#include <immintrin.h>
#endif

static inline uint32_t rd_u32_le(const uint8_t *p) {
  uint32_t v;
  memcpy(&v, p, 4);
  return v;
}

static inline uint32_t rd_u32_be(const uint8_t *p) {
  uint32_t v;
  memcpy(&v, p, 4);
#if defined(__BYTE_ORDER__) && __BYTE_ORDER__ == __ORDER_BIG_ENDIAN__
  return v;
#else
  return __builtin_bswap32(v);
#endif
}

static inline uint8_t clamp_u8_i(int32_t v) {
  return (uint8_t)(v <= 0 ? 0 : (v >= 255 ? 255 : v));
}

static inline int32_t clamp_i8_i(int32_t v) {
  return v < -128 ? -128 : (v > 127 ? 127 : v);
}

static inline uint8_t lf_s2u_c(int32_t v) {
  return (uint8_t)(clamp_i8_i(v) + 128);
}

static inline int32_t iabs32(int32_t v) {
  int32_t m = v >> 31;
  return (v ^ m) - m;
}

#if defined(__x86_64__)
static int g_x86_caps = -1;
static inline int webp_x86_caps(void) {
  int c = g_x86_caps;
  if (c < 0) {
    c = 0;
    if (__builtin_cpu_supports("sse4.1")) c |= 1;
    if (__builtin_cpu_supports("avx2")) c |= 2;
    g_x86_caps = c;
  }
  return c;
}
#endif

/* =========================== VP8 SSE & Intra Pred =========================== */

#if defined(__aarch64__)
static inline int32_t sse16x16_neon(
    const uint8_t *a, int32_t as, const uint8_t *b, int32_t bs) {
  uint32x4_t acc = vdupq_n_u32(0);
  for (int r = 0; r < 16; r++) {
    uint8x16_t va = vld1q_u8(a);
    uint8x16_t vb = vld1q_u8(b);
    uint16x8_t d0 = vabdl_u8(vget_low_u8(va), vget_low_u8(vb));
    uint16x8_t d1 = vabdl_high_u8(va, vb);
    acc = vmlal_u16(acc, vget_low_u16(d0), vget_low_u16(d0));
    acc = vmlal_high_u16(acc, d0, d0);
    acc = vmlal_u16(acc, vget_low_u16(d1), vget_low_u16(d1));
    acc = vmlal_high_u16(acc, d1, d1);
    a += as;
    b += bs;
  }
  return (int32_t)vaddvq_u32(acc);
}

static inline int32_t sse8x8_neon(
    const uint8_t *a, int32_t as, const uint8_t *b, int32_t bs) {
  uint32x4_t acc = vdupq_n_u32(0);
  for (int r = 0; r < 8; r++) {
    uint16x8_t d = vabdl_u8(vld1_u8(a), vld1_u8(b));
    acc = vmlal_u16(acc, vget_low_u16(d), vget_low_u16(d));
    acc = vmlal_high_u16(acc, d, d);
    a += as;
    b += bs;
  }
  return (int32_t)vaddvq_u32(acc);
}
#elif defined(__x86_64__)
static __attribute__((noinline, target("avx2"))) int32_t sse16x16_avx2(
    const uint8_t *a, int32_t as, const uint8_t *b, int32_t bs) {
  __m256i acc = _mm256_setzero_si256();
  for (int r = 0; r < 16; r++) {
    __m128i va = _mm_loadu_si128((const __m128i *)a);
    __m128i vb = _mm_loadu_si128((const __m128i *)b);
    __m256i wa = _mm256_cvtepu8_epi16(va);
    __m256i wb = _mm256_cvtepu8_epi16(vb);
    __m256i d = _mm256_sub_epi16(wa, wb);
    acc = _mm256_add_epi32(acc, _mm256_madd_epi16(d, d));
    a += as;
    b += bs;
  }
  __m128i lo = _mm256_castsi256_si128(acc);
  __m128i hi = _mm256_extracti128_si256(acc, 1);
  __m128i s = _mm_add_epi32(lo, hi);
  s = _mm_add_epi32(s, _mm_srli_si128(s, 8));
  s = _mm_add_epi32(s, _mm_srli_si128(s, 4));
  return _mm_cvtsi128_si32(s);
}

static __attribute__((noinline, target("sse4.1"))) int32_t sse8x8_sse41(
    const uint8_t *a, int32_t as, const uint8_t *b, int32_t bs) {
  __m128i acc = _mm_setzero_si128();
  for (int r = 0; r < 8; r++) {
    __m128i va = _mm_cvtepu8_epi16(_mm_loadl_epi64((const __m128i *)a));
    __m128i vb = _mm_cvtepu8_epi16(_mm_loadl_epi64((const __m128i *)b));
    __m128i d = _mm_sub_epi16(va, vb);
    acc = _mm_add_epi32(acc, _mm_madd_epi16(d, d));
    a += as;
    b += bs;
  }
  acc = _mm_add_epi32(acc, _mm_srli_si128(acc, 8));
  acc = _mm_add_epi32(acc, _mm_srli_si128(acc, 4));
  return _mm_cvtsi128_si32(acc);
}

static __attribute__((noinline, target("sse4.1"))) void pred16x16_tm_sse41(
    uint8_t *p, const uint8_t *top, int32_t stride) {
  int16_t tl = (int16_t)top[-1];
  __m128i vt = _mm_cvtepu8_epi16(_mm_loadl_epi64((const __m128i *)top));
  __m128i vt_hi = _mm_cvtepu8_epi16(_mm_loadl_epi64((const __m128i *)(top + 8)));
  __m128i vtl = _mm_set1_epi16(tl);
  vt = _mm_sub_epi16(vt, vtl);
  vt_hi = _mm_sub_epi16(vt_hi, vtl);
  for (int r = 0; r < 16; r++) {
    __m128i vl = _mm_set1_epi16((int16_t)p[r * stride - 1]);
    __m128i lo = _mm_add_epi16(vl, vt);
    __m128i hi = _mm_add_epi16(vl, vt_hi);
    _mm_storeu_si128((__m128i *)(p + r * stride), _mm_packus_epi16(lo, hi));
  }
}

static __attribute__((noinline, target("sse4.1"))) void pred8x8_tm_sse41(
    uint8_t *p, const uint8_t *top, int32_t stride) {
  int16_t tl = (int16_t)top[-1];
  __m128i vt = _mm_sub_epi16(_mm_cvtepu8_epi16(_mm_loadl_epi64((const __m128i *)top)),
                             _mm_set1_epi16(tl));
  for (int r = 0; r < 8; r++) {
    __m128i vl = _mm_set1_epi16((int16_t)p[r * stride - 1]);
    __m128i packed = _mm_packus_epi16(_mm_add_epi16(vl, vt), _mm_setzero_si128());
    _mm_storel_epi64((__m128i *)(p + r * stride), packed);
  }
}
#endif

int32_t webp_sse16x16_c(
    const uint8_t *a, int32_t a_off, int32_t a_stride,
    const uint8_t *b, int32_t b_off, int32_t b_stride) {
  const uint8_t *pa = a + a_off;
  const uint8_t *pb = b + b_off;
#if defined(__aarch64__)
  return sse16x16_neon(pa, a_stride, pb, b_stride);
#elif defined(__x86_64__)
  if (webp_x86_caps() & 2) return sse16x16_avx2(pa, a_stride, pb, b_stride);
#endif
  int32_t sum = 0;
  for (int r = 0; r < 16; r++) {
    for (int c = 0; c < 16; c++) {
      int32_t d = (int32_t)pa[c] - (int32_t)pb[c];
      sum += d * d;
    }
    pa += a_stride;
    pb += b_stride;
  }
  return sum;
}

int32_t webp_sse8x8_c(
    const uint8_t *a, int32_t a_off, int32_t a_stride,
    const uint8_t *b, int32_t b_off, int32_t b_stride) {
  const uint8_t *pa = a + a_off;
  const uint8_t *pb = b + b_off;
#if defined(__aarch64__)
  return sse8x8_neon(pa, a_stride, pb, b_stride);
#elif defined(__x86_64__)
  if (webp_x86_caps() & 1) return sse8x8_sse41(pa, a_stride, pb, b_stride);
#endif
  int32_t sum = 0;
  for (int r = 0; r < 8; r++) {
    for (int c = 0; c < 8; c++) {
      int32_t d = (int32_t)pa[c] - (int32_t)pb[c];
      sum += d * d;
    }
    pa += a_stride;
    pb += b_stride;
  }
  return sum;
}

void webp_pred16x16_c(
    int32_t mode, uint8_t *dst, int32_t off, int32_t stride,
    int32_t has_top, int32_t has_left) {
  uint8_t *p = dst + off;
  const uint8_t *top = p - stride;
  if (mode == 0) {
    uint8_t dc = 0x80;
    if (has_top || has_left) {
      int32_t sum = 0;
      if (has_top) {
        for (int c = 0; c < 16; c++) sum += top[c];
      }
      if (has_left) {
        for (int r = 0; r < 16; r++) sum += p[r * stride - 1];
      }
      dc = (uint8_t)((has_top && has_left) ? ((sum + 16) >> 5) : ((sum + 8) >> 4));
    }
    for (int r = 0; r < 16; r++) memset(p + r * stride, dc, 16);
  } else if (mode == 1) {
    for (int r = 0; r < 16; r++) memcpy(p + r * stride, top, 16);
  } else if (mode == 2) {
    for (int r = 0; r < 16; r++) memset(p + r * stride, p[r * stride - 1], 16);
  } else {
    int32_t tl = top[-1];
#if defined(__aarch64__)
    int16x8_t t_lo = vreinterpretq_s16_u16(vmovl_u8(vld1_u8(top)));
    int16x8_t t_hi = vreinterpretq_s16_u16(vmovl_u8(vld1_u8(top + 8)));
    int16x8_t vtl = vdupq_n_s16((int16_t)tl);
    t_lo = vsubq_s16(t_lo, vtl);
    t_hi = vsubq_s16(t_hi, vtl);
    for (int r = 0; r < 16; r++) {
      int16x8_t vl = vdupq_n_s16((int16_t)p[r * stride - 1]);
      uint8x8_t o_lo = vqmovun_s16(vaddq_s16(vl, t_lo));
      uint8x8_t o_hi = vqmovun_s16(vaddq_s16(vl, t_hi));
      vst1q_u8(p + r * stride, vcombine_u8(o_lo, o_hi));
    }
#elif defined(__x86_64__)
    if (webp_x86_caps() & 1) { pred16x16_tm_sse41(p, top, stride); return; }
    for (int r = 0; r < 16; r++) {
      int32_t lp = (int32_t)p[r * stride - 1] - tl;
      uint8_t *row = p + r * stride;
      for (int c = 0; c < 16; c++) row[c] = clamp_u8_i(lp + top[c]);
    }
#else
    for (int r = 0; r < 16; r++) {
      int32_t lp = (int32_t)p[r * stride - 1] - tl;
      uint8_t *row = p + r * stride;
      for (int c = 0; c < 16; c++) row[c] = clamp_u8_i(lp + top[c]);
    }
#endif
  }
}

void webp_pred8x8_c(
    int32_t mode, uint8_t *dst, int32_t off, int32_t stride,
    int32_t has_top, int32_t has_left) {
  uint8_t *p = dst + off;
  const uint8_t *top = p - stride;
  if (mode == 0) {
    uint8_t dc = 0x80;
    if (has_top || has_left) {
      int32_t sum = 0;
      if (has_top) {
        for (int c = 0; c < 8; c++) sum += top[c];
      }
      if (has_left) {
        for (int r = 0; r < 8; r++) sum += p[r * stride - 1];
      }
      dc = (uint8_t)((has_top && has_left) ? ((sum + 8) >> 4) : ((sum + 4) >> 3));
    }
    for (int r = 0; r < 8; r++) memset(p + r * stride, dc, 8);
  } else if (mode == 1) {
    for (int r = 0; r < 8; r++) memcpy(p + r * stride, top, 8);
  } else if (mode == 2) {
    for (int r = 0; r < 8; r++) memset(p + r * stride, p[r * stride - 1], 8);
  } else {
    int32_t tl = top[-1];
#if defined(__aarch64__)
    int16x8_t t_v = vsubq_s16(vreinterpretq_s16_u16(vmovl_u8(vld1_u8(top))),
                              vdupq_n_s16((int16_t)tl));
    for (int r = 0; r < 8; r++) {
      int16x8_t vl = vdupq_n_s16((int16_t)p[r * stride - 1]);
      vst1_u8(p + r * stride, vqmovun_s16(vaddq_s16(vl, t_v)));
    }
#elif defined(__x86_64__)
    if (webp_x86_caps() & 1) { pred8x8_tm_sse41(p, top, stride); return; }
    for (int r = 0; r < 8; r++) {
      int32_t lp = (int32_t)p[r * stride - 1] - tl;
      uint8_t *row = p + r * stride;
      for (int c = 0; c < 8; c++) row[c] = clamp_u8_i(lp + top[c]);
    }
#else
    for (int r = 0; r < 8; r++) {
      int32_t lp = (int32_t)p[r * stride - 1] - tl;
      uint8_t *row = p + r * stride;
      for (int c = 0; c < 8; c++) row[c] = clamp_u8_i(lp + top[c]);
    }
#endif
  }
}

/* =========================== VP8 Loop Filter =========================== */

static inline __attribute__((always_inline)) void lf_filter_line(
    uint8_t *pt, int32_t step, int32_t is_mb_edge,
    int32_t hev_thresh, int32_t interior_limit, int32_t edge_limit) {
  int32_t step2 = step * 2;
  int32_t p1 = pt[-step2], p0 = pt[-step], q0 = pt[0], q1 = pt[step];
  if (iabs32(p0 - q0) * 2 + (iabs32(p1 - q1) >> 1) > edge_limit) return;
  int32_t ad_p10 = iabs32(p1 - p0), ad_q10 = iabs32(q1 - q0);
  if (ad_p10 > interior_limit || ad_q10 > interior_limit) return;
  int32_t step3 = step * 3, step4 = step * 4;
  int32_t p3 = pt[-step4], p2 = pt[-step3], q2 = pt[step2], q3 = pt[step3];
  if (iabs32(p3 - p2) > interior_limit || iabs32(p2 - p1) > interior_limit ||
      iabs32(q3 - q2) > interior_limit || iabs32(q2 - q1) > interior_limit) {
    return;
  }
  int32_t p1s = p1 - 128, p0s = p0 - 128, q0s = q0 - 128, q1s = q1 - 128;
  int32_t hv = (ad_p10 > hev_thresh) || (ad_q10 > hev_thresh);
  if (hv || !is_mb_edge) {
    int32_t outer = hv ? clamp_i8_i(p1s - q1s) : 0;
    int32_t a = clamp_i8_i(outer + 3 * (q0s - p0s));
    int32_t b = clamp_i8_i(a + 3) >> 3;
    int32_t a1 = clamp_i8_i(a + 4) >> 3;
    pt[0] = lf_s2u_c(q0s - a1);
    pt[-step] = lf_s2u_c(p0s + b);
    if (!hv) {
      int32_t a2 = (a1 + 1) >> 1;
      pt[step] = lf_s2u_c(q1s - a2);
      pt[-step2] = lf_s2u_c(p1s + a2);
    }
  } else {
    int32_t p2s = p2 - 128, q2s = q2 - 128;
    int32_t w = clamp_i8_i(clamp_i8_i(p1s - q1s) + 3 * (q0s - p0s));
    int32_t a0 = clamp_i8_i((27 * w + 63) >> 7);
    int32_t a1 = clamp_i8_i((18 * w + 63) >> 7);
    int32_t a2 = clamp_i8_i((9 * w + 63) >> 7);
    pt[0] = lf_s2u_c(q0s - a0);
    pt[-step] = lf_s2u_c(p0s + a0);
    pt[step] = lf_s2u_c(q1s - a1);
    pt[-step2] = lf_s2u_c(p1s + a1);
    pt[step2] = lf_s2u_c(q2s - a2);
    pt[-step3] = lf_s2u_c(p2s + a2);
  }
}

#if defined(__aarch64__)
static inline void neon_transpose_8x8_u8(uint8x8_t *r) {
  uint8x8x2_t t0 = vtrn_u8(r[0], r[1]);
  uint8x8x2_t t1 = vtrn_u8(r[2], r[3]);
  uint8x8x2_t t2 = vtrn_u8(r[4], r[5]);
  uint8x8x2_t t3 = vtrn_u8(r[6], r[7]);
  uint16x4x2_t u0 = vtrn_u16(vreinterpret_u16_u8(t0.val[0]), vreinterpret_u16_u8(t1.val[0]));
  uint16x4x2_t u1 = vtrn_u16(vreinterpret_u16_u8(t0.val[1]), vreinterpret_u16_u8(t1.val[1]));
  uint16x4x2_t u2 = vtrn_u16(vreinterpret_u16_u8(t2.val[0]), vreinterpret_u16_u8(t3.val[0]));
  uint16x4x2_t u3 = vtrn_u16(vreinterpret_u16_u8(t2.val[1]), vreinterpret_u16_u8(t3.val[1]));
  uint32x2x2_t v0 = vtrn_u32(vreinterpret_u32_u16(u0.val[0]), vreinterpret_u32_u16(u2.val[0]));
  uint32x2x2_t v1 = vtrn_u32(vreinterpret_u32_u16(u1.val[0]), vreinterpret_u32_u16(u3.val[0]));
  uint32x2x2_t v2 = vtrn_u32(vreinterpret_u32_u16(u0.val[1]), vreinterpret_u32_u16(u2.val[1]));
  uint32x2x2_t v3 = vtrn_u32(vreinterpret_u32_u16(u1.val[1]), vreinterpret_u32_u16(u3.val[1]));
  r[0] = vreinterpret_u8_u32(v0.val[0]);
  r[1] = vreinterpret_u8_u32(v1.val[0]);
  r[2] = vreinterpret_u8_u32(v2.val[0]);
  r[3] = vreinterpret_u8_u32(v3.val[0]);
  r[4] = vreinterpret_u8_u32(v0.val[1]);
  r[5] = vreinterpret_u8_u32(v1.val[1]);
  r[6] = vreinterpret_u8_u32(v2.val[1]);
  r[7] = vreinterpret_u8_u32(v3.val[1]);
}

static inline void lf_filter_16_neon(
    uint8x16_t *p3, uint8x16_t *p2, uint8x16_t *p1, uint8x16_t *p0,
    uint8x16_t *q0, uint8x16_t *q1, uint8x16_t *q2, uint8x16_t *q3,
    int32_t is_mb_edge, int32_t hev_thresh, int32_t interior_limit, int32_t edge_limit,
    int32_t *out_changed_6) {
  uint8x16_t ad_p0q0 = vabdq_u8(*p0, *q0);
  uint8x16_t ad_p1q1 = vabdq_u8(*p1, *q1);
  uint8x16_t edge_sum = vqaddq_u8(vqshlq_n_u8(ad_p0q0, 1), vshrq_n_u8(ad_p1q1, 1));
  uint8x16_t mask = vcleq_u8(edge_sum, vdupq_n_u8((uint8_t)edge_limit));
  uint8x16_t ad_p10 = vabdq_u8(*p1, *p0);
  uint8x16_t ad_q10 = vabdq_u8(*q1, *q0);
  uint8x16_t mad = vmaxq_u8(vmaxq_u8(ad_p10, ad_q10),
                            vmaxq_u8(vmaxq_u8(vabdq_u8(*p3, *p2), vabdq_u8(*p2, *p1)),
                                     vmaxq_u8(vabdq_u8(*q3, *q2), vabdq_u8(*q2, *q1))));
  mask = vandq_u8(mask, vcleq_u8(mad, vdupq_n_u8((uint8_t)interior_limit)));
  if (vmaxvq_u32(vreinterpretq_u32_u8(mask)) == 0) { *out_changed_6 = 0; return; }

  uint8x16_t hev = vcgtq_u8(vmaxq_u8(ad_p10, ad_q10), vdupq_n_u8((uint8_t)hev_thresh));
  uint8x16_t x80 = vdupq_n_u8(0x80u);
  int8x16_t p2s = vreinterpretq_s8_u8(veorq_u8(*p2, x80));
  int8x16_t p1s = vreinterpretq_s8_u8(veorq_u8(*p1, x80));
  int8x16_t p0s = vreinterpretq_s8_u8(veorq_u8(*p0, x80));
  int8x16_t q0s = vreinterpretq_s8_u8(veorq_u8(*q0, x80));
  int8x16_t q1s = vreinterpretq_s8_u8(veorq_u8(*q1, x80));
  int8x16_t q2s = vreinterpretq_s8_u8(veorq_u8(*q2, x80));

  int16x8_t dq0_lo = vsubl_s8(vget_low_s8(q0s), vget_low_s8(p0s));
  int16x8_t dq0_hi = vsubl_high_s8(q0s, p0s);
  int16x8_t t3_lo = vaddq_s16(dq0_lo, vaddq_s16(dq0_lo, dq0_lo));
  int16x8_t t3_hi = vaddq_s16(dq0_hi, vaddq_s16(dq0_hi, dq0_hi));
  int8x16_t p1m = vqsubq_s8(p1s, q1s);

  if (!is_mb_edge) {
    int8x16_t outer = vandq_s8(p1m, vreinterpretq_s8_u8(hev));
    int8x16_t a = vcombine_s8(
        vqmovn_s16(vaddq_s16(vmovl_s8(vget_low_s8(outer)), t3_lo)),
        vqmovn_s16(vaddq_s16(vmovl_high_s8(outer), t3_hi)));
    int8x16_t b = vshrq_n_s8(vqaddq_s8(a, vdupq_n_s8(3)), 3);
    int8x16_t a1 = vshrq_n_s8(vqaddq_s8(a, vdupq_n_s8(4)), 3);
    int8x16_t ms = vreinterpretq_s8_u8(mask);
    int8x16_t no_hev_m = vandq_s8(ms, vreinterpretq_s8_u8(vmvnq_u8(hev)));
    int8x16_t a2 = vandq_s8(vrshrq_n_s8(a1, 1), no_hev_m);
    *q0 = veorq_u8(vreinterpretq_u8_s8(vqsubq_s8(q0s, vandq_s8(a1, ms))), x80);
    *p0 = veorq_u8(vreinterpretq_u8_s8(vqaddq_s8(p0s, vandq_s8(b, ms))), x80);
    *q1 = veorq_u8(vreinterpretq_u8_s8(vqsubq_s8(q1s, a2)), x80);
    *p1 = veorq_u8(vreinterpretq_u8_s8(vqaddq_s8(p1s, a2)), x80);
    *out_changed_6 = 1;
  } else {
    int8x16_t w = vcombine_s8(
        vqmovn_s16(vaddq_s16(vmovl_s8(vget_low_s8(p1m)), t3_lo)),
        vqmovn_s16(vaddq_s16(vmovl_high_s8(p1m), t3_hi)));
    int8x16_t b_hev = vshrq_n_s8(vqaddq_s8(w, vdupq_n_s8(3)), 3);
    int8x16_t a1_hev = vshrq_n_s8(vqaddq_s8(w, vdupq_n_s8(4)), 3);

    int16x8_t w_lo = vmovl_s8(vget_low_s8(w));
    int16x8_t w_hi = vmovl_high_s8(w);
    int16x8_t c63 = vdupq_n_s16(63);
    int8x16_t a0_mb = vcombine_s8(
        vqmovn_s16(vshrq_n_s16(vmlaq_n_s16(c63, w_lo, 27), 7)),
        vqmovn_s16(vshrq_n_s16(vmlaq_n_s16(c63, w_hi, 27), 7)));
    int8x16_t a1_mb = vcombine_s8(
        vqmovn_s16(vshrq_n_s16(vmlaq_n_s16(c63, w_lo, 18), 7)),
        vqmovn_s16(vshrq_n_s16(vmlaq_n_s16(c63, w_hi, 18), 7)));
    int8x16_t a2_mb = vcombine_s8(
        vqmovn_s16(vshrq_n_s16(vmlaq_n_s16(c63, w_lo, 9), 7)),
        vqmovn_s16(vshrq_n_s16(vmlaq_n_s16(c63, w_hi, 9), 7)));

    int8x16_t ms = vreinterpretq_s8_u8(mask);
    int8x16_t mb_m = vandq_s8(ms, vreinterpretq_s8_u8(vmvnq_u8(hev)));
    int8x16_t dq0 = vandq_s8(vbslq_s8(hev, a1_hev, a0_mb), ms);
    int8x16_t dp0 = vandq_s8(vbslq_s8(hev, b_hev, a0_mb), ms);
    int8x16_t d1 = vandq_s8(a1_mb, mb_m);
    int8x16_t d2 = vandq_s8(a2_mb, mb_m);
    *q0 = veorq_u8(vreinterpretq_u8_s8(vqsubq_s8(q0s, dq0)), x80);
    *p0 = veorq_u8(vreinterpretq_u8_s8(vqaddq_s8(p0s, dp0)), x80);
    *q1 = veorq_u8(vreinterpretq_u8_s8(vqsubq_s8(q1s, d1)), x80);
    *p1 = veorq_u8(vreinterpretq_u8_s8(vqaddq_s8(p1s, d1)), x80);
    *q2 = veorq_u8(vreinterpretq_u8_s8(vqsubq_s8(q2s, d2)), x80);
    *p2 = veorq_u8(vreinterpretq_u8_s8(vqaddq_s8(p2s, d2)), x80);
    *out_changed_6 = 2;
  }
}

static inline void lf_simple_16_neon(
    uint8x16_t *p1, uint8x16_t *p0, uint8x16_t *q0, uint8x16_t *q1,
    int32_t edge_limit, int32_t *out_changed) {
  uint8x16_t edge_sum = vqaddq_u8(vqshlq_n_u8(vabdq_u8(*p0, *q0), 1),
                                  vshrq_n_u8(vabdq_u8(*p1, *q1), 1));
  uint8x16_t mask = vcleq_u8(edge_sum, vdupq_n_u8((uint8_t)edge_limit));
  if (vmaxvq_u32(vreinterpretq_u32_u8(mask)) == 0) { *out_changed = 0; return; }
  uint8x16_t x80 = vdupq_n_u8(0x80u);
  int8x16_t p1s = vreinterpretq_s8_u8(veorq_u8(*p1, x80));
  int8x16_t p0s = vreinterpretq_s8_u8(veorq_u8(*p0, x80));
  int8x16_t q0s = vreinterpretq_s8_u8(veorq_u8(*q0, x80));
  int8x16_t q1s = vreinterpretq_s8_u8(veorq_u8(*q1, x80));
  int16x8_t dq0_lo = vsubl_s8(vget_low_s8(q0s), vget_low_s8(p0s));
  int16x8_t dq0_hi = vsubl_high_s8(q0s, p0s);
  int16x8_t t3_lo = vaddq_s16(dq0_lo, vaddq_s16(dq0_lo, dq0_lo));
  int16x8_t t3_hi = vaddq_s16(dq0_hi, vaddq_s16(dq0_hi, dq0_hi));
  int8x16_t p1m = vqsubq_s8(p1s, q1s);
  int8x16_t a = vcombine_s8(
      vqmovn_s16(vaddq_s16(vmovl_s8(vget_low_s8(p1m)), t3_lo)),
      vqmovn_s16(vaddq_s16(vmovl_high_s8(p1m), t3_hi)));
  int8x16_t ms = vreinterpretq_s8_u8(mask);
  int8x16_t b = vandq_s8(vshrq_n_s8(vqaddq_s8(a, vdupq_n_s8(3)), 3), ms);
  int8x16_t a1 = vandq_s8(vshrq_n_s8(vqaddq_s8(a, vdupq_n_s8(4)), 3), ms);
  *q0 = veorq_u8(vreinterpretq_u8_s8(vqsubq_s8(q0s, a1)), x80);
  *p0 = veorq_u8(vreinterpretq_u8_s8(vqaddq_s8(p0s, b)), x80);
  *out_changed = 1;
}
#elif defined(__x86_64__)
static inline __attribute__((always_inline, target("sse4.1"))) __m128i sse_abs_diff_u8(__m128i a, __m128i b) {
  return _mm_sub_epi8(_mm_max_epu8(a, b), _mm_min_epu8(a, b));
}

static inline __attribute__((always_inline, target("sse4.1"))) void sse_transpose_8x8_regs(__m128i *cols) {
  __m128i a0 = _mm_unpacklo_epi8(cols[0], cols[1]);
  __m128i a1 = _mm_unpacklo_epi8(cols[2], cols[3]);
  __m128i a2 = _mm_unpacklo_epi8(cols[4], cols[5]);
  __m128i a3 = _mm_unpacklo_epi8(cols[6], cols[7]);
  __m128i b0 = _mm_unpacklo_epi16(a0, a1);
  __m128i b1 = _mm_unpackhi_epi16(a0, a1);
  __m128i b2 = _mm_unpacklo_epi16(a2, a3);
  __m128i b3 = _mm_unpackhi_epi16(a2, a3);
  __m128i c0 = _mm_unpacklo_epi32(b0, b2);
  __m128i c1 = _mm_unpackhi_epi32(b0, b2);
  __m128i c2 = _mm_unpacklo_epi32(b1, b3);
  __m128i c3 = _mm_unpackhi_epi32(b1, b3);
  cols[0] = c0;
  cols[1] = _mm_srli_si128(c0, 8);
  cols[2] = c1;
  cols[3] = _mm_srli_si128(c1, 8);
  cols[4] = c2;
  cols[5] = _mm_srli_si128(c2, 8);
  cols[6] = c3;
  cols[7] = _mm_srli_si128(c3, 8);
}

static inline __attribute__((always_inline, target("sse4.1"))) void sse_transpose_8x8_u8(const uint8_t *pt, int32_t off, int32_t stride, __m128i *cols) {
  for (int i = 0; i < 8; i++) cols[i] = _mm_loadl_epi64((const __m128i *)(pt + i * stride + off));
  sse_transpose_8x8_regs(cols);
}

static __attribute__((noinline, target("sse4.1"))) void lf_filter_16_sse41(
    __m128i *p3, __m128i *p2, __m128i *p1, __m128i *p0,
    __m128i *q0, __m128i *q1, __m128i *q2, __m128i *q3,
    int32_t is_mb_edge, int32_t hev_thresh, int32_t interior_limit, int32_t edge_limit,
    int32_t *out_changed) {
  const __m128i x80 = _mm_set1_epi8((char)0x80);
  const __m128i m7f = _mm_set1_epi8(0x7f);
  __m128i ad_p0q0 = sse_abs_diff_u8(*p0, *q0);
  __m128i ad_p1q1 = sse_abs_diff_u8(*p1, *q1);
  __m128i ad_p0q0_2 = _mm_adds_epu8(ad_p0q0, ad_p0q0);
  __m128i ad_p1q1_h = _mm_and_si128(_mm_srli_epi16(ad_p1q1, 1), m7f);
  __m128i edge_sum = _mm_adds_epu8(ad_p0q0_2, ad_p1q1_h);
  __m128i v_el = _mm_set1_epi8((char)edge_limit);
  /* unsigned le: max_epu8(a, b) == b */
  __m128i mask = _mm_cmpeq_epi8(_mm_max_epu8(edge_sum, v_el), v_el);

  __m128i ad_p10 = sse_abs_diff_u8(*p1, *p0);
  __m128i ad_q10 = sse_abs_diff_u8(*q1, *q0);
  __m128i mad = _mm_max_epu8(_mm_max_epu8(ad_p10, ad_q10),
                             _mm_max_epu8(_mm_max_epu8(sse_abs_diff_u8(*p3, *p2), sse_abs_diff_u8(*p2, *p1)),
                                          _mm_max_epu8(sse_abs_diff_u8(*q3, *q2), sse_abs_diff_u8(*q2, *q1))));
  __m128i v_il = _mm_set1_epi8((char)interior_limit);
  mask = _mm_and_si128(mask, _mm_cmpeq_epi8(_mm_max_epu8(mad, v_il), v_il));
  if (_mm_testz_si128(mask, mask)) { *out_changed = 0; return; }

  __m128i v_ht = _mm_set1_epi8((char)hev_thresh);
  __m128i mad10 = _mm_max_epu8(ad_p10, ad_q10);
  __m128i hev = _mm_xor_si128(_mm_cmpeq_epi8(_mm_max_epu8(mad10, v_ht), v_ht), _mm_set1_epi8(-1));

  __m128i p2s = _mm_xor_si128(*p2, x80), p1s = _mm_xor_si128(*p1, x80), p0s = _mm_xor_si128(*p0, x80);
  __m128i q0s = _mm_xor_si128(*q0, x80), q1s = _mm_xor_si128(*q1, x80), q2s = _mm_xor_si128(*q2, x80);

  __m128i dq0_s = _mm_subs_epi8(q0s, p0s);
  __m128i p1m = _mm_subs_epi8(p1s, q1s);
  /* Exact 16-bit for outer + 3 * (q0s - p0s) */
  __m128i q0_lo = _mm_cvtepi8_epi16(q0s), q0_hi = _mm_cvtepi8_epi16(_mm_srli_si128(q0s, 8));
  __m128i p0_lo = _mm_cvtepi8_epi16(p0s), p0_hi = _mm_cvtepi8_epi16(_mm_srli_si128(p0s, 8));
  __m128i d_lo = _mm_sub_epi16(q0_lo, p0_lo), d_hi = _mm_sub_epi16(q0_hi, p0_hi);
  __m128i t3_lo = _mm_add_epi16(d_lo, _mm_add_epi16(d_lo, d_lo));
  __m128i t3_hi = _mm_add_epi16(d_hi, _mm_add_epi16(d_hi, d_hi));
  (void)dq0_s;

  if (!is_mb_edge) {
    __m128i outer = _mm_and_si128(p1m, hev);
    __m128i a_lo = _mm_add_epi16(_mm_cvtepi8_epi16(outer), t3_lo);
    __m128i a_hi = _mm_add_epi16(_mm_cvtepi8_epi16(_mm_srli_si128(outer, 8)), t3_hi);
    __m128i a = _mm_packs_epi16(a_lo, a_hi);
    /* (a + 3) >> 3 in signed arithmetic */
    __m128i b = _mm_packs_epi16(
        _mm_srai_epi16(_mm_cvtepi8_epi16(_mm_adds_epi8(a, _mm_set1_epi8(3))), 3),
        _mm_srai_epi16(_mm_cvtepi8_epi16(_mm_srli_si128(_mm_adds_epi8(a, _mm_set1_epi8(3)), 8)), 3));
    __m128i a1 = _mm_packs_epi16(
        _mm_srai_epi16(_mm_cvtepi8_epi16(_mm_adds_epi8(a, _mm_set1_epi8(4))), 3),
        _mm_srai_epi16(_mm_cvtepi8_epi16(_mm_srli_si128(_mm_adds_epi8(a, _mm_set1_epi8(4)), 8)), 3));
    __m128i no_hev_m = _mm_andnot_si128(hev, mask);
    __m128i a2 = _mm_packs_epi16(
        _mm_srai_epi16(_mm_add_epi16(_mm_cvtepi8_epi16(a1), _mm_set1_epi16(1)), 1),
        _mm_srai_epi16(_mm_add_epi16(_mm_cvtepi8_epi16(_mm_srli_si128(a1, 8)), _mm_set1_epi16(1)), 1));
    a2 = _mm_and_si128(a2, no_hev_m);
    *q0 = _mm_xor_si128(_mm_subs_epi8(q0s, _mm_and_si128(a1, mask)), x80);
    *p0 = _mm_xor_si128(_mm_adds_epi8(p0s, _mm_and_si128(b, mask)), x80);
    *q1 = _mm_xor_si128(_mm_subs_epi8(q1s, a2), x80);
    *p1 = _mm_xor_si128(_mm_adds_epi8(p1s, a2), x80);
    *out_changed = 1;
  } else {
    __m128i w_lo = _mm_add_epi16(_mm_cvtepi8_epi16(p1m), t3_lo);
    __m128i w_hi = _mm_add_epi16(_mm_cvtepi8_epi16(_mm_srli_si128(p1m, 8)), t3_hi);
    __m128i w = _mm_packs_epi16(w_lo, w_hi);
    w_lo = _mm_cvtepi8_epi16(w);
    w_hi = _mm_cvtepi8_epi16(_mm_srli_si128(w, 8));
    __m128i b_hev = _mm_packs_epi16(
        _mm_srai_epi16(_mm_cvtepi8_epi16(_mm_adds_epi8(w, _mm_set1_epi8(3))), 3),
        _mm_srai_epi16(_mm_cvtepi8_epi16(_mm_srli_si128(_mm_adds_epi8(w, _mm_set1_epi8(3)), 8)), 3));
    __m128i a1_hev = _mm_packs_epi16(
        _mm_srai_epi16(_mm_cvtepi8_epi16(_mm_adds_epi8(w, _mm_set1_epi8(4))), 3),
        _mm_srai_epi16(_mm_cvtepi8_epi16(_mm_srli_si128(_mm_adds_epi8(w, _mm_set1_epi8(4)), 8)), 3));
    __m128i c63 = _mm_set1_epi16(63);
    __m128i a0_mb = _mm_packs_epi16(
        _mm_srai_epi16(_mm_add_epi16(_mm_mullo_epi16(w_lo, _mm_set1_epi16(27)), c63), 7),
        _mm_srai_epi16(_mm_add_epi16(_mm_mullo_epi16(w_hi, _mm_set1_epi16(27)), c63), 7));
    __m128i a1_mb = _mm_packs_epi16(
        _mm_srai_epi16(_mm_add_epi16(_mm_mullo_epi16(w_lo, _mm_set1_epi16(18)), c63), 7),
        _mm_srai_epi16(_mm_add_epi16(_mm_mullo_epi16(w_hi, _mm_set1_epi16(18)), c63), 7));
    __m128i a2_mb = _mm_packs_epi16(
        _mm_srai_epi16(_mm_add_epi16(_mm_mullo_epi16(w_lo, _mm_set1_epi16(9)), c63), 7),
        _mm_srai_epi16(_mm_add_epi16(_mm_mullo_epi16(w_hi, _mm_set1_epi16(9)), c63), 7));

    __m128i no_hev_m = _mm_andnot_si128(hev, mask);
    __m128i dq0 = _mm_and_si128(_mm_blendv_epi8(a0_mb, a1_hev, hev), mask);
    __m128i dp0 = _mm_and_si128(_mm_blendv_epi8(a0_mb, b_hev, hev), mask);
    __m128i d1 = _mm_and_si128(a1_mb, no_hev_m);
    __m128i d2 = _mm_and_si128(a2_mb, no_hev_m);
    *q0 = _mm_xor_si128(_mm_subs_epi8(q0s, dq0), x80);
    *p0 = _mm_xor_si128(_mm_adds_epi8(p0s, dp0), x80);
    *q1 = _mm_xor_si128(_mm_subs_epi8(q1s, d1), x80);
    *p1 = _mm_xor_si128(_mm_adds_epi8(p1s, d1), x80);
    *q2 = _mm_xor_si128(_mm_subs_epi8(q2s, d2), x80);
    *p2 = _mm_xor_si128(_mm_adds_epi8(p2s, d2), x80);
    *out_changed = 2;
  }
}

static __attribute__((noinline, target("sse4.1"))) void filter_v_edge_sse41(
    uint8_t *pt, int32_t stride, int32_t count,
    int32_t is_mb_edge, int32_t hev_thresh, int32_t interior_limit, int32_t edge_limit) {
  int32_t s2 = stride * 2, s3 = stride * 3, s4 = stride * 4;
  __m128i p3, p2, p1, p0, q0, q1, q2, q3;
  if (count == 16) {
    p3 = _mm_loadu_si128((const __m128i *)(pt - s4)); p2 = _mm_loadu_si128((const __m128i *)(pt - s3));
    p1 = _mm_loadu_si128((const __m128i *)(pt - s2)); p0 = _mm_loadu_si128((const __m128i *)(pt - stride));
    q0 = _mm_loadu_si128((const __m128i *)pt);        q1 = _mm_loadu_si128((const __m128i *)(pt + stride));
    q2 = _mm_loadu_si128((const __m128i *)(pt + s2)); q3 = _mm_loadu_si128((const __m128i *)(pt + s3));
  } else {
    p3 = _mm_loadl_epi64((const __m128i *)(pt - s4)); p2 = _mm_loadl_epi64((const __m128i *)(pt - s3));
    p1 = _mm_loadl_epi64((const __m128i *)(pt - s2)); p0 = _mm_loadl_epi64((const __m128i *)(pt - stride));
    q0 = _mm_loadl_epi64((const __m128i *)pt);        q1 = _mm_loadl_epi64((const __m128i *)(pt + stride));
    q2 = _mm_loadl_epi64((const __m128i *)(pt + s2)); q3 = _mm_loadl_epi64((const __m128i *)(pt + s3));
  }
  int32_t ch = 0;
  lf_filter_16_sse41(&p3, &p2, &p1, &p0, &q0, &q1, &q2, &q3,
                     is_mb_edge, hev_thresh, interior_limit, edge_limit, &ch);
  if (!ch) return;
  if (count == 16) {
    _mm_storeu_si128((__m128i *)pt, q0);
    _mm_storeu_si128((__m128i *)(pt - stride), p0);
    _mm_storeu_si128((__m128i *)(pt + stride), q1);
    _mm_storeu_si128((__m128i *)(pt - s2), p1);
    if (ch == 2) {
      _mm_storeu_si128((__m128i *)(pt + s2), q2);
      _mm_storeu_si128((__m128i *)(pt - s3), p2);
    }
  } else {
    _mm_storel_epi64((__m128i *)pt, q0);
    _mm_storel_epi64((__m128i *)(pt - stride), p0);
    _mm_storel_epi64((__m128i *)(pt + stride), q1);
    _mm_storel_epi64((__m128i *)(pt - s2), p1);
    if (ch == 2) {
      _mm_storel_epi64((__m128i *)(pt + s2), q2);
      _mm_storel_epi64((__m128i *)(pt - s3), p2);
    }
  }
}

static __attribute__((noinline, target("sse4.1"))) void filter_h_edge_sse41(
    uint8_t *pt, int32_t stride, int32_t count,
    int32_t is_mb_edge, int32_t hev_thresh, int32_t interior_limit, int32_t edge_limit) {
  __m128i t[8], b[8];
  sse_transpose_8x8_u8(pt, -4, stride, t);
  if (count == 16) {
    sse_transpose_8x8_u8(pt + 8 * stride, -4, stride, b);
    for (int i = 0; i < 8; i++) t[i] = _mm_unpacklo_epi64(t[i], b[i]);
  }
  int32_t ch = 0;
  lf_filter_16_sse41(&t[0], &t[1], &t[2], &t[3], &t[4], &t[5], &t[6], &t[7],
                     is_mb_edge, hev_thresh, interior_limit, edge_limit, &ch);
  if (!ch) return;
  __m128i top_r[8];
  for (int i = 0; i < 8; i++) top_r[i] = t[i];
  sse_transpose_8x8_regs(top_r);
  for (int r = 0; r < 8; r++) _mm_storel_epi64((__m128i *)(pt + r * stride - 4), top_r[r]);
  if (count == 16) {
    __m128i bot_r[8];
    for (int i = 0; i < 8; i++) bot_r[i] = _mm_srli_si128(t[i], 8);
    sse_transpose_8x8_regs(bot_r);
    for (int r = 0; r < 8; r++) _mm_storel_epi64((__m128i *)(pt + (r + 8) * stride - 4), bot_r[r]);
  }
}

static inline __attribute__((always_inline, target("sse4.1"))) void lf_simple_16_sse41(
    __m128i p1, __m128i *p0_io, __m128i *q0_io, __m128i q1, int32_t edge_limit, int32_t *out_changed) {
  const __m128i x80 = _mm_set1_epi8((char)0x80);
  const __m128i m7f = _mm_set1_epi8(0x7f);
  __m128i p0 = *p0_io, q0 = *q0_io;
  __m128i ad0 = sse_abs_diff_u8(p0, q0);
  __m128i ad1 = sse_abs_diff_u8(p1, q1);
  __m128i edge_sum = _mm_adds_epu8(_mm_adds_epu8(ad0, ad0), _mm_and_si128(_mm_srli_epi16(ad1, 1), m7f));
  __m128i v_el = _mm_set1_epi8((char)edge_limit);
  __m128i mask = _mm_cmpeq_epi8(_mm_max_epu8(edge_sum, v_el), v_el);
  if (_mm_testz_si128(mask, mask)) { *out_changed = 0; return; }
  __m128i p1s = _mm_xor_si128(p1, x80), p0s = _mm_xor_si128(p0, x80);
  __m128i q0s = _mm_xor_si128(q0, x80), q1s = _mm_xor_si128(q1, x80);
  __m128i p1m = _mm_subs_epi8(p1s, q1s);
  __m128i d_lo = _mm_sub_epi16(_mm_cvtepi8_epi16(q0s), _mm_cvtepi8_epi16(p0s));
  __m128i d_hi = _mm_sub_epi16(_mm_cvtepi8_epi16(_mm_srli_si128(q0s, 8)), _mm_cvtepi8_epi16(_mm_srli_si128(p0s, 8)));
  __m128i t3_lo = _mm_add_epi16(d_lo, _mm_add_epi16(d_lo, d_lo));
  __m128i t3_hi = _mm_add_epi16(d_hi, _mm_add_epi16(d_hi, d_hi));
  __m128i a = _mm_packs_epi16(
      _mm_add_epi16(_mm_cvtepi8_epi16(p1m), t3_lo),
      _mm_add_epi16(_mm_cvtepi8_epi16(_mm_srli_si128(p1m, 8)), t3_hi));
  __m128i ap3 = _mm_adds_epi8(a, _mm_set1_epi8(3));
  __m128i ap4 = _mm_adds_epi8(a, _mm_set1_epi8(4));
  __m128i b = _mm_packs_epi16(
      _mm_srai_epi16(_mm_cvtepi8_epi16(ap3), 3),
      _mm_srai_epi16(_mm_cvtepi8_epi16(_mm_srli_si128(ap3, 8)), 3));
  __m128i a1 = _mm_packs_epi16(
      _mm_srai_epi16(_mm_cvtepi8_epi16(ap4), 3),
      _mm_srai_epi16(_mm_cvtepi8_epi16(_mm_srli_si128(ap4, 8)), 3));
  *q0_io = _mm_xor_si128(_mm_subs_epi8(q0s, _mm_and_si128(a1, mask)), x80);
  *p0_io = _mm_xor_si128(_mm_adds_epi8(p0s, _mm_and_si128(b, mask)), x80);
  *out_changed = 1;
}

static __attribute__((noinline, target("sse4.1"))) void simple_filter_v_edge_sse41(
    uint8_t *pt, int32_t stride, int32_t edge_limit) {
  __m128i p1 = _mm_loadu_si128((const __m128i *)(pt - 2 * stride));
  __m128i p0 = _mm_loadu_si128((const __m128i *)(pt - stride));
  __m128i q0 = _mm_loadu_si128((const __m128i *)pt);
  __m128i q1 = _mm_loadu_si128((const __m128i *)(pt + stride));
  int32_t ch = 0;
  lf_simple_16_sse41(p1, &p0, &q0, q1, edge_limit, &ch);
  if (ch) {
    _mm_storeu_si128((__m128i *)pt, q0);
    _mm_storeu_si128((__m128i *)(pt - stride), p0);
  }
}

static __attribute__((noinline, target("sse4.1"))) void simple_filter_h_edge_sse41(
    uint8_t *pt, int32_t stride, int32_t edge_limit) {
  __m128i t[8], b[8];
  sse_transpose_8x8_u8(pt, -4, stride, t);
  sse_transpose_8x8_u8(pt + 8 * stride, -4, stride, b);
  __m128i p1 = _mm_unpacklo_epi64(t[2], b[2]);
  __m128i p0 = _mm_unpacklo_epi64(t[3], b[3]);
  __m128i q0 = _mm_unpacklo_epi64(t[4], b[4]);
  __m128i q1 = _mm_unpacklo_epi64(t[5], b[5]);
  int32_t ch = 0;
  lf_simple_16_sse41(p1, &p0, &q0, q1, edge_limit, &ch);
  if (!ch) return;
  uint16_t p0_w = 0, q0_w = 0;
  (void)p0_w; (void)q0_w;
  uint16_t pairs[16];
  __m128i lo = _mm_unpacklo_epi8(p0, q0);
  __m128i hi = _mm_unpackhi_epi8(p0, q0);
  _mm_storeu_si128((__m128i *)pairs, lo);
  _mm_storeu_si128((__m128i *)(pairs + 8), hi);
  for (int r = 0; r < 16; r++) memcpy(pt + r * stride - 1, &pairs[r], 2);
}
#endif

void webp_filter_v_edge_c(
    uint8_t *pixels, int32_t point, int32_t stride, int32_t count,
    int32_t is_mb_edge, int32_t hev_thresh, int32_t interior_limit, int32_t edge_limit) {
  uint8_t *pt = pixels + point;
#if defined(__aarch64__)
  if (count == 16 || count == 8) {
    int32_t s2 = stride * 2, s3 = stride * 3, s4 = stride * 4;
    uint8x16_t p3, p2, p1, p0, q0, q1, q2, q3;
    if (count == 16) {
      p3 = vld1q_u8(pt - s4); p2 = vld1q_u8(pt - s3);
      p1 = vld1q_u8(pt - s2); p0 = vld1q_u8(pt - stride);
      q0 = vld1q_u8(pt);      q1 = vld1q_u8(pt + stride);
      q2 = vld1q_u8(pt + s2); q3 = vld1q_u8(pt + s3);
    } else {
      uint8x8_t z = vdup_n_u8(0);
      p3 = vcombine_u8(vld1_u8(pt - s4), z); p2 = vcombine_u8(vld1_u8(pt - s3), z);
      p1 = vcombine_u8(vld1_u8(pt - s2), z); p0 = vcombine_u8(vld1_u8(pt - stride), z);
      q0 = vcombine_u8(vld1_u8(pt), z);      q1 = vcombine_u8(vld1_u8(pt + stride), z);
      q2 = vcombine_u8(vld1_u8(pt + s2), z); q3 = vcombine_u8(vld1_u8(pt + s3), z);
    }
    int32_t ch = 0;
    lf_filter_16_neon(&p3, &p2, &p1, &p0, &q0, &q1, &q2, &q3,
                      is_mb_edge, hev_thresh, interior_limit, edge_limit, &ch);
    if (!ch) return;
    if (count == 16) {
      vst1q_u8(pt, q0); vst1q_u8(pt - stride, p0);
      vst1q_u8(pt + stride, q1); vst1q_u8(pt - s2, p1);
      if (ch == 2) { vst1q_u8(pt + s2, q2); vst1q_u8(pt - s3, p2); }
    } else {
      vst1_u8(pt, vget_low_u8(q0)); vst1_u8(pt - stride, vget_low_u8(p0));
      vst1_u8(pt + stride, vget_low_u8(q1)); vst1_u8(pt - s2, vget_low_u8(p1));
      if (ch == 2) { vst1_u8(pt + s2, vget_low_u8(q2)); vst1_u8(pt - s3, vget_low_u8(p2)); }
    }
    return;
  }
#elif defined(__x86_64__)
  if ((count == 16 || count == 8) && (webp_x86_caps() & 1)) {
    filter_v_edge_sse41(pt, stride, count, is_mb_edge, hev_thresh, interior_limit, edge_limit);
    return;
  }
#endif
  for (int32_t i = 0; i < count; i++) {
    lf_filter_line(pt + i, stride, is_mb_edge, hev_thresh, interior_limit, edge_limit);
  }
}

void webp_filter_h_edge_c(
    uint8_t *pixels, int32_t point, int32_t stride, int32_t count,
    int32_t is_mb_edge, int32_t hev_thresh, int32_t interior_limit, int32_t edge_limit) {
  uint8_t *pt = pixels + point;
#if defined(__aarch64__)
  if (count == 16 || count == 8) {
    uint8x8_t t[8], b[8];
    for (int i = 0; i < 8; i++) t[i] = vld1_u8(pt + i * stride - 4);
    neon_transpose_8x8_u8(t);
    if (count == 16) {
      for (int i = 0; i < 8; i++) b[i] = vld1_u8(pt + (i + 8) * stride - 4);
      neon_transpose_8x8_u8(b);
    } else {
      for (int i = 0; i < 8; i++) b[i] = vdup_n_u8(0);
    }
    uint8x16_t v[8];
    for (int i = 0; i < 8; i++) v[i] = vcombine_u8(t[i], b[i]);
    int32_t ch = 0;
    lf_filter_16_neon(&v[0], &v[1], &v[2], &v[3], &v[4], &v[5], &v[6], &v[7],
                      is_mb_edge, hev_thresh, interior_limit, edge_limit, &ch);
    if (!ch) return;
    for (int i = 0; i < 8; i++) t[i] = vget_low_u8(v[i]);
    neon_transpose_8x8_u8(t);
    for (int i = 0; i < 8; i++) vst1_u8(pt + i * stride - 4, t[i]);
    if (count == 16) {
      for (int i = 0; i < 8; i++) b[i] = vget_high_u8(v[i]);
      neon_transpose_8x8_u8(b);
      for (int i = 0; i < 8; i++) vst1_u8(pt + (i + 8) * stride - 4, b[i]);
    }
    return;
  }
#elif defined(__x86_64__)
  if ((count == 16 || count == 8) && (webp_x86_caps() & 1)) {
    filter_h_edge_sse41(pt, stride, count, is_mb_edge, hev_thresh, interior_limit, edge_limit);
    return;
  }
#endif
  for (int32_t i = 0; i < count; i++) {
    lf_filter_line(pt, 1, is_mb_edge, hev_thresh, interior_limit, edge_limit);
    pt += stride;
  }
}

static inline __attribute__((always_inline)) void lf_simple_line(
    uint8_t *pt, int32_t edge_step, int32_t edge_limit) {
  int32_t edge_step2 = edge_step * 2;
  int32_t p1 = pt[-edge_step2], p0 = pt[-edge_step], q0 = pt[0], q1 = pt[edge_step];
  if (iabs32(p0 - q0) * 2 + (iabs32(p1 - q1) >> 1) <= edge_limit) {
    int32_t p1s = p1 - 128, p0s = p0 - 128, q0s = q0 - 128, q1s = q1 - 128;
    int32_t a = clamp_i8_i(clamp_i8_i(p1s - q1s) + 3 * (q0s - p0s));
    int32_t b = clamp_i8_i(a + 3) >> 3;
    int32_t a1 = clamp_i8_i(a + 4) >> 3;
    pt[0] = lf_s2u_c(q0s - a1);
    pt[-edge_step] = lf_s2u_c(p0s + b);
  }
}

void webp_simple_filter_v_edge_c(
    uint8_t *pixels, int32_t point, int32_t stride, int32_t edge_limit) {
  uint8_t *pt = pixels + point;
#if defined(__aarch64__)
  uint8x16_t p1 = vld1q_u8(pt - 2 * stride), p0 = vld1q_u8(pt - stride);
  uint8x16_t q0 = vld1q_u8(pt), q1 = vld1q_u8(pt + stride);
  int32_t ch = 0;
  lf_simple_16_neon(&p1, &p0, &q0, &q1, edge_limit, &ch);
  if (ch) { vst1q_u8(pt, q0); vst1q_u8(pt - stride, p0); }
#elif defined(__x86_64__)
  if (webp_x86_caps() & 1) { simple_filter_v_edge_sse41(pt, stride, edge_limit); return; }
  for (int i = 0; i < 16; i++) lf_simple_line(pt + i, stride, edge_limit);
#else
  for (int i = 0; i < 16; i++) lf_simple_line(pt + i, stride, edge_limit);
#endif
}

void webp_simple_filter_h_edge_c(
    uint8_t *pixels, int32_t point, int32_t stride, int32_t edge_limit) {
  uint8_t *pt = pixels + point;
#if defined(__aarch64__)
  uint8x8_t t[8], b[8];
  for (int i = 0; i < 8; i++) t[i] = vld1_u8(pt + i * stride - 4);
  neon_transpose_8x8_u8(t);
  for (int i = 0; i < 8; i++) b[i] = vld1_u8(pt + (i + 8) * stride - 4);
  neon_transpose_8x8_u8(b);
  uint8x16_t p1 = vcombine_u8(t[2], b[2]), p0 = vcombine_u8(t[3], b[3]);
  uint8x16_t q0 = vcombine_u8(t[4], b[4]), q1 = vcombine_u8(t[5], b[5]);
  int32_t ch = 0;
  lf_simple_16_neon(&p1, &p0, &q0, &q1, edge_limit, &ch);
  if (!ch) return;
  uint8x16x2_t pq = vzipq_u8(p0, q0);
  uint16_t buf[16];
  vst1q_u16(buf, vreinterpretq_u16_u8(pq.val[0]));
  vst1q_u16(buf + 8, vreinterpretq_u16_u8(pq.val[1]));
  for (int i = 0; i < 16; i++) memcpy(pt + i * stride - 1, &buf[i], 2);
#elif defined(__x86_64__)
  if (webp_x86_caps() & 1) { simple_filter_h_edge_sse41(pt, stride, edge_limit); return; }
  for (int i = 0; i < 16; i++) {
    lf_simple_line(pt, 1, edge_limit);
    pt += stride;
  }
#else
  for (int i = 0; i < 16; i++) {
    lf_simple_line(pt, 1, edge_limit);
    pt += stride;
  }
#endif
}

/* =========================== VP8 Quant / FDCT / IDCT =========================== */

static const int32_t k_zigzag[16] = {
  0, 1, 4, 8, 5, 2, 3, 6, 9, 12, 13, 10, 7, 11, 14, 15
};

#if defined(__aarch64__)
static inline void neon_transpose_4x4_s32(int32x4_t *r0, int32x4_t *r1, int32x4_t *r2, int32x4_t *r3) {
  int32x4x2_t a = vtrnq_s32(*r0, *r1);
  int32x4x2_t b = vtrnq_s32(*r2, *r3);
  *r0 = vcombine_s32(vget_low_s32(a.val[0]), vget_low_s32(b.val[0]));
  *r1 = vcombine_s32(vget_low_s32(a.val[1]), vget_low_s32(b.val[1]));
  *r2 = vcombine_s32(vget_high_s32(a.val[0]), vget_high_s32(b.val[0]));
  *r3 = vcombine_s32(vget_high_s32(a.val[1]), vget_high_s32(b.val[1]));
}
#elif defined(__x86_64__)
static __attribute__((noinline, target("avx2"))) int32_t quantize_block_avx2(
    const int32_t *in, int32_t iq_dc, int32_t iq_ac, int32_t bias_dc, int32_t bias_ac,
    int32_t q_dc, int32_t q_ac, const int32_t *sharpen, int32_t *oq, int32_t *odq) {
  __m256i viq0 = _mm256_set_epi32(iq_ac, iq_ac, iq_ac, iq_ac, iq_ac, iq_ac, iq_ac, iq_dc);
  __m256i viq1 = _mm256_set1_epi32(iq_ac);
  __m256i vb0 = _mm256_set_epi32(bias_ac, bias_ac, bias_ac, bias_ac, bias_ac, bias_ac, bias_ac, bias_dc);
  __m256i vb1 = _mm256_set1_epi32(bias_ac);
  __m256i vq0 = _mm256_set_epi32(q_ac, q_ac, q_ac, q_ac, q_ac, q_ac, q_ac, q_dc);
  __m256i vq1 = _mm256_set1_epi32(q_ac);
  __m256i v2047 = _mm256_set1_epi32(2047);

  __m256i c0 = _mm256_loadu_si256((const __m256i *)in);
  __m256i c1 = _mm256_loadu_si256((const __m256i *)(in + 8));
  __m256i s0 = _mm256_loadu_si256((const __m256i *)sharpen);
  __m256i s1 = _mm256_loadu_si256((const __m256i *)(sharpen + 8));
  __m256i neg0 = _mm256_srai_epi32(c0, 31);
  __m256i neg1 = _mm256_srai_epi32(c1, 31);
  __m256i abs0 = _mm256_add_epi32(_mm256_abs_epi32(c0), s0);
  __m256i abs1 = _mm256_add_epi32(_mm256_abs_epi32(c1), s1);
  __m256i r0 = _mm256_srai_epi32(_mm256_add_epi32(_mm256_mullo_epi32(abs0, viq0), vb0), 17);
  __m256i r1 = _mm256_srai_epi32(_mm256_add_epi32(_mm256_mullo_epi32(abs1, viq1), vb1), 17);
  __m256i l0 = _mm256_min_epi32(r0, v2047);
  __m256i l1 = _mm256_min_epi32(r1, v2047);
  __m256i nz = _mm256_or_si256(l0, l1);
  if (_mm256_testz_si256(nz, nz)) {
    memset(oq, 0, 64);
    memset(odq, 0, 64);
    return 0;
  }
  __m256i sl0 = _mm256_sub_epi32(_mm256_xor_si256(l0, neg0), neg0);
  __m256i sl1 = _mm256_sub_epi32(_mm256_xor_si256(l1, neg1), neg1);
  _mm256_storeu_si256((__m256i *)odq, _mm256_mullo_epi32(sl0, vq0));
  _mm256_storeu_si256((__m256i *)(odq + 8), _mm256_mullo_epi32(sl1, vq1));
  int32_t tmp[16];
  _mm256_storeu_si256((__m256i *)tmp, sl0);
  _mm256_storeu_si256((__m256i *)(tmp + 8), sl1);
  int32_t nz_mask = 0;
  for (int z = 0; z < 16; z++) {
    int32_t v = tmp[k_zigzag[z]];
    oq[z] = v;
    if (v != 0) nz_mask |= (1 << z);
  }
  return nz_mask ? (32 - __builtin_clz((uint32_t)nz_mask)) : 0;
}

static __attribute__((noinline, target("sse4.1"))) void fdct4x4_sse41(
    const uint8_t *sp, int32_t ss, const uint8_t *rp, int32_t rs, int32_t *op) {
  __m128i z = _mm_setzero_si128();
  __m128i rows[4];
  for (int r = 0; r < 4; r++) {
    __m128i s = _mm_cvtepu8_epi32(_mm_cvtsi32_si128((int32_t)rd_u32_le(sp + r * ss)));
    __m128i rf = _mm_cvtepu8_epi32(_mm_cvtsi32_si128((int32_t)rd_u32_le(rp + r * rs)));
    rows[r] = _mm_sub_epi32(s, rf);
  }
  _MM_TRANSPOSE4_PS(*( __m128 *)&rows[0], *( __m128 *)&rows[1], *( __m128 *)&rows[2], *( __m128 *)&rows[3]);
  __m128i a0 = _mm_add_epi32(rows[0], rows[3]), a1 = _mm_add_epi32(rows[1], rows[2]);
  __m128i a2 = _mm_sub_epi32(rows[1], rows[2]), a3 = _mm_sub_epi32(rows[0], rows[3]);
  __m128i c2217 = _mm_set1_epi32(2217), c5352 = _mm_set1_epi32(5352);
  __m128i m0 = _mm_slli_epi32(_mm_add_epi32(a0, a1), 3);
  __m128i m1 = _mm_srai_epi32(_mm_add_epi32(_mm_add_epi32(_mm_mullo_epi32(a2, c2217), _mm_mullo_epi32(a3, c5352)), _mm_set1_epi32(1812)), 9);
  __m128i m2 = _mm_slli_epi32(_mm_sub_epi32(a0, a1), 3);
  __m128i m3 = _mm_srai_epi32(_mm_add_epi32(_mm_sub_epi32(_mm_mullo_epi32(a3, c2217), _mm_mullo_epi32(a2, c5352)), _mm_set1_epi32(937)), 9);
  _MM_TRANSPOSE4_PS(*( __m128 *)&m0, *( __m128 *)&m1, *( __m128 *)&m2, *( __m128 *)&m3);
  a0 = _mm_add_epi32(m0, m3); a1 = _mm_add_epi32(m1, m2);
  a2 = _mm_sub_epi32(m1, m2); a3 = _mm_sub_epi32(m0, m3);
  __m128i nz = _mm_sub_epi32(z, _mm_xor_si128(_mm_cmpeq_epi32(a3, z), _mm_set1_epi32(-1)));
  _mm_storeu_si128((__m128i *)(op + 0), _mm_srai_epi32(_mm_add_epi32(_mm_add_epi32(a0, a1), _mm_set1_epi32(7)), 4));
  _mm_storeu_si128((__m128i *)(op + 4), _mm_add_epi32(_mm_srai_epi32(_mm_add_epi32(_mm_add_epi32(_mm_mullo_epi32(a2, c2217), _mm_mullo_epi32(a3, c5352)), _mm_set1_epi32(12000)), 16), nz));
  _mm_storeu_si128((__m128i *)(op + 8), _mm_srai_epi32(_mm_add_epi32(_mm_sub_epi32(a0, a1), _mm_set1_epi32(7)), 4));
  _mm_storeu_si128((__m128i *)(op + 12), _mm_srai_epi32(_mm_add_epi32(_mm_sub_epi32(_mm_mullo_epi32(a3, c2217), _mm_mullo_epi32(a2, c5352)), _mm_set1_epi32(51000)), 16));
}

static __attribute__((noinline, target("sse4.1"))) void idct4x4_add_sse41(
    const int32_t *cp, uint8_t *p, int32_t stride) {
  __m128i r0 = _mm_loadu_si128((const __m128i *)(cp + 0));
  __m128i r1 = _mm_loadu_si128((const __m128i *)(cp + 4));
  __m128i r2 = _mm_loadu_si128((const __m128i *)(cp + 8));
  __m128i r3 = _mm_loadu_si128((const __m128i *)(cp + 12));
  __m128i c35468 = _mm_set1_epi32(35468), c20091 = _mm_set1_epi32(20091);
  __m128i a = _mm_add_epi32(r0, r2), b = _mm_sub_epi32(r0, r2);
  __m128i cc = _mm_sub_epi32(_mm_srai_epi32(_mm_mullo_epi32(r1, c35468), 16),
                             _mm_add_epi32(r3, _mm_srai_epi32(_mm_mullo_epi32(r3, c20091), 16)));
  __m128i d = _mm_add_epi32(_mm_add_epi32(r1, _mm_srai_epi32(_mm_mullo_epi32(r1, c20091), 16)),
                            _mm_srai_epi32(_mm_mullo_epi32(r3, c35468), 16));
  __m128i m0 = _mm_add_epi32(a, d), m1 = _mm_add_epi32(b, cc);
  __m128i m2 = _mm_sub_epi32(b, cc), m3 = _mm_sub_epi32(a, d);
  _MM_TRANSPOSE4_PS(*( __m128 *)&m0, *( __m128 *)&m1, *( __m128 *)&m2, *( __m128 *)&m3);
  a = _mm_add_epi32(m0, m2); b = _mm_sub_epi32(m0, m2);
  cc = _mm_sub_epi32(_mm_srai_epi32(_mm_mullo_epi32(m1, c35468), 16),
                     _mm_add_epi32(m3, _mm_srai_epi32(_mm_mullo_epi32(m3, c20091), 16)));
  d = _mm_add_epi32(_mm_add_epi32(m1, _mm_srai_epi32(_mm_mullo_epi32(m1, c20091), 16)),
                    _mm_srai_epi32(_mm_mullo_epi32(m3, c35468), 16));
  __m128i c4 = _mm_set1_epi32(4);
  __m128i o0 = _mm_srai_epi32(_mm_add_epi32(_mm_add_epi32(a, d), c4), 3);
  __m128i o1 = _mm_srai_epi32(_mm_add_epi32(_mm_add_epi32(b, cc), c4), 3);
  __m128i o2 = _mm_srai_epi32(_mm_add_epi32(_mm_sub_epi32(b, cc), c4), 3);
  __m128i o3 = _mm_srai_epi32(_mm_add_epi32(_mm_sub_epi32(a, d), c4), 3);
  _MM_TRANSPOSE4_PS(*( __m128 *)&o0, *( __m128 *)&o1, *( __m128 *)&o2, *( __m128 *)&o3);
  __m128i *ov[4] = { &o0, &o1, &o2, &o3 };
  for (int r = 0; r < 4; r++) {
    __m128i dst32 = _mm_cvtepu8_epi32(_mm_cvtsi32_si128((int32_t)rd_u32_le(p)));
    __m128i sum32 = _mm_add_epi32(dst32, *ov[r]);
    __m128i u8 = _mm_packus_epi16(_mm_packs_epi32(sum32, sum32), _mm_setzero_si128());
    uint32_t w = (uint32_t)_mm_cvtsi128_si32(u8);
    memcpy(p, &w, 4);
    p += stride;
  }
}
#endif

int32_t webp_quantize_block_c(
    const int32_t *in_c, int32_t in_off,
    int32_t iq_dc, int32_t iq_ac, int32_t bias_dc, int32_t bias_ac,
    int32_t q_dc, int32_t q_ac, const int32_t *sharpen,
    int32_t *out_q, int32_t q_off, int32_t *out_dq, int32_t dq_off) {
  const int32_t *in = in_c + in_off;
  int32_t *oq = out_q + q_off;
  int32_t *odq = out_dq + dq_off;
#if defined(__aarch64__)
  int32x4_t viq_ac = vdupq_n_s32(iq_ac);
  int32x4_t viq0 = vsetq_lane_s32(iq_dc, viq_ac, 0);
  int32x4_t vb_ac = vdupq_n_s32(bias_ac);
  int32x4_t vb0 = vsetq_lane_s32(bias_dc, vb_ac, 0);
  int32x4_t vq_ac = vdupq_n_s32(q_ac);
  int32x4_t vq0 = vsetq_lane_s32(q_dc, vq_ac, 0);
  int32x4_t v2047 = vdupq_n_s32(2047);

  int32x4_t c0 = vld1q_s32(in + 0),  c1 = vld1q_s32(in + 4);
  int32x4_t c2 = vld1q_s32(in + 8),  c3 = vld1q_s32(in + 12);
  int32x4_t s0 = vld1q_s32(sharpen + 0), s1 = vld1q_s32(sharpen + 4);
  int32x4_t s2 = vld1q_s32(sharpen + 8), s3 = vld1q_s32(sharpen + 12);

  int32x4_t neg0 = vshrq_n_s32(c0, 31), neg1 = vshrq_n_s32(c1, 31);
  int32x4_t neg2 = vshrq_n_s32(c2, 31), neg3 = vshrq_n_s32(c3, 31);
  int32x4_t abs0 = vaddq_s32(vabsq_s32(c0), s0), abs1 = vaddq_s32(vabsq_s32(c1), s1);
  int32x4_t abs2 = vaddq_s32(vabsq_s32(c2), s2), abs3 = vaddq_s32(vabsq_s32(c3), s3);

  int32x4_t l0 = vminq_s32(vshrq_n_s32(vmlaq_s32(vb0, abs0, viq0), 17), v2047);
  int32x4_t l1 = vminq_s32(vshrq_n_s32(vmlaq_s32(vb_ac, abs1, viq_ac), 17), v2047);
  int32x4_t l2 = vminq_s32(vshrq_n_s32(vmlaq_s32(vb_ac, abs2, viq_ac), 17), v2047);
  int32x4_t l3 = vminq_s32(vshrq_n_s32(vmlaq_s32(vb_ac, abs3, viq_ac), 17), v2047);
  int32x4_t zchk = vorrq_s32(vorrq_s32(l0, l1), vorrq_s32(l2, l3));
  if (vmaxvq_u32(vreinterpretq_u32_s32(zchk)) == 0) {
    memset(oq, 0, 64);
    memset(odq, 0, 64);
    return 0;
  }
  int32x4_t sl0 = vsubq_s32(veorq_s32(l0, neg0), neg0);
  int32x4_t sl1 = vsubq_s32(veorq_s32(l1, neg1), neg1);
  int32x4_t sl2 = vsubq_s32(veorq_s32(l2, neg2), neg2);
  int32x4_t sl3 = vsubq_s32(veorq_s32(l3, neg3), neg3);
  vst1q_s32(odq + 0, vmulq_s32(sl0, vq0));
  vst1q_s32(odq + 4, vmulq_s32(sl1, vq_ac));
  vst1q_s32(odq + 8, vmulq_s32(sl2, vq_ac));
  vst1q_s32(odq + 12, vmulq_s32(sl3, vq_ac));
  int32_t tmp[16];
  vst1q_s32(tmp + 0, sl0); vst1q_s32(tmp + 4, sl1);
  vst1q_s32(tmp + 8, sl2); vst1q_s32(tmp + 12, sl3);
  int32_t nz_mask = 0;
  for (int z = 0; z < 16; z++) {
    int32_t v = tmp[k_zigzag[z]];
    oq[z] = v;
    if (v != 0) nz_mask |= (1 << z);
  }
  return nz_mask ? (32 - __builtin_clz((uint32_t)nz_mask)) : 0;
#else
#if defined(__x86_64__)
  if (webp_x86_caps() & 2) {
    return quantize_block_avx2(in, iq_dc, iq_ac, bias_dc, bias_ac, q_dc, q_ac, sharpen, oq, odq);
  }
#endif
  int32_t nz_mask = 0;
  int32_t c0 = in[0];
  int32_t neg0 = c0 >> 31;
  int32_t abs0 = (c0 ^ neg0) - neg0 + sharpen[0];
  int32_t raw0 = (abs0 * iq_dc + bias_dc) >> 17;
  int32_t level0 = raw0 > 2047 ? 2047 : raw0;
  if (level0 > 0) nz_mask |= 1;
  int32_t sl0 = (level0 ^ neg0) - neg0;
  oq[0] = sl0;
  odq[0] = sl0 * q_dc;

  for (int z = 1; z < 16; z++) {
    int32_t pos = k_zigzag[z];
    int32_t c = in[pos];
    int32_t neg = c >> 31;
    int32_t abs_c = (c ^ neg) - neg + sharpen[pos];
    int32_t raw = (abs_c * iq_ac + bias_ac) >> 17;
    int32_t level = raw > 2047 ? 2047 : raw;
    if (level > 0) nz_mask |= (1 << z);
    int32_t sl = (level ^ neg) - neg;
    oq[z] = sl;
    odq[pos] = sl * q_ac;
  }
  return nz_mask ? (32 - __builtin_clz((uint32_t)nz_mask)) : 0;
#endif
}

void webp_fdct4x4_c(
    const uint8_t *src, int32_t src_off, int32_t src_stride,
    const uint8_t *ref_buf, int32_t ref_off, int32_t ref_stride,
    int32_t *out, int32_t out_off) {
  const uint8_t *sp = src + src_off;
  const uint8_t *rp = ref_buf + ref_off;
  int32_t *op = out + out_off;
#if defined(__aarch64__)
  int32x4_t rows[4];
  for (int r = 0; r < 4; r++) {
    uint16x8_t s16 = vmovl_u8(vreinterpret_u8_u32(vdup_n_u32(rd_u32_le(sp + r * src_stride))));
    uint16x8_t r16 = vmovl_u8(vreinterpret_u8_u32(vdup_n_u32(rd_u32_le(rp + r * ref_stride))));
    int16x4_t d16 = vsub_s16(vreinterpret_s16_u16(vget_low_u16(s16)),
                             vreinterpret_s16_u16(vget_low_u16(r16)));
    rows[r] = vmovl_s16(d16);
  }
  neon_transpose_4x4_s32(&rows[0], &rows[1], &rows[2], &rows[3]);
  int32x4_t a0 = vaddq_s32(rows[0], rows[3]), a1 = vaddq_s32(rows[1], rows[2]);
  int32x4_t a2 = vsubq_s32(rows[1], rows[2]), a3 = vsubq_s32(rows[0], rows[3]);
  int32x4_t m0 = vshlq_n_s32(vaddq_s32(a0, a1), 3);
  int32x4_t m1 = vshrq_n_s32(vaddq_s32(vmlaq_n_s32(vmulq_n_s32(a2, 2217), a3, 5352), vdupq_n_s32(1812)), 9);
  int32x4_t m2 = vshlq_n_s32(vsubq_s32(a0, a1), 3);
  int32x4_t m3 = vshrq_n_s32(vaddq_s32(vmlsq_n_s32(vmulq_n_s32(a3, 2217), a2, 5352), vdupq_n_s32(937)), 9);
  neon_transpose_4x4_s32(&m0, &m1, &m2, &m3);
  a0 = vaddq_s32(m0, m3); a1 = vaddq_s32(m1, m2);
  a2 = vsubq_s32(m1, m2); a3 = vsubq_s32(m0, m3);
  int32x4_t nz = vreinterpretq_s32_u32(vshrq_n_u32(vtstq_s32(a3, a3), 31));
  vst1q_s32(op + 0,  vshrq_n_s32(vaddq_s32(vaddq_s32(a0, a1), vdupq_n_s32(7)), 4));
  vst1q_s32(op + 4,  vaddq_s32(vshrq_n_s32(vaddq_s32(vmlaq_n_s32(vmulq_n_s32(a2, 2217), a3, 5352), vdupq_n_s32(12000)), 16), nz));
  vst1q_s32(op + 8,  vshrq_n_s32(vaddq_s32(vsubq_s32(a0, a1), vdupq_n_s32(7)), 4));
  vst1q_s32(op + 12, vshrq_n_s32(vaddq_s32(vmlsq_n_s32(vmulq_n_s32(a3, 2217), a2, 5352), vdupq_n_s32(51000)), 16));
  return;
#elif defined(__x86_64__)
  if (webp_x86_caps() & 1) { fdct4x4_sse41(sp, src_stride, rp, ref_stride, op); return; }
#endif
  int32_t m[16];
  for (int r = 0; r < 4; r++) {
    int32_t d0 = (int32_t)sp[0] - (int32_t)rp[0];
    int32_t d1 = (int32_t)sp[1] - (int32_t)rp[1];
    int32_t d2 = (int32_t)sp[2] - (int32_t)rp[2];
    int32_t d3 = (int32_t)sp[3] - (int32_t)rp[3];
    int32_t a0 = d0 + d3, a1 = d1 + d2, a2 = d1 - d2, a3 = d0 - d3;
    m[r * 4 + 0] = (a0 + a1) * 8;
    m[r * 4 + 1] = (a2 * 2217 + a3 * 5352 + 1812) >> 9;
    m[r * 4 + 2] = (a0 - a1) * 8;
    m[r * 4 + 3] = (a3 * 2217 - a2 * 5352 + 937) >> 9;
    sp += src_stride;
    rp += ref_stride;
  }
  for (int c = 0; c < 4; c++) {
    int32_t m0 = m[0 + c], m4 = m[4 + c], m8 = m[8 + c], m12 = m[12 + c];
    int32_t a0 = m0 + m12, a1 = m4 + m8, a2 = m4 - m8, a3 = m0 - m12;
    int32_t nz = a3 != 0 ? 1 : 0;
    op[c] = (a0 + a1 + 7) >> 4;
    op[c + 4] = ((a2 * 2217 + a3 * 5352 + 12000) >> 16) + nz;
    op[c + 8] = (a0 - a1 + 7) >> 4;
    op[c + 12] = (a3 * 2217 - a2 * 5352 + 51000) >> 16;
  }
}

#if defined(__x86_64__)
static __attribute__((noinline, target("sse4.1"))) void idct4x4_dc_add_sse41(
    int16_t dc_val, uint8_t *p, int32_t stride) {
  __m128i vdc = _mm_set1_epi16(dc_val);
  __m128i z = _mm_setzero_si128();
  for (int r = 0; r < 4; r++) {
    __m128i u = _mm_cvtepu8_epi16(_mm_cvtsi32_si128((int32_t)rd_u32_le(p)));
    uint32_t w = (uint32_t)_mm_cvtsi128_si32(_mm_packus_epi16(_mm_add_epi16(u, vdc), z));
    memcpy(p, &w, 4);
    p += stride;
  }
}
#endif

void webp_idct4x4_dc_add_c(int32_t dc, uint8_t *dst, int32_t off, int32_t stride) {
  int32_t dc_val = (dc + 4) >> 3;
  int32_t dc_clamped = dc_val < -255 ? -255 : (dc_val > 255 ? 255 : dc_val);
  uint8_t *p = dst + off;
#if defined(__aarch64__)
  int16x8_t vdc = vdupq_n_s16((int16_t)dc_clamped);
  for (int r = 0; r < 4; r++) {
    uint8x8_t u = vreinterpret_u8_u32(vdup_n_u32(rd_u32_le(p)));
    int16x8_t s = vaddq_s16(vreinterpretq_s16_u16(vmovl_u8(u)), vdc);
    uint32_t res = vget_lane_u32(vreinterpret_u32_u8(vqmovun_s16(s)), 0);
    memcpy(p, &res, 4);
    p += stride;
  }
#elif defined(__x86_64__)
  if (webp_x86_caps() & 1) { idct4x4_dc_add_sse41((int16_t)dc_clamped, p, stride); return; }
  for (int r = 0; r < 4; r++) {
    p[0] = clamp_u8_i(p[0] + dc_clamped);
    p[1] = clamp_u8_i(p[1] + dc_clamped);
    p[2] = clamp_u8_i(p[2] + dc_clamped);
    p[3] = clamp_u8_i(p[3] + dc_clamped);
    p += stride;
  }
#else
  for (int r = 0; r < 4; r++) {
    p[0] = clamp_u8_i(p[0] + dc_clamped);
    p[1] = clamp_u8_i(p[1] + dc_clamped);
    p[2] = clamp_u8_i(p[2] + dc_clamped);
    p[3] = clamp_u8_i(p[3] + dc_clamped);
    p += stride;
  }
#endif
}

void webp_idct4x4_add_c(
    const int32_t *coeffs, int32_t c_off, uint8_t *dst, int32_t dst_off, int32_t stride) {
  const int32_t *cp = coeffs + c_off;
  uint8_t *p = dst + dst_off;
#if defined(__aarch64__)
  int32x4_t p0 = vld1q_s32(cp + 0), p1 = vld1q_s32(cp + 4);
  int32x4_t p2 = vld1q_s32(cp + 8), p3 = vld1q_s32(cp + 12);
  int32x4_t a = vaddq_s32(p0, p2), b = vsubq_s32(p0, p2);
  int32x4_t cc = vsubq_s32(vshrq_n_s32(vmulq_n_s32(p1, 35468), 16),
                           vaddq_s32(p3, vshrq_n_s32(vmulq_n_s32(p3, 20091), 16)));
  int32x4_t d = vaddq_s32(vaddq_s32(p1, vshrq_n_s32(vmulq_n_s32(p1, 20091), 16)),
                          vshrq_n_s32(vmulq_n_s32(p3, 35468), 16));
  int32x4_t m0 = vaddq_s32(a, d), m1 = vaddq_s32(b, cc);
  int32x4_t m2 = vsubq_s32(b, cc), m3 = vsubq_s32(a, d);
  neon_transpose_4x4_s32(&m0, &m1, &m2, &m3);
  a = vaddq_s32(m0, m2); b = vsubq_s32(m0, m2);
  cc = vsubq_s32(vshrq_n_s32(vmulq_n_s32(m1, 35468), 16),
                 vaddq_s32(m3, vshrq_n_s32(vmulq_n_s32(m3, 20091), 16)));
  d = vaddq_s32(vaddq_s32(m1, vshrq_n_s32(vmulq_n_s32(m1, 20091), 16)),
                vshrq_n_s32(vmulq_n_s32(m3, 35468), 16));
  int32x4_t c4 = vdupq_n_s32(4);
  int32x4_t o0 = vshrq_n_s32(vaddq_s32(vaddq_s32(a, d), c4), 3);
  int32x4_t o1 = vshrq_n_s32(vaddq_s32(vaddq_s32(b, cc), c4), 3);
  int32x4_t o2 = vshrq_n_s32(vaddq_s32(vsubq_s32(b, cc), c4), 3);
  int32x4_t o3 = vshrq_n_s32(vaddq_s32(vsubq_s32(a, d), c4), 3);
  neon_transpose_4x4_s32(&o0, &o1, &o2, &o3);
  int32x4_t *ov[4] = { &o0, &o1, &o2, &o3 };
  for (int r = 0; r < 4; r++) {
    uint16x4_t dst16 = vget_low_u16(vmovl_u8(vreinterpret_u8_u32(vdup_n_u32(rd_u32_le(p)))));
    int16x4_t sum16 = vqadd_s16(vreinterpret_s16_u16(dst16), vqmovn_s32(*ov[r]));
    uint32_t w = vget_lane_u32(vreinterpret_u32_u8(vqmovun_s16(vcombine_s16(sum16, sum16))), 0);
    memcpy(p, &w, 4);
    p += stride;
  }
  return;
#elif defined(__x86_64__)
  if (webp_x86_caps() & 1) { idct4x4_add_sse41(cp, p, stride); return; }
#endif
  int32_t tmp[16];
  for (int c = 0; c < 4; c++) {
    int32_t p0 = cp[c], p1 = cp[c + 4], p2 = cp[c + 8], p3 = cp[c + 12];
    int32_t a = p0 + p2, b = p0 - p2;
    int32_t cc = ((p1 * 35468) >> 16) - (p3 + ((p3 * 20091) >> 16));
    int32_t d = p1 + ((p1 * 20091) >> 16) + ((p3 * 35468) >> 16);
    tmp[0 + c] = a + d;
    tmp[4 + c] = b + cc;
    tmp[8 + c] = b - cc;
    tmp[12 + c] = a - d;
  }
  for (int r = 0; r < 4; r++) {
    int32_t m0 = tmp[r * 4 + 0], m1 = tmp[r * 4 + 1], m2 = tmp[r * 4 + 2], m3 = tmp[r * 4 + 3];
    int32_t a = m0 + m2, b = m0 - m2;
    int32_t cc = ((m1 * 35468) >> 16) - (m3 + ((m3 * 20091) >> 16));
    int32_t d = m1 + ((m1 * 20091) >> 16) + ((m3 * 35468) >> 16);
    p[0] = clamp_u8_i(p[0] + ((a + d + 4) >> 3));
    p[1] = clamp_u8_i(p[1] + ((b + cc + 4) >> 3));
    p[2] = clamp_u8_i(p[2] + ((b - cc + 4) >> 3));
    p[3] = clamp_u8_i(p[3] + ((a - d + 4) >> 3));
    p += stride;
  }
}

/* =========================== VP8 Coeffs BoolDecoder =========================== */

static const int32_t k_prob_dct_cat3[3] = { 173, 148, 140 };
static const int32_t k_prob_dct_cat4[4] = { 176, 155, 140, 135 };
static const int32_t k_prob_dct_cat5[5] = { 180, 157, 141, 134, 130 };
static const int32_t k_prob_dct_cat6[11] = { 254, 254, 243, 230, 196, 177, 153, 140, 133, 130, 129 };

static inline void vp8_bool_refill(
    const uint8_t *data, int32_t end,
    int32_t *pos_p, int32_t *bits_p, int32_t *eof_p, uint64_t *val_p) {
  int32_t pos = *pos_p;
  int32_t bits = *bits_p;
  int32_t rem = end - pos;
  if (rem >= 4) {
    uint64_t w = (uint64_t)rd_u32_be(data + pos);
    *val_p |= (w << (24 - bits));
    *pos_p = pos + 4;
    *bits_p = bits + 32;
  } else if (rem > 0) {
    *val_p |= ((uint64_t)data[pos] << (48 - bits));
    *pos_p = pos + 1;
    *bits_p = bits + 8;
  } else if (!*eof_p) {
    *bits_p = bits + 8;
    *eof_p = 1;
  } else {
    *bits_p = 0;
  }
}

static inline int32_t vp8_bool_read_bit(
    const uint8_t *data, int32_t end,
    int32_t *pos_p, int32_t *range_p, int32_t *bits_p, int32_t *eof_p, uint64_t *val_p,
    int32_t prob) {
  if (*bits_p < 0) vp8_bool_refill(data, end, pos_p, bits_p, eof_p, val_p);
  int32_t range = *range_p;
  int32_t split = (range * prob) >> 8;
  uint64_t bigsplit = (uint64_t)(split + 1) << 56;
  uint64_t val = *val_p;
  if (val >= bigsplit) {
    int32_t r = range - split;
    val -= bigsplit;
    if (r < 128) {
      int32_t shift = __builtin_clz((uint32_t)r) - 24;
      val <<= shift;
      *bits_p -= shift;
      *range_p = (r << shift) - 1;
    } else {
      *range_p = r - 1;
    }
    *val_p = val;
    return 1;
  } else {
    int32_t r = split + 1;
    if (r < 128) {
      int32_t shift = __builtin_clz((uint32_t)r) - 24;
      *val_p = val << shift;
      *bits_p -= shift;
      *range_p = (r << shift) - 1;
    } else {
      *range_p = split;
    }
    return 0;
  }
}

static int32_t vp8_read_large_coeff_c(
    const uint8_t *data, int32_t end,
    int32_t *pos_p, int32_t *range_p, int32_t *bits_p, int32_t *eof_p, uint64_t *val_p,
    const int32_t *probs, int32_t p_off) {
  if (vp8_bool_read_bit(data, end, pos_p, range_p, bits_p, eof_p, val_p, probs[p_off + 6]) == 0) {
    if (vp8_bool_read_bit(data, end, pos_p, range_p, bits_p, eof_p, val_p, probs[p_off + 7]) == 0) {
      return 5 + vp8_bool_read_bit(data, end, pos_p, range_p, bits_p, eof_p, val_p, 159);
    } else {
      int32_t a = vp8_bool_read_bit(data, end, pos_p, range_p, bits_p, eof_p, val_p, 165);
      int32_t b = vp8_bool_read_bit(data, end, pos_p, range_p, bits_p, eof_p, val_p, 145);
      return 7 + 2 * a + b;
    }
  } else {
    int32_t b1 = vp8_bool_read_bit(data, end, pos_p, range_p, bits_p, eof_p, val_p, probs[p_off + 8]);
    int32_t b0 = vp8_bool_read_bit(data, end, pos_p, range_p, bits_p, eof_p, val_p, probs[p_off + 9 + b1]);
    int32_t cat = (b1 << 1) | b0;
    int32_t extra = 0;
    if (cat == 0) {
      for (int i = 0; i < 3; i++)
        extra = (extra << 1) | vp8_bool_read_bit(data, end, pos_p, range_p, bits_p, eof_p, val_p, k_prob_dct_cat3[i]);
    } else if (cat == 1) {
      for (int i = 0; i < 4; i++)
        extra = (extra << 1) | vp8_bool_read_bit(data, end, pos_p, range_p, bits_p, eof_p, val_p, k_prob_dct_cat4[i]);
    } else if (cat == 2) {
      for (int i = 0; i < 5; i++)
        extra = (extra << 1) | vp8_bool_read_bit(data, end, pos_p, range_p, bits_p, eof_p, val_p, k_prob_dct_cat5[i]);
    } else {
      for (int i = 0; i < 11; i++)
        extra = (extra << 1) | vp8_bool_read_bit(data, end, pos_p, range_p, bits_p, eof_p, val_p, k_prob_dct_cat6[i]);
    }
    return 3 + (8 << cat) + extra;
  }
}

int32_t webp_vp8_read_coeffs_c(
    const uint8_t *data, int32_t end,
    int32_t *st_i32, uint64_t *st_u64,
    const int32_t *probs, int32_t plane_base,
    int32_t first, int32_t complexity,
    int32_t dq_dc, int32_t dq_ac,
    int32_t *out, int32_t out_off) {
  int32_t pos = st_i32[0];
  int32_t range = st_i32[1];
  int32_t bits = st_i32[2];
  int32_t eof = st_i32[3];
  uint64_t value = st_u64[0];
  int32_t n = first;
  int32_t p_off = plane_base + (n * 3 + complexity) * 11;
  int32_t ret = 16;

  while (n < 16) {
    if (bits < 0) vp8_bool_refill(data, end, &pos, &bits, &eof, &value);
    int32_t split0 = (range * probs[p_off]) >> 8;
    uint64_t big0 = (uint64_t)(split0 + 1) << 56;
    if (value < big0) {
      int32_t r = split0 + 1;
      if (r < 128) {
        int32_t shift = __builtin_clz((uint32_t)r) - 24;
        value <<= shift;
        bits -= shift;
        range = (r << shift) - 1;
      } else {
        range = split0;
      }
      ret = n;
      break;
    }
    int32_t r0 = range - split0;
    value -= big0;
    if (r0 < 128) {
      int32_t sh0 = __builtin_clz((uint32_t)r0) - 24;
      value <<= sh0;
      bits -= sh0;
      range = (r0 << sh0) - 1;
    } else {
      range = r0 - 1;
    }
    int32_t hit_end = 0;
    for (;;) {
      if (bits < 0) vp8_bool_refill(data, end, &pos, &bits, &eof, &value);
      int32_t split1 = (range * probs[p_off + 1]) >> 8;
      uint64_t big1 = (uint64_t)(split1 + 1) << 56;
      if (value >= big1) {
        int32_t r1 = range - split1;
        value -= big1;
        if (r1 < 128) {
          int32_t sh1 = __builtin_clz((uint32_t)r1) - 24;
          value <<= sh1;
          bits -= sh1;
          range = (r1 << sh1) - 1;
        } else {
          range = r1 - 1;
        }
        break;
      }
      int32_t r1 = split1 + 1;
      if (r1 < 128) {
        int32_t sh1 = __builtin_clz((uint32_t)r1) - 24;
        value <<= sh1;
        bits -= sh1;
        range = (r1 << sh1) - 1;
      } else {
        range = split1;
      }
      n += 1;
      if (n >= 16) {
        hit_end = 1;
        break;
      }
      p_off = plane_base + n * 33;
    }
    if (hit_end) break;

    if (bits < 0) vp8_bool_refill(data, end, &pos, &bits, &eof, &value);
    int32_t split2 = (range * probs[p_off + 2]) >> 8;
    uint64_t big2 = (uint64_t)(split2 + 1) << 56;
    int32_t v;
    if (value < big2) {
      int32_t r2 = split2 + 1;
      if (r2 < 128) {
        int32_t sh2 = __builtin_clz((uint32_t)r2) - 24;
        value <<= sh2;
        bits -= sh2;
        range = (r2 << sh2) - 1;
      } else {
        range = split2;
      }
      v = 1;
    } else {
      int32_t r2 = range - split2;
      value -= big2;
      if (r2 < 128) {
        int32_t sh2 = __builtin_clz((uint32_t)r2) - 24;
        value <<= sh2;
        bits -= sh2;
        range = (r2 << sh2) - 1;
      } else {
        range = r2 - 1;
      }
      if (bits < 0) vp8_bool_refill(data, end, &pos, &bits, &eof, &value);
      int32_t split3 = (range * probs[p_off + 3]) >> 8;
      uint64_t big3 = (uint64_t)(split3 + 1) << 56;
      if (value < big3) {
        int32_t r3 = split3 + 1;
        if (r3 < 128) {
          int32_t sh3 = __builtin_clz((uint32_t)r3) - 24;
          value <<= sh3;
          bits -= sh3;
          range = (r3 << sh3) - 1;
        } else {
          range = split3;
        }
        if (bits < 0) vp8_bool_refill(data, end, &pos, &bits, &eof, &value);
        int32_t split4 = (range * probs[p_off + 4]) >> 8;
        uint64_t big4 = (uint64_t)(split4 + 1) << 56;
        if (value < big4) {
          int32_t r4 = split4 + 1;
          if (r4 < 128) {
            int32_t sh4 = __builtin_clz((uint32_t)r4) - 24;
            value <<= sh4;
            bits -= sh4;
            range = (r4 << sh4) - 1;
          } else {
            range = split4;
          }
          v = 2;
        } else {
          int32_t r4 = range - split4;
          value -= big4;
          if (r4 < 128) {
            int32_t sh4 = __builtin_clz((uint32_t)r4) - 24;
            value <<= sh4;
            bits -= sh4;
            range = (r4 << sh4) - 1;
          } else {
            range = r4 - 1;
          }
          if (bits < 0) vp8_bool_refill(data, end, &pos, &bits, &eof, &value);
          int32_t split5 = (range * probs[p_off + 5]) >> 8;
          uint64_t big5 = (uint64_t)(split5 + 1) << 56;
          if (value >= big5) {
            int32_t r5 = range - split5;
            value -= big5;
            if (r5 < 128) {
              int32_t sh5 = __builtin_clz((uint32_t)r5) - 24;
              value <<= sh5;
              bits -= sh5;
              range = (r5 << sh5) - 1;
            } else {
              range = r5 - 1;
            }
            v = 4;
          } else {
            int32_t r5 = split5 + 1;
            if (r5 < 128) {
              int32_t sh5 = __builtin_clz((uint32_t)r5) - 24;
              value <<= sh5;
              bits -= sh5;
              range = (r5 << sh5) - 1;
            } else {
              range = split5;
            }
            v = 3;
          }
        }
      } else {
        int32_t r3 = range - split3;
        value -= big3;
        if (r3 < 128) {
          int32_t sh3 = __builtin_clz((uint32_t)r3) - 24;
          value <<= sh3;
          bits -= sh3;
          range = (r3 << sh3) - 1;
        } else {
          range = r3 - 1;
        }
        v = vp8_read_large_coeff_c(
            data, end, &pos, &range, &bits, &eof, &value, probs, p_off);
      }
    }
    int32_t next_ctx = (v == 1) ? 1 : 2;
    int32_t dq = (n == 0) ? dq_dc : dq_ac;
    if (bits < 0) vp8_bool_refill(data, end, &pos, &bits, &eof, &value);
    int32_t s_split = range >> 1;
    uint64_t s_big = (uint64_t)(s_split + 1) << 56;
    int32_t signed_v = v * dq;
    if (value >= s_big) {
      int32_t s_r = range - s_split;
      value = (value - s_big) << 1;
      bits -= 1;
      range = (s_r << 1) - 1;
      signed_v = -signed_v;
    } else {
      int32_t s_r = s_split + 1;
      if (s_r < 128) {
        value <<= 1;
        bits -= 1;
        range = (s_r << 1) - 1;
      } else {
        range = 127;
      }
    }
    out[out_off + k_zigzag[n]] = signed_v;
    n += 1;
    if (n < 16) p_off = plane_base + (n * 3 + next_ctx) * 11;
  }

  st_i32[0] = pos;
  st_i32[1] = range;
  st_i32[2] = bits;
  st_i32[3] = eof;
  st_u64[0] = value;
  return ret;
}

/* =========================== VP8L Pixel & Predictor Helpers =========================== */

static inline uint32_t vp8l_add_px(uint32_t a, uint32_t b) {
  uint32_t lo = ((a & 0x00ff00ffu) + (b & 0x00ff00ffu)) & 0x00ff00ffu;
  uint32_t hi = (((a >> 8) & 0x00ff00ffu) + ((b >> 8) & 0x00ff00ffu)) & 0x00ff00ffu;
  return lo | (hi << 8);
}

static inline uint32_t vp8l_sub_px(uint32_t a, uint32_t b) {
  uint32_t lo = (0x01000100u + (a & 0x00ff00ffu) - (b & 0x00ff00ffu)) & 0x00ff00ffu;
  uint32_t hi = (0x01000100u + ((a >> 8) & 0x00ff00ffu) - ((b >> 8) & 0x00ff00ffu)) & 0x00ff00ffu;
  return lo | (hi << 8);
}

static inline uint32_t vp8l_avg2(uint32_t a, uint32_t b) {
  return (((a ^ b) & 0xfefefefeu) >> 1) + (a & b);
}

static inline uint32_t vp8l_clamp_u8_u(int32_t v) {
  int32_t nn = v & ~(v >> 31);
  return (uint32_t)((nn | ((255 - nn) >> 31)) & 0xff);
}

static inline uint32_t vp8l_clamp_add_sub_full_c(uint32_t a, uint32_t b, uint32_t c) {
  uint32_t ao = vp8l_clamp_u8_u((int32_t)(a >> 24) + (int32_t)(b >> 24) - (int32_t)(c >> 24));
  uint32_t ro = vp8l_clamp_u8_u((int32_t)((a >> 16) & 0xffu) + (int32_t)((b >> 16) & 0xffu) - (int32_t)((c >> 16) & 0xffu));
  uint32_t go = vp8l_clamp_u8_u((int32_t)((a >> 8) & 0xffu) + (int32_t)((b >> 8) & 0xffu) - (int32_t)((c >> 8) & 0xffu));
  uint32_t bo = vp8l_clamp_u8_u((int32_t)(a & 0xffu) + (int32_t)(b & 0xffu) - (int32_t)(c & 0xffu));
  return (ao << 24) | (ro << 16) | (go << 8) | bo;
}

static inline uint32_t vp8l_clamp_add_sub_half_c(uint32_t a, uint32_t b) {
  int32_t a0 = (int32_t)(a >> 24), r0 = (int32_t)((a >> 16) & 0xffu),
          g0 = (int32_t)((a >> 8) & 0xffu), b0 = (int32_t)(a & 0xffu);
  int32_t a1 = (int32_t)(b >> 24), r1 = (int32_t)((b >> 16) & 0xffu),
          g1 = (int32_t)((b >> 8) & 0xffu), b1 = (int32_t)(b & 0xffu);
  uint32_t ao = clamp_u8_i(a0 + (a0 - a1) / 2);
  uint32_t ro = clamp_u8_i(r0 + (r0 - r1) / 2);
  uint32_t go = clamp_u8_i(g0 + (g0 - g1) / 2);
  uint32_t bo = clamp_u8_i(b0 + (b0 - b1) / 2);
  return (ao << 24) | (ro << 16) | (go << 8) | bo;
}

static inline uint32_t vp8l_pred11_c(uint32_t left, uint32_t top, uint32_t tl) {
  int32_t tl_a = (int32_t)(tl >> 24), tl_r = (int32_t)((tl >> 16) & 0xffu),
          tl_g = (int32_t)((tl >> 8) & 0xffu), tl_b = (int32_t)(tl & 0xffu);
  int32_t sum_t = iabs32((int32_t)(top >> 24) - tl_a) +
                  iabs32((int32_t)((top >> 16) & 0xffu) - tl_r) +
                  iabs32((int32_t)((top >> 8) & 0xffu) - tl_g) +
                  iabs32((int32_t)(top & 0xffu) - tl_b);
  int32_t sum_l = iabs32((int32_t)(left >> 24) - tl_a) +
                  iabs32((int32_t)((left >> 16) & 0xffu) - tl_r) +
                  iabs32((int32_t)((left >> 8) & 0xffu) - tl_g) +
                  iabs32((int32_t)(left & 0xffu) - tl_b);
  uint32_t sel = (uint32_t)((sum_t - sum_l) >> 31);
  return top ^ ((left ^ top) & sel);
}

static inline uint32_t vp8l_pred_mode_c(
    int32_t mode, uint32_t left, uint32_t top, uint32_t tl, uint32_t tr) {
  switch (mode) {
    case 0: return 0xff000000u;
    case 1: return left;
    case 2: return top;
    case 3: return tr;
    case 4: return tl;
    case 5: return vp8l_avg2(vp8l_avg2(left, tr), top);
    case 6: return vp8l_avg2(left, tl);
    case 7: return vp8l_avg2(left, top);
    case 8: return vp8l_avg2(tl, top);
    case 9: return vp8l_avg2(top, tr);
    case 10: return vp8l_avg2(vp8l_avg2(left, tl), vp8l_avg2(top, tr));
    case 11: return vp8l_pred11_c(left, top, tl);
    case 12: return vp8l_clamp_add_sub_full_c(left, top, tl);
    case 13: return vp8l_clamp_add_sub_half_c(vp8l_avg2(left, top), tl);
    default: return 0xff000000u;
  }
}

#if defined(__x86_64__)
static __attribute__((noinline, target("avx2"))) void vp8l_sub_green_inv_avx2(
    uint32_t *pixels, int32_t total) {
  const __m256i shuf = _mm256_set_epi8(
      -1, 13, -1, 13, -1, 9, -1, 9, -1, 5, -1, 5, -1, 1, -1, 1,
      -1, 13, -1, 13, -1, 9, -1, 9, -1, 5, -1, 5, -1, 1, -1, 1);
  int32_t i = 0;
  for (; i + 8 <= total; i += 8) {
    __m256i v = _mm256_loadu_si256((const __m256i *)(pixels + i));
    __m256i g = _mm256_shuffle_epi8(v, shuf);
    _mm256_storeu_si256((__m256i *)(pixels + i), _mm256_add_epi8(v, g));
  }
  for (; i < total; i++) {
    uint32_t argb = pixels[i];
    uint32_t g = (argb >> 8) & 0xffu;
    uint32_t rb = ((argb & 0x00ff00ffu) + (g * 0x00010001u)) & 0x00ff00ffu;
    pixels[i] = (argb & 0xff00ff00u) | rb;
  }
}

static __attribute__((noinline, target("avx2"))) void vp8l_sub_green_fwd_avx2(
    uint32_t *pixels, int32_t total) {
  const __m256i shuf = _mm256_set_epi8(
      -1, 13, -1, 13, -1, 9, -1, 9, -1, 5, -1, 5, -1, 1, -1, 1,
      -1, 13, -1, 13, -1, 9, -1, 9, -1, 5, -1, 5, -1, 1, -1, 1);
  int32_t i = 0;
  for (; i + 8 <= total; i += 8) {
    __m256i v = _mm256_loadu_si256((const __m256i *)(pixels + i));
    __m256i g = _mm256_shuffle_epi8(v, shuf);
    _mm256_storeu_si256((__m256i *)(pixels + i), _mm256_sub_epi8(v, g));
  }
  for (; i < total; i++) {
    uint32_t argb = pixels[i];
    uint32_t g = (argb >> 8) & 0xffu;
    uint32_t r = (((argb >> 16) & 0xffu) - g) & 0xffu;
    uint32_t b = ((argb & 0xffu) - g) & 0xffu;
    pixels[i] = (argb & 0xff00ff00u) | (r << 16) | b;
  }
}

static __attribute__((noinline, target("avx2"))) void vp8l_add_span_avx2(
    uint32_t *dst, const uint32_t *src, int32_t n) {
  int32_t i = 0;
  for (; i + 8 <= n; i += 8) {
    __m256i a = _mm256_loadu_si256((const __m256i *)(dst + i));
    __m256i b = _mm256_loadu_si256((const __m256i *)(src + i));
    _mm256_storeu_si256((__m256i *)(dst + i), _mm256_add_epi8(a, b));
  }
  for (; i < n; i++) dst[i] = vp8l_add_px(dst[i], src[i]);
}

static __attribute__((noinline, target("avx2"))) void vp8l_add_const_span_avx2(
    uint32_t *dst, int32_t n, uint32_t c) {
  int32_t i = 0;
  __m256i vc = _mm256_set1_epi32((int32_t)c);
  for (; i + 8 <= n; i += 8) {
    __m256i a = _mm256_loadu_si256((const __m256i *)(dst + i));
    _mm256_storeu_si256((__m256i *)(dst + i), _mm256_add_epi8(a, vc));
  }
  for (; i < n; i++) dst[i] = vp8l_add_px(dst[i], c);
}

static __attribute__((noinline, target("avx2"))) void vp8l_argb_to_rgba_avx2(
    const uint32_t *pixels, int32_t n, uint8_t *out) {
  const __m256i shuf = _mm256_set_epi8(
      15, 12, 13, 14, 11, 8, 9, 10, 7, 4, 5, 6, 3, 0, 1, 2,
      15, 12, 13, 14, 11, 8, 9, 10, 7, 4, 5, 6, 3, 0, 1, 2);
  int32_t i = 0;
  for (; i + 8 <= n; i += 8) {
    __m256i v = _mm256_loadu_si256((const __m256i *)(pixels + i));
    _mm256_storeu_si256((__m256i *)(out + i * 4), _mm256_shuffle_epi8(v, shuf));
  }
  for (; i < n; i++) {
    uint32_t a = pixels[i];
    int32_t o = i * 4;
    out[o + 0] = (uint8_t)((a >> 16) & 0xffu);
    out[o + 1] = (uint8_t)((a >> 8) & 0xffu);
    out[o + 2] = (uint8_t)(a & 0xffu);
    out[o + 3] = (uint8_t)(a >> 24);
  }
}

static __attribute__((noinline, target("avx2"))) int32_t vp8l_rgba_to_argb_avx2(
    const uint8_t *src, int32_t src_stride, int32_t w, int32_t h, uint32_t *argb) {
  const __m256i shuf = _mm256_set_epi8(
      15, 12, 13, 14, 11, 8, 9, 10, 7, 4, 5, 6, 3, 0, 1, 2,
      15, 12, 13, 14, 11, 8, 9, 10, 7, 4, 5, 6, 3, 0, 1, 2);
  __m256i amin = _mm256_set1_epi8(-1);
  uint8_t and_alpha = 0xffu;
  for (int32_t y = 0; y < h; y++) {
    const uint8_t *sr = src + y * src_stride;
    uint32_t *dr = argb + y * w;
    int32_t x = 0;
    for (; x + 8 <= w; x += 8) {
      __m256i v = _mm256_loadu_si256((const __m256i *)(sr + x * 4));
      amin = _mm256_and_si256(amin, v);
      _mm256_storeu_si256((__m256i *)(dr + x), _mm256_shuffle_epi8(v, shuf));
    }
    for (; x < w; x++) {
      const uint8_t *p = sr + x * 4;
      uint32_t r = p[0], g = p[1], b = p[2], a = p[3];
      and_alpha &= (uint8_t)a;
      dr[x] = (a << 24) | (r << 16) | (g << 8) | b;
    }
  }
  __m256i cmp = _mm256_cmpeq_epi8(
      _mm256_or_si256(amin, _mm256_set1_epi32(0x00ffffff)),
      _mm256_set1_epi8(-1));
  return (and_alpha != 0xffu || (uint32_t)_mm256_movemask_epi8(cmp) != 0xffffffffu) ? 1 : 0;
}

static __attribute__((noinline, target("avx2"))) void vp8l_alpha_vfilter_avx2(
    uint8_t *alpha, int32_t width, int32_t height) {
  for (int32_t y = 1; y < height; y++) {
    uint8_t *row = alpha + y * width;
    const uint8_t *prev = row - width;
    int32_t x = 0;
    for (; x + 32 <= width; x += 32) {
      __m256i a = _mm256_loadu_si256((const __m256i *)(row + x));
      __m256i b = _mm256_loadu_si256((const __m256i *)(prev + x));
      _mm256_storeu_si256((__m256i *)(row + x), _mm256_add_epi8(a, b));
    }
    for (; x < width; x++) row[x] = (uint8_t)(row[x] + prev[x]);
  }
}

static __attribute__((noinline, target("avx2"))) void vp8l_enc_sub_span_avx2(
    const uint32_t *a, const uint32_t *b, uint32_t *dst, int32_t n) {
  int32_t i = 0;
  for (; i + 8 <= n; i += 8) {
    __m256i va = _mm256_loadu_si256((const __m256i *)(a + i));
    __m256i vb = _mm256_loadu_si256((const __m256i *)(b + i));
    _mm256_storeu_si256((__m256i *)(dst + i), _mm256_sub_epi8(va, vb));
  }
  for (; i < n; i++) dst[i] = vp8l_sub_px(a[i], b[i]);
}

static __attribute__((noinline, target("avx2"))) void vp8l_enc_sub_avg2_avx2(
    const uint32_t *cur, const uint32_t *left, const uint32_t *top, uint32_t *dst, int32_t n) {
  const __m256i m7f = _mm256_set1_epi8(0x7f);
  int32_t i = 0;
  for (; i + 8 <= n; i += 8) {
    __m256i vc = _mm256_loadu_si256((const __m256i *)(cur + i));
    __m256i vl = _mm256_loadu_si256((const __m256i *)(left + i));
    __m256i vt = _mm256_loadu_si256((const __m256i *)(top + i));
    __m256i xr = _mm256_and_si256(_mm256_srli_epi16(_mm256_xor_si256(vl, vt), 1), m7f);
    __m256i avg = _mm256_add_epi8(_mm256_and_si256(vl, vt), xr);
    _mm256_storeu_si256((__m256i *)(dst + i), _mm256_sub_epi8(vc, avg));
  }
  for (; i < n; i++) dst[i] = vp8l_sub_px(cur[i], vp8l_avg2(left[i], top[i]));
}
#endif

void webp_vp8l_apply_subtract_green_c(uint32_t *pixels, int32_t total) {
#if defined(__aarch64__)
  static const uint8_t k_tbl[16] = {
      1, 0x80, 1, 0x80, 5, 0x80, 5, 0x80, 9, 0x80, 9, 0x80, 13, 0x80, 13, 0x80
  };
  uint8x16_t tbl = vld1q_u8(k_tbl);
  int32_t i = 0;
  for (; i + 4 <= total; i += 4) {
    uint8x16_t v = vreinterpretq_u8_u32(vld1q_u32(pixels + i));
    uint8x16_t g = vqtbl1q_u8(v, tbl);
    vst1q_u32(pixels + i, vreinterpretq_u32_u8(vaddq_u8(v, g)));
  }
  for (; i < total; i++) {
    uint32_t argb = pixels[i];
    uint32_t g = (argb >> 8) & 0xffu;
    uint32_t rb = ((argb & 0x00ff00ffu) + (g * 0x00010001u)) & 0x00ff00ffu;
    pixels[i] = (argb & 0xff00ff00u) | rb;
  }
#elif defined(__x86_64__)
  if (webp_x86_caps() & 2) { vp8l_sub_green_inv_avx2(pixels, total); return; }
  for (int32_t i = 0; i < total; i++) {
    uint32_t argb = pixels[i];
    uint32_t g = (argb >> 8) & 0xffu;
    uint32_t rb = ((argb & 0x00ff00ffu) + (g * 0x00010001u)) & 0x00ff00ffu;
    pixels[i] = (argb & 0xff00ff00u) | rb;
  }
#else
  for (int32_t i = 0; i < total; i++) {
    uint32_t argb = pixels[i];
    uint32_t g = (argb >> 8) & 0xffu;
    uint32_t rb = ((argb & 0x00ff00ffu) + (g * 0x00010001u)) & 0x00ff00ffu;
    pixels[i] = (argb & 0xff00ff00u) | rb;
  }
#endif
}

void webp_vp8l_subtract_green_fwd_c(uint32_t *pixels, int32_t total) {
#if defined(__aarch64__)
  static const uint8_t k_tbl[16] = {
      1, 0x80, 1, 0x80, 5, 0x80, 5, 0x80, 9, 0x80, 9, 0x80, 13, 0x80, 13, 0x80
  };
  uint8x16_t tbl = vld1q_u8(k_tbl);
  int32_t i = 0;
  for (; i + 4 <= total; i += 4) {
    uint8x16_t v = vreinterpretq_u8_u32(vld1q_u32(pixels + i));
    uint8x16_t g = vqtbl1q_u8(v, tbl);
    vst1q_u32(pixels + i, vreinterpretq_u32_u8(vsubq_u8(v, g)));
  }
  for (; i < total; i++) {
    uint32_t argb = pixels[i];
    uint32_t g = (argb >> 8) & 0xffu;
    uint32_t r = (((argb >> 16) & 0xffu) - g) & 0xffu;
    uint32_t b = ((argb & 0xffu) - g) & 0xffu;
    pixels[i] = (argb & 0xff00ff00u) | (r << 16) | b;
  }
#elif defined(__x86_64__)
  if (webp_x86_caps() & 2) { vp8l_sub_green_fwd_avx2(pixels, total); return; }
  for (int32_t i = 0; i < total; i++) {
    uint32_t argb = pixels[i];
    uint32_t g = (argb >> 8) & 0xffu;
    uint32_t r = (((argb >> 16) & 0xffu) - g) & 0xffu;
    uint32_t b = ((argb & 0xffu) - g) & 0xffu;
    pixels[i] = (argb & 0xff00ff00u) | (r << 16) | b;
  }
#else
  for (int32_t i = 0; i < total; i++) {
    uint32_t argb = pixels[i];
    uint32_t g = (argb >> 8) & 0xffu;
    uint32_t r = (((argb >> 16) & 0xffu) - g) & 0xffu;
    uint32_t b = ((argb & 0xffu) - g) & 0xffu;
    pixels[i] = (argb & 0xff00ff00u) | (r << 16) | b;
  }
#endif
}

void webp_vp8l_apply_cross_color_c(
    uint32_t *pixels, int32_t width, int32_t height,
    int32_t bits, int32_t txsize, const uint32_t *tdata) {
  int32_t tile_w = 1 << bits;
  for (int32_t y = 0; y < height; y++) {
    uint32_t *row = pixels + y * width;
    const uint32_t *trow = tdata + (y >> bits) * txsize;
    int32_t x = 0;
    while (x < width) {
      uint32_t ctm = trow[x >> bits];
      int32_t sg2r = (int8_t)(ctm & 0xffu);
      int32_t sg2b = (int8_t)((ctm >> 8) & 0xffu);
      int32_t sr2b = (int8_t)((ctm >> 16) & 0xffu);
      int32_t bend = x + tile_w;
      if (bend > width) bend = width;
      for (; x < bend; x++) {
        uint32_t argb = row[x];
        int32_t sgreen = (int8_t)((argb >> 8) & 0xffu);
        int32_t red = (int32_t)((argb >> 16) & 0xffu);
        int32_t blue = (int32_t)(argb & 0xffu);
        red = (red + ((sg2r * sgreen) >> 5)) & 0xff;
        blue = (blue + ((sg2b * sgreen) >> 5)) & 0xff;
        int32_t sred = (int8_t)red;
        blue = (blue + ((sr2b * sred) >> 5)) & 0xff;
        row[x] = (argb & 0xff00ff00u) | ((uint32_t)red << 16) | (uint32_t)blue;
      }
    }
  }
}

#if defined(__x86_64__)
static __attribute__((noinline, target("sse4.1"))) uint32_t vp8l_apply_pred11_sse41(
    uint32_t *row, const uint32_t *prev, int32_t x, int32_t bend, uint32_t left, uint32_t tl, uint32_t *out_tl) {
  __m128i vl = _mm_cvtsi32_si128((int32_t)left);
  __m128i vtl = _mm_cvtsi32_si128((int32_t)tl);
  for (; x < bend; x++) {
    __m128i vt = _mm_cvtsi32_si128((int32_t)prev[x]);
    __m128i vr = _mm_cvtsi32_si128((int32_t)row[x]);
    uint32_t st = (uint32_t)_mm_cvtsi128_si32(_mm_sad_epu8(vt, vtl));
    uint32_t sl = (uint32_t)_mm_cvtsi128_si32(_mm_sad_epu8(vl, vtl));
    __m128i pred = (st < sl) ? vl : vt;
    vl = _mm_add_epi8(vr, pred);
    row[x] = (uint32_t)_mm_cvtsi128_si32(vl);
    vtl = vt;
  }
  *out_tl = (uint32_t)_mm_cvtsi128_si32(vtl);
  return (uint32_t)_mm_cvtsi128_si32(vl);
}

static __attribute__((noinline, target("sse4.1"))) uint32_t vp8l_apply_pred12_sse41(
    uint32_t *row, const uint32_t *prev, int32_t x, int32_t bend, uint32_t left, uint32_t tl, uint32_t *out_tl) {
  __m128i z = _mm_setzero_si128();
  __m128i vl = _mm_cvtepu8_epi16(_mm_cvtsi32_si128((int32_t)left));
  __m128i vtl = _mm_cvtepu8_epi16(_mm_cvtsi32_si128((int32_t)tl));
  for (; x < bend; x++) {
    __m128i vt = _mm_cvtepu8_epi16(_mm_cvtsi32_si128((int32_t)prev[x]));
    __m128i pred = _mm_packus_epi16(_mm_sub_epi16(_mm_add_epi16(vl, vt), vtl), z);
    __m128i cur = _mm_add_epi8(_mm_cvtsi32_si128((int32_t)row[x]), pred);
    row[x] = (uint32_t)_mm_cvtsi128_si32(cur);
    vl = _mm_cvtepu8_epi16(cur);
    vtl = vt;
  }
  *out_tl = prev[bend - 1];
  return row[bend - 1];
}

static __attribute__((noinline, target("avx2"))) void vp8l_enc_pred11_avx2(
    const uint32_t *src, uint32_t *dst, int32_t row, int32_t prev, int32_t xs, int32_t xe) {
  const __m256i ones8 = _mm256_set1_epi8(1);
  const __m256i ones16 = _mm256_set1_epi16(1);
  int32_t x = xs;
  for (; x + 8 <= xe; x += 8) {
    __m256i cur  = _mm256_loadu_si256((const __m256i *)(src + row + x));
    __m256i left = _mm256_loadu_si256((const __m256i *)(src + row + x - 1));
    __m256i top  = _mm256_loadu_si256((const __m256i *)(src + prev + x));
    __m256i tl   = _mm256_loadu_si256((const __m256i *)(src + prev + x - 1));
    __m256i dt = _mm256_sub_epi8(_mm256_max_epu8(top, tl), _mm256_min_epu8(top, tl));
    __m256i dl = _mm256_sub_epi8(_mm256_max_epu8(left, tl), _mm256_min_epu8(left, tl));
    __m256i st32 = _mm256_madd_epi16(_mm256_maddubs_epi16(dt, ones8), ones16);
    __m256i sl32 = _mm256_madd_epi16(_mm256_maddubs_epi16(dl, ones8), ones16);
    __m256i pred = _mm256_blendv_epi8(top, left, _mm256_cmpgt_epi32(sl32, st32));
    _mm256_storeu_si256((__m256i *)(dst + row + x), _mm256_sub_epi8(cur, pred));
  }
  for (; x < xe; x++) {
    dst[row + x] = vp8l_sub_px(
        src[row + x], vp8l_pred11_c(src[row + x - 1], src[prev + x], src[prev + x - 1]));
  }
}

static __attribute__((noinline, target("avx2"))) void vp8l_enc_pred12_avx2(
    const uint32_t *src, uint32_t *dst, int32_t row, int32_t prev, int32_t xs, int32_t xe) {
  int32_t x = xs;
  for (; x + 8 <= xe; x += 8) {
    __m256i cur  = _mm256_loadu_si256((const __m256i *)(src + row + x));
    __m256i left = _mm256_loadu_si256((const __m256i *)(src + row + x - 1));
    __m256i top  = _mm256_loadu_si256((const __m256i *)(src + prev + x));
    __m256i tl   = _mm256_loadu_si256((const __m256i *)(src + prev + x - 1));
    __m128i l0 = _mm256_castsi256_si128(left), l1 = _mm256_extracti128_si256(left, 1);
    __m128i t0 = _mm256_castsi256_si128(top),  t1 = _mm256_extracti128_si256(top, 1);
    __m128i q0 = _mm256_castsi256_si128(tl),   q1 = _mm256_extracti128_si256(tl, 1);
    __m256i p_lo = _mm256_sub_epi16(_mm256_add_epi16(_mm256_cvtepu8_epi16(l0), _mm256_cvtepu8_epi16(t0)),
                                    _mm256_cvtepu8_epi16(q0));
    __m256i p_hi = _mm256_sub_epi16(_mm256_add_epi16(_mm256_cvtepu8_epi16(l1), _mm256_cvtepu8_epi16(t1)),
                                    _mm256_cvtepu8_epi16(q1));
    __m128i c12_lo = _mm_packus_epi16(_mm256_castsi256_si128(p_lo), _mm256_extracti128_si256(p_lo, 1));
    __m128i c12_hi = _mm_packus_epi16(_mm256_castsi256_si128(p_hi), _mm256_extracti128_si256(p_hi, 1));
    __m256i pred = _mm256_set_m128i(c12_hi, c12_lo);
    _mm256_storeu_si256((__m256i *)(dst + row + x), _mm256_sub_epi8(cur, pred));
  }
  for (; x < xe; x++) {
    dst[row + x] = vp8l_sub_px(
        src[row + x], vp8l_clamp_add_sub_full_c(src[row + x - 1], src[prev + x], src[prev + x - 1]));
  }
}
#endif

void webp_vp8l_apply_predictor_c(
    uint32_t *pixels, int32_t width, int32_t height,
    int32_t bits, int32_t txsize, const uint32_t *tdata) {
  if (width <= 0 || height <= 0) return;
  uint32_t left0 = vp8l_add_px(pixels[0], 0xff000000u);
  pixels[0] = left0;
  for (int32_t x = 1; x < width; x++) {
    left0 = vp8l_add_px(pixels[x], left0);
    pixels[x] = left0;
  }
  int32_t tile_w = 1 << bits;
  for (int32_t y = 1; y < height; y++) {
    uint32_t *row = pixels + y * width;
    const uint32_t *prev = row - width;
    const uint32_t *trow = tdata + (y >> bits) * txsize;
    row[0] = vp8l_add_px(row[0], prev[0]);
    uint32_t left = row[0];
    uint32_t top_left = prev[0];
    int32_t x = 1;
    while (x < width) {
      int32_t mode = (int32_t)((trow[x >> bits] >> 8) & 0x0fu);
      int32_t bend = ((x >> bits) + 1) * tile_w;
      if (bend > width) bend = width;
      if (mode == 0) {
        int32_t cnt = bend - x;
#if defined(__aarch64__)
        uint32x4_t vc = vdupq_n_u32(0xff000000u);
        for (; x + 4 <= bend; x += 4) {
          uint32x4_t v = vld1q_u32(row + x);
          vst1q_u32(row + x, vreinterpretq_u32_u8(vaddq_u8(vreinterpretq_u8_u32(v), vreinterpretq_u8_u32(vc))));
        }
#elif defined(__x86_64__)
        if (cnt >= 8 && (webp_x86_caps() & 2)) {
          vp8l_add_const_span_avx2(row + x, cnt, 0xff000000u);
          x = bend;
        }
#else
        (void)cnt;
#endif
        for (; x < bend; x++) row[x] += 0xff000000u;
        left = row[bend - 1];
        top_left = prev[bend - 1];
      } else if (mode == 1) {
        for (; x < bend; x++) {
          left = vp8l_add_px(row[x], left);
          row[x] = left;
        }
        top_left = prev[bend - 1];
      } else if (mode == 2) {
        int32_t cnt = bend - x;
#if defined(__aarch64__)
        for (; x + 4 <= bend; x += 4) {
          uint8x16_t a = vreinterpretq_u8_u32(vld1q_u32(row + x));
          uint8x16_t b = vreinterpretq_u8_u32(vld1q_u32(prev + x));
          vst1q_u32(row + x, vreinterpretq_u32_u8(vaddq_u8(a, b)));
        }
#elif defined(__x86_64__)
        if (cnt >= 8 && (webp_x86_caps() & 2)) {
          vp8l_add_span_avx2(row + x, prev + x, cnt);
          x = bend;
        }
#else
        (void)cnt;
#endif
        for (; x < bend; x++) row[x] = vp8l_add_px(row[x], prev[x]);
        left = row[bend - 1];
        top_left = prev[bend - 1];
      } else if (mode == 3) {
        int32_t vec_end = bend < width ? bend : width - 1;
#if defined(__aarch64__)
        for (; x + 4 <= vec_end; x += 4) {
          uint8x16_t a = vreinterpretq_u8_u32(vld1q_u32(row + x));
          uint8x16_t b = vreinterpretq_u8_u32(vld1q_u32(prev + x + 1));
          vst1q_u32(row + x, vreinterpretq_u32_u8(vaddq_u8(a, b)));
        }
#elif defined(__x86_64__)
        if (vec_end - x >= 8 && (webp_x86_caps() & 2)) {
          vp8l_add_span_avx2(row + x, prev + x + 1, vec_end - x);
          x = vec_end;
        }
#else
        (void)vec_end;
#endif
        for (; x < bend; x++) {
          uint32_t tr = (x + 1 < width) ? prev[x + 1] : row[0];
          row[x] = vp8l_add_px(row[x], tr);
        }
        left = row[bend - 1];
        top_left = prev[bend - 1];
      } else if (mode == 4) {
        int32_t cnt = bend - x;
#if defined(__aarch64__)
        for (; x + 4 <= bend; x += 4) {
          uint8x16_t a = vreinterpretq_u8_u32(vld1q_u32(row + x));
          uint8x16_t b = vreinterpretq_u8_u32(vld1q_u32(prev + x - 1));
          vst1q_u32(row + x, vreinterpretq_u32_u8(vaddq_u8(a, b)));
        }
#elif defined(__x86_64__)
        if (cnt >= 8 && (webp_x86_caps() & 2)) {
          vp8l_add_span_avx2(row + x, prev + x - 1, cnt);
          x = bend;
        }
#else
        (void)cnt;
#endif
        for (; x < bend; x++) row[x] = vp8l_add_px(row[x], prev[x - 1]);
        left = row[bend - 1];
        top_left = prev[bend - 1];
      } else if (mode == 7) {
#if defined(__aarch64__)
        uint8x8_t v_left = vreinterpret_u8_u32(vset_lane_u32(left, vdup_n_u32(0), 0));
        for (; x < bend; x++) {
          uint8x8_t v_res = vreinterpret_u8_u32(vset_lane_u32(row[x], vdup_n_u32(0), 0));
          uint8x8_t v_top = vreinterpret_u8_u32(vset_lane_u32(prev[x], vdup_n_u32(0), 0));
          v_left = vadd_u8(v_res, vhadd_u8(v_left, v_top));
          row[x] = vget_lane_u32(vreinterpret_u32_u8(v_left), 0);
        }
        left = vget_lane_u32(vreinterpret_u32_u8(v_left), 0);
#else
        for (; x < bend; x++) {
          left = vp8l_add_px(row[x], vp8l_avg2(left, prev[x]));
          row[x] = left;
        }
#endif
        top_left = prev[bend - 1];
      } else if (mode == 11) {
#if defined(__aarch64__)
        uint8x8_t v_left = vreinterpret_u8_u32(vset_lane_u32(left, vdup_n_u32(0), 0));
        uint8x8_t v_tl = vreinterpret_u8_u32(vset_lane_u32(top_left, vdup_n_u32(0), 0));
        for (; x < bend; x++) {
          uint8x8_t v_res = vreinterpret_u8_u32(vset_lane_u32(row[x], vdup_n_u32(0), 0));
          uint8x8_t v_top = vreinterpret_u8_u32(vset_lane_u32(prev[x], vdup_n_u32(0), 0));
          uint16_t sum_t = vaddlv_u8(vabd_u8(v_top, v_tl));
          uint16_t sum_l = vaddlv_u8(vabd_u8(v_left, v_tl));
          uint8x8_t pred = (sum_t < sum_l) ? v_left : v_top;
          v_left = vadd_u8(v_res, pred);
          row[x] = vget_lane_u32(vreinterpret_u32_u8(v_left), 0);
          v_tl = v_top;
        }
        left = vget_lane_u32(vreinterpret_u32_u8(v_left), 0);
        top_left = vget_lane_u32(vreinterpret_u32_u8(v_tl), 0);
#elif defined(__x86_64__)
        if (webp_x86_caps() & 1) {
          left = vp8l_apply_pred11_sse41(row, prev, x, bend, left, top_left, &top_left);
          x = bend;
        } else {
          for (; x < bend; x++) {
            uint32_t top = prev[x];
            left = vp8l_add_px(row[x], vp8l_pred11_c(left, top, top_left));
            row[x] = left;
            top_left = top;
          }
        }
#else
        for (; x < bend; x++) {
          uint32_t top = prev[x];
          left = vp8l_add_px(row[x], vp8l_pred11_c(left, top, top_left));
          row[x] = left;
          top_left = top;
        }
#endif
      } else if (mode == 12) {
#if defined(__aarch64__)
        uint8x8_t v_left = vreinterpret_u8_u32(vset_lane_u32(left, vdup_n_u32(0), 0));
        uint8x8_t v_tl = vreinterpret_u8_u32(vset_lane_u32(top_left, vdup_n_u32(0), 0));
        for (; x < bend; x++) {
          uint8x8_t v_res = vreinterpret_u8_u32(vset_lane_u32(row[x], vdup_n_u32(0), 0));
          uint8x8_t v_top = vreinterpret_u8_u32(vset_lane_u32(prev[x], vdup_n_u32(0), 0));
          int16x8_t d16 = vsubq_s16(vreinterpretq_s16_u16(vaddl_u8(v_left, v_top)),
                                    vreinterpretq_s16_u16(vmovl_u8(v_tl)));
          uint8x8_t pred = vqmovun_s16(d16);
          v_left = vadd_u8(v_res, pred);
          row[x] = vget_lane_u32(vreinterpret_u32_u8(v_left), 0);
          v_tl = v_top;
        }
        left = vget_lane_u32(vreinterpret_u32_u8(v_left), 0);
        top_left = vget_lane_u32(vreinterpret_u32_u8(v_tl), 0);
#elif defined(__x86_64__)
        if (webp_x86_caps() & 1) {
          left = vp8l_apply_pred12_sse41(row, prev, x, bend, left, top_left, &top_left);
          x = bend;
        } else {
          for (; x < bend; x++) {
            uint32_t top = prev[x];
            left = vp8l_add_px(row[x], vp8l_clamp_add_sub_full_c(left, top, top_left));
            row[x] = left;
            top_left = top;
          }
        }
#else
        for (; x < bend; x++) {
          uint32_t top = prev[x];
          left = vp8l_add_px(row[x], vp8l_clamp_add_sub_full_c(left, top, top_left));
          row[x] = left;
          top_left = top;
        }
#endif
      } else {
        for (; x < bend; x++) {
          uint32_t top = prev[x];
          uint32_t tr = (x + 1 < width) ? prev[x + 1] : row[0];
          left = vp8l_add_px(row[x], vp8l_pred_mode_c(mode, left, top, top_left, tr));
          row[x] = left;
          top_left = top;
        }
      }
    }
  }
}

void webp_vp8l_argb_to_out_c(
    const uint32_t *pixels, int32_t n, uint8_t *out, int32_t want_rgba) {
  int32_t i = 0;
  if (want_rgba) {
#if defined(__aarch64__)
    static const uint8_t k_rgba_tbl[16] = {
        2, 1, 0, 3, 6, 5, 4, 7, 10, 9, 8, 11, 14, 13, 12, 15
    };
    uint8x16_t tbl = vld1q_u8(k_rgba_tbl);
    for (; i + 4 <= n; i += 4) {
      uint8x16_t v = vreinterpretq_u8_u32(vld1q_u32(pixels + i));
      vst1q_u8(out + i * 4, vqtbl1q_u8(v, tbl));
    }
#elif defined(__x86_64__)
    if (webp_x86_caps() & 2) { vp8l_argb_to_rgba_avx2(pixels, n, out); return; }
#endif
    for (; i < n; i++) {
      uint32_t a = pixels[i];
      int32_t o = i * 4;
      out[o + 0] = (uint8_t)((a >> 16) & 0xffu);
      out[o + 1] = (uint8_t)((a >> 8) & 0xffu);
      out[o + 2] = (uint8_t)(a & 0xffu);
      out[o + 3] = (uint8_t)(a >> 24);
    }
  } else {
#if defined(__aarch64__)
    for (; i + 8 <= n; i += 8) {
      uint8x8x4_t bgra = vld4_u8((const uint8_t *)(pixels + i));
      uint8x8x3_t rgb = { { bgra.val[2], bgra.val[1], bgra.val[0] } };
      vst3_u8(out + i * 3, rgb);
    }
#endif
    for (; i < n; i++) {
      uint32_t a = pixels[i];
      int32_t o = i * 3;
      out[o + 0] = (uint8_t)((a >> 16) & 0xffu);
      out[o + 1] = (uint8_t)((a >> 8) & 0xffu);
      out[o + 2] = (uint8_t)(a & 0xffu);
    }
  }
}

int32_t webp_vp8l_rgb_to_argb_c(
    const uint8_t *src, int32_t src_stride, int32_t is_rgba,
    int32_t w, int32_t h, uint32_t *argb) {
  int32_t has_alpha = 0;
  if (is_rgba) {
#if defined(__x86_64__)
    if (webp_x86_caps() & 2) return vp8l_rgba_to_argb_avx2(src, src_stride, w, h, argb);
#endif
    uint8_t and_alpha = 0xffu;
    for (int32_t y = 0; y < h; y++) {
      const uint8_t *sr = src + y * src_stride;
      uint32_t *dr = argb + y * w;
      int32_t x = 0;
#if defined(__aarch64__)
      static const uint8_t k_argb_tbl[16] = {
          2, 1, 0, 3, 6, 5, 4, 7, 10, 9, 8, 11, 14, 13, 12, 15
      };
      uint8x16_t tbl = vld1q_u8(k_argb_tbl);
      uint8x16_t amin = vdupq_n_u8(0xffu);
      for (; x + 4 <= w; x += 4) {
        uint8x16_t v = vld1q_u8(sr + x * 4);
        amin = vandq_u8(amin, v);
        vst1q_u32(dr + x, vreinterpretq_u32_u8(vqtbl1q_u8(v, tbl)));
      }
      if ((vgetq_lane_u8(amin, 3) & vgetq_lane_u8(amin, 7) &
           vgetq_lane_u8(amin, 11) & vgetq_lane_u8(amin, 15)) != 0xffu) {
        has_alpha = 1;
      }
#endif
      for (; x < w; x++) {
        const uint8_t *p = sr + x * 4;
        uint32_t r = p[0], g = p[1], b = p[2], a = p[3];
        and_alpha &= (uint8_t)a;
        dr[x] = (a << 24) | (r << 16) | (g << 8) | b;
      }
    }
    if (and_alpha != 0xffu) has_alpha = 1;
  } else {
    for (int32_t y = 0; y < h; y++) {
      const uint8_t *sr = src + y * src_stride;
      uint32_t *dr = argb + y * w;
      int32_t x = 0;
#if defined(__aarch64__)
      uint8x8_t ff = vdup_n_u8(0xffu);
      for (; x + 8 <= w; x += 8) {
        uint8x8x3_t rgb = vld3_u8(sr + x * 3);
        uint8x8x4_t bgra = { { rgb.val[2], rgb.val[1], rgb.val[0], ff } };
        vst4_u8((uint8_t *)(dr + x), bgra);
      }
#endif
      for (; x < w; x++) {
        const uint8_t *p = sr + x * 3;
        dr[x] = 0xff000000u | ((uint32_t)p[0] << 16) | ((uint32_t)p[1] << 8) | p[2];
      }
    }
  }
  return has_alpha;
}

/* =========================== VP8L Encoder Predictor Kernels =========================== */

static inline int32_t vp8l_byte_cost(uint32_t res) {
  int32_t a = (int8_t)(res >> 24);
  int32_t r = (int8_t)((res >> 16) & 0xffu);
  int32_t g = (int8_t)((res >> 8) & 0xffu);
  int32_t b = (int8_t)(res & 0xffu);
  return iabs32(a) + iabs32(r) + iabs32(g) + iabs32(b);
}

static inline int32_t vp8l_select_is_left_c(uint32_t l, uint32_t t, uint32_t tl) {
  int32_t tl_a = (int32_t)(tl >> 24), tl_r = (int32_t)((tl >> 16) & 0xffu),
          tl_g = (int32_t)((tl >> 8) & 0xffu), tl_b = (int32_t)(tl & 0xffu);
  int32_t sum_t = iabs32((int32_t)(t >> 24) - tl_a) +
                  iabs32((int32_t)((t >> 16) & 0xffu) - tl_r) +
                  iabs32((int32_t)((t >> 8) & 0xffu) - tl_g) +
                  iabs32((int32_t)(t & 0xffu) - tl_b);
  int32_t sum_l = iabs32((int32_t)(l >> 24) - tl_a) +
                  iabs32((int32_t)((l >> 16) & 0xffu) - tl_r) +
                  iabs32((int32_t)((l >> 8) & 0xffu) - tl_g) +
                  iabs32((int32_t)(l & 0xffu) - tl_b);
  return sum_t < sum_l;
}

static inline uint64_t rd_u64_le(const uint8_t *p) {
  uint64_t v;
  memcpy(&v, p, 8);
  return v;
}

#if defined(__x86_64__)
static __attribute__((noinline, target("sse4.1"))) int32_t extract_alpha_sse41(
    const uint8_t *rgba, int32_t total, uint8_t *alpha) {
  const __m128i shuf = _mm_set_epi8(-1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, 15, 11, 7, 3);
  __m128i amin = _mm_set1_epi8(-1);
  int32_t i = 0;
  for (; i + 4 <= total; i += 4) {
    __m128i v = _mm_loadu_si128((const __m128i *)(rgba + i * 4));
    amin = _mm_and_si128(amin, v);
    uint32_t a4 = (uint32_t)_mm_cvtsi128_si32(_mm_shuffle_epi8(v, shuf));
    memcpy(alpha + i, &a4, 4);
  }
  uint8_t and_alpha =
      (((uint32_t)_mm_movemask_epi8(_mm_cmpeq_epi8(amin, _mm_set1_epi8(-1))) & 0x8888u) != 0x8888u)
          ? 0 : 0xffu;
  for (; i < total; i++) {
    uint8_t a = rgba[i * 4 + 3];
    and_alpha &= a;
    alpha[i] = a;
  }
  return and_alpha != 0xffu ? 1 : 0;
}
#endif

int32_t webp_extract_alpha_c(const uint8_t *rgba, int32_t total, uint8_t *alpha) {
  int32_t i = 0;
  uint8_t and_alpha = 0xffu;
#if defined(__aarch64__)
  uint8x16_t amin = vdupq_n_u8(0xffu);
  for (; i + 16 <= total; i += 16) {
    uint8x16x4_t v = vld4q_u8(rgba + i * 4);
    amin = vandq_u8(amin, v.val[3]);
    vst1q_u8(alpha + i, v.val[3]);
  }
  uint8x8_t m8 = vand_u8(vget_low_u8(amin), vget_high_u8(amin));
  uint64_t m64 = vget_lane_u64(vreinterpret_u64_u8(m8), 0);
  if (m64 != 0xffffffffffffffffull) and_alpha = 0;
#elif defined(__x86_64__)
  if (webp_x86_caps() & 1) return extract_alpha_sse41(rgba, total, alpha);
#endif
  for (; i < total; i++) {
    uint8_t a = rgba[i * 4 + 3];
    and_alpha &= a;
    alpha[i] = a;
  }
  return and_alpha != 0xffu ? 1 : 0;
}

#if defined(__x86_64__)
static inline __attribute__((always_inline, target("avx2"))) __m256i avx2_abs8_cost(__m256i v) {
  return _mm256_sad_epu8(_mm256_abs_epi8(v), _mm256_setzero_si256());
}

static __attribute__((noinline, target("avx2"))) void eval_pred_tile_costs_avx2(
    const uint32_t *src, int32_t width,
    int32_t ys, int32_t y1, int32_t xs, int32_t x1,
    int32_t effort, int32_t *costs) {
  int32_t c0 = 0, c1 = 0, c2 = 0, c7 = 0, c11 = 0, c12 = 0;
  __m256i vc0 = _mm256_setzero_si256(), vc1 = _mm256_setzero_si256(), vc2 = _mm256_setzero_si256();
  __m256i vc7 = _mm256_setzero_si256(), vc11 = _mm256_setzero_si256(), vc12 = _mm256_setzero_si256();
  const __m256i m0xff = _mm256_set1_epi32((int32_t)0xff000000u);
  const __m256i m7f = _mm256_set1_epi8(0x7f);
  const __m256i ones8 = _mm256_set1_epi8(1);
  const __m256i ones16 = _mm256_set1_epi16(1);
  for (int32_t y = ys; y < y1; y++) {
    const uint32_t *row = src + y * width;
    const uint32_t *prev = row - width;
    int32_t x = xs;
    for (; x + 8 <= x1; x += 8) {
      __m256i cur  = _mm256_loadu_si256((const __m256i *)(row + x));
      __m256i left = _mm256_loadu_si256((const __m256i *)(row + x - 1));
      __m256i top  = _mm256_loadu_si256((const __m256i *)(prev + x));
      __m256i tl   = _mm256_loadu_si256((const __m256i *)(prev + x - 1));
      __m256i a0 = _mm256_abs_epi8(_mm256_sub_epi8(cur, m0xff));
      __m256i a1 = _mm256_abs_epi8(_mm256_sub_epi8(cur, left));
      __m256i a2 = _mm256_abs_epi8(_mm256_sub_epi8(cur, top));
      vc0 = _mm256_add_epi64(vc0, _mm256_sad_epu8(a0, _mm256_setzero_si256()));
      vc1 = _mm256_add_epi64(vc1, _mm256_sad_epu8(a1, _mm256_setzero_si256()));
      vc2 = _mm256_add_epi64(vc2, _mm256_sad_epu8(a2, _mm256_setzero_si256()));
      if (effort >= 2) {
        __m256i avg = _mm256_add_epi8(_mm256_and_si256(left, top),
                                      _mm256_and_si256(_mm256_srli_epi16(_mm256_xor_si256(left, top), 1), m7f));
        vc7 = _mm256_add_epi64(vc7, avx2_abs8_cost(_mm256_sub_epi8(cur, avg)));
      }
      __m256i dt = _mm256_sub_epi8(_mm256_max_epu8(top, tl), _mm256_min_epu8(top, tl));
      __m256i dl = _mm256_sub_epi8(_mm256_max_epu8(left, tl), _mm256_min_epu8(left, tl));
      __m256i st32 = _mm256_madd_epi16(_mm256_maddubs_epi16(dt, ones8), ones16);
      __m256i sl32 = _mm256_madd_epi16(_mm256_maddubs_epi16(dl, ones8), ones16);
      __m256i d1_px = _mm256_madd_epi16(_mm256_maddubs_epi16(a1, ones8), ones16);
      __m256i d2_px = _mm256_madd_epi16(_mm256_maddubs_epi16(a2, ones8), ones16);
      __m256i sel = _mm256_cmpgt_epi32(sl32, st32);
      vc11 = _mm256_add_epi32(vc11, _mm256_blendv_epi8(d2_px, d1_px, sel));

      __m256i z = _mm256_setzero_si256();
      __m128i l0 = _mm256_castsi256_si128(left),  l1 = _mm256_extracti128_si256(left, 1);
      __m128i t0 = _mm256_castsi256_si128(top),   t1 = _mm256_extracti128_si256(top, 1);
      __m128i q0 = _mm256_castsi256_si128(tl),    q1 = _mm256_extracti128_si256(tl, 1);
      __m256i p_lo = _mm256_sub_epi16(_mm256_add_epi16(_mm256_cvtepu8_epi16(l0), _mm256_cvtepu8_epi16(t0)),
                                      _mm256_cvtepu8_epi16(q0));
      __m256i p_hi = _mm256_sub_epi16(_mm256_add_epi16(_mm256_cvtepu8_epi16(l1), _mm256_cvtepu8_epi16(t1)),
                                      _mm256_cvtepu8_epi16(q1));
      __m128i c12_lo = _mm_packus_epi16(_mm256_castsi256_si128(p_lo), _mm256_extracti128_si256(p_lo, 1));
      __m128i c12_hi = _mm_packus_epi16(_mm256_castsi256_si128(p_hi), _mm256_extracti128_si256(p_hi, 1));
      __m256i p12 = _mm256_set_m128i(c12_hi, c12_lo);
      vc12 = _mm256_add_epi64(vc12, _mm256_sad_epu8(_mm256_abs_epi8(_mm256_sub_epi8(cur, p12)), z));
    }
    for (; x < x1; x++) {
      uint32_t cur = row[x], left = row[x - 1], top = prev[x], tl = prev[x - 1];
      int32_t d1 = vp8l_byte_cost(vp8l_sub_px(cur, left));
      int32_t d2 = vp8l_byte_cost(vp8l_sub_px(cur, top));
      c0 += vp8l_byte_cost(vp8l_sub_px(cur, 0xff000000u));
      c1 += d1; c2 += d2;
      if (effort >= 2) c7 += vp8l_byte_cost(vp8l_sub_px(cur, vp8l_avg2(left, top)));
      c11 += vp8l_select_is_left_c(left, top, tl) ? d1 : d2;
      c12 += vp8l_byte_cost(vp8l_sub_px(cur, vp8l_clamp_add_sub_full_c(left, top, tl)));
    }
  }
  uint64_t t[4];
  _mm256_storeu_si256((__m256i *)t, vc0); c0 += (int32_t)(t[0] + t[1] + t[2] + t[3]);
  _mm256_storeu_si256((__m256i *)t, vc1); c1 += (int32_t)(t[0] + t[1] + t[2] + t[3]);
  _mm256_storeu_si256((__m256i *)t, vc2); c2 += (int32_t)(t[0] + t[1] + t[2] + t[3]);
  _mm256_storeu_si256((__m256i *)t, vc7); c7 += (int32_t)(t[0] + t[1] + t[2] + t[3]);
  _mm256_storeu_si256((__m256i *)t, vc12); c12 += (int32_t)(t[0] + t[1] + t[2] + t[3]);
  int32_t s32[8];
  _mm256_storeu_si256((__m256i *)s32, vc11);
  for (int i = 0; i < 8; i++) c11 += s32[i];
  costs[0] = c0; costs[1] = c1; costs[2] = c2;
  costs[3] = c7; costs[4] = c11; costs[5] = c12;
}
#endif

void webp_vp8l_eval_pred_tile_costs_c(
    const uint32_t *src, int32_t width,
    int32_t ys, int32_t y1, int32_t xs, int32_t x1,
    int32_t step, int32_t effort, int32_t *costs) {
  int32_t c0 = 0, c1 = 0, c2 = 0, c7 = 0, c11 = 0, c12 = 0;
#if defined(__aarch64__)
  if (step == 1) {
    uint32x4_t vc0 = vdupq_n_u32(0), vc1 = vdupq_n_u32(0), vc2 = vdupq_n_u32(0);
    uint32x4_t vc7 = vdupq_n_u32(0), vc12 = vdupq_n_u32(0);
    uint8x16_t m0xff = vreinterpretq_u8_u32(vdupq_n_u32(0xff000000u));
    uint8x16_t m7f = vdupq_n_u8(0x7fu);
    for (int32_t y = ys; y < y1; y++) {
      const uint32_t *row = src + y * width;
      const uint32_t *prev = row - width;
      int32_t x = xs;
      for (; x + 4 <= x1; x += 4) {
        uint8x16_t cur  = vreinterpretq_u8_u32(vld1q_u32(row + x));
        uint8x16_t left = vreinterpretq_u8_u32(vld1q_u32(row + x - 1));
        uint8x16_t top  = vreinterpretq_u8_u32(vld1q_u32(prev + x));
        uint8x16_t tl   = vreinterpretq_u8_u32(vld1q_u32(prev + x - 1));

        uint8x16_t a0 = vreinterpretq_u8_s8(vabsq_s8(vreinterpretq_s8_u8(vsubq_u8(cur, m0xff))));
        uint8x16_t a1 = vreinterpretq_u8_s8(vabsq_s8(vreinterpretq_s8_u8(vsubq_u8(cur, left))));
        uint8x16_t a2 = vreinterpretq_u8_s8(vabsq_s8(vreinterpretq_s8_u8(vsubq_u8(cur, top))));
        vc0 = vpadalq_u16(vc0, vpaddlq_u8(a0));
        vc1 = vpadalq_u16(vc1, vpaddlq_u8(a1));
        vc2 = vpadalq_u16(vc2, vpaddlq_u8(a2));
        if (effort >= 2) {
          uint8x16_t xr = vandq_u8(vshrq_n_u8(veorq_u8(left, top), 1), m7f);
          uint8x16_t avg = vaddq_u8(vandq_u8(left, top), xr);
          uint8x16_t a7 = vreinterpretq_u8_s8(vabsq_s8(vreinterpretq_s8_u8(vsubq_u8(cur, avg))));
          vc7 = vpadalq_u16(vc7, vpaddlq_u8(a7));
        }
        /* mode 11: compare SAD(top, tl) vs SAD(left, tl) per 4-byte pixel */
        uint16x8_t dt_u16 = vpaddlq_u8(vabdq_u8(top, tl));
        uint16x8_t dl_u16 = vpaddlq_u8(vabdq_u8(left, tl));
        uint32x4_t st32 = vpaddlq_u16(dt_u16);
        uint32x4_t sl32 = vpaddlq_u16(dl_u16);
        uint32x4_t d1_px = vpaddlq_u16(vpaddlq_u8(a1));
        uint32x4_t d2_px = vpaddlq_u16(vpaddlq_u8(a2));
        uint32x4_t sel = vcltq_u32(st32, sl32);
        c11 += (int32_t)vaddvq_u32(vbslq_u32(sel, d1_px, d2_px));

        /* mode 12: clamp_u8(left + top - tl) */
        int16x8_t l_lo = vreinterpretq_s16_u16(vmovl_u8(vget_low_u8(left)));
        int16x8_t l_hi = vreinterpretq_s16_u16(vmovl_high_u8(left));
        int16x8_t t_lo = vreinterpretq_s16_u16(vmovl_u8(vget_low_u8(top)));
        int16x8_t t_hi = vreinterpretq_s16_u16(vmovl_high_u8(top));
        int16x8_t tl_lo = vreinterpretq_s16_u16(vmovl_u8(vget_low_u8(tl)));
        int16x8_t tl_hi = vreinterpretq_s16_u16(vmovl_high_u8(tl));
        uint8x16_t p12 = vcombine_u8(vqmovun_s16(vsubq_s16(vaddq_s16(l_lo, t_lo), tl_lo)),
                                     vqmovun_s16(vsubq_s16(vaddq_s16(l_hi, t_hi), tl_hi)));
        uint8x16_t a12 = vreinterpretq_u8_s8(vabsq_s8(vreinterpretq_s8_u8(vsubq_u8(cur, p12))));
        vc12 = vpadalq_u16(vc12, vpaddlq_u8(a12));
      }
      for (; x < x1; x++) {
        uint32_t cur = row[x], left = row[x - 1], top = prev[x], tl = prev[x - 1];
        int32_t d1 = vp8l_byte_cost(vp8l_sub_px(cur, left));
        int32_t d2 = vp8l_byte_cost(vp8l_sub_px(cur, top));
        c0 += vp8l_byte_cost(vp8l_sub_px(cur, 0xff000000u));
        c1 += d1; c2 += d2;
        if (effort >= 2) c7 += vp8l_byte_cost(vp8l_sub_px(cur, vp8l_avg2(left, top)));
        c11 += vp8l_select_is_left_c(left, top, tl) ? d1 : d2;
        c12 += vp8l_byte_cost(vp8l_sub_px(cur, vp8l_clamp_add_sub_full_c(left, top, tl)));
      }
    }
    costs[0] = c0 + (int32_t)vaddvq_u32(vc0);
    costs[1] = c1 + (int32_t)vaddvq_u32(vc1);
    costs[2] = c2 + (int32_t)vaddvq_u32(vc2);
    costs[3] = c7 + (int32_t)vaddvq_u32(vc7);
    costs[4] = c11;
    costs[5] = c12 + (int32_t)vaddvq_u32(vc12);
    return;
  }
#elif defined(__x86_64__)
  if (step == 1 && (webp_x86_caps() & 2)) {
    eval_pred_tile_costs_avx2(src, width, ys, y1, xs, x1, effort, costs);
    return;
  }
#endif
  for (int32_t y = ys; y < y1; y += step) {
    const uint32_t *row = src + y * width;
    const uint32_t *prev = row - width;
    for (int32_t x = xs; x < x1; x += step) {
      uint32_t cur = row[x];
      uint32_t left = row[x - 1];
      uint32_t top = prev[x];
      uint32_t tl = prev[x - 1];
      int32_t d1 = vp8l_byte_cost(vp8l_sub_px(cur, left));
      int32_t d2 = vp8l_byte_cost(vp8l_sub_px(cur, top));
      c0 += vp8l_byte_cost(vp8l_sub_px(cur, 0xff000000u));
      c1 += d1;
      c2 += d2;
      if (effort >= 2) c7 += vp8l_byte_cost(vp8l_sub_px(cur, vp8l_avg2(left, top)));
      c11 += vp8l_select_is_left_c(left, top, tl) ? d1 : d2;
      c12 += vp8l_byte_cost(vp8l_sub_px(cur, vp8l_clamp_add_sub_full_c(left, top, tl)));
    }
  }
  costs[0] = c0;
  costs[1] = c1;
  costs[2] = c2;
  costs[3] = c7;
  costs[4] = c11;
  costs[5] = c12;
}

void webp_vp8l_enc_pred_mode0_span_c(
    const uint32_t *src, uint32_t *dst, int32_t row, int32_t xs, int32_t xe) {
  for (int32_t x = xs; x < xe; x++) dst[row + x] = src[row + x] - 0xff000000u;
}

void webp_vp8l_enc_pred_mode1_span_c(
    const uint32_t *src, uint32_t *dst, int32_t row, int32_t xs, int32_t xe) {
  int32_t x = xs;
#if defined(__aarch64__)
  for (; x + 4 <= xe; x += 4) {
    uint8x16_t a = vreinterpretq_u8_u32(vld1q_u32(src + row + x));
    uint8x16_t b = vreinterpretq_u8_u32(vld1q_u32(src + row + x - 1));
    vst1q_u32(dst + row + x, vreinterpretq_u32_u8(vsubq_u8(a, b)));
  }
#elif defined(__x86_64__)
  if (xe - x >= 8 && (webp_x86_caps() & 2)) {
    vp8l_enc_sub_span_avx2(src + row + x, src + row + x - 1, dst + row + x, xe - x);
    return;
  }
#endif
  for (; x < xe; x++) dst[row + x] = vp8l_sub_px(src[row + x], src[row + x - 1]);
}

void webp_vp8l_enc_pred_mode2_span_c(
    const uint32_t *src, uint32_t *dst, int32_t row, int32_t prev, int32_t xs, int32_t xe) {
  int32_t x = xs;
#if defined(__aarch64__)
  for (; x + 4 <= xe; x += 4) {
    uint8x16_t a = vreinterpretq_u8_u32(vld1q_u32(src + row + x));
    uint8x16_t b = vreinterpretq_u8_u32(vld1q_u32(src + prev + x));
    vst1q_u32(dst + row + x, vreinterpretq_u32_u8(vsubq_u8(a, b)));
  }
#elif defined(__x86_64__)
  if (xe - x >= 8 && (webp_x86_caps() & 2)) {
    vp8l_enc_sub_span_avx2(src + row + x, src + prev + x, dst + row + x, xe - x);
    return;
  }
#endif
  for (; x < xe; x++) dst[row + x] = vp8l_sub_px(src[row + x], src[prev + x]);
}

void webp_vp8l_enc_pred_mode7_span_c(
    const uint32_t *src, uint32_t *dst, int32_t row, int32_t prev, int32_t xs, int32_t xe) {
  int32_t x = xs;
#if defined(__aarch64__)
  uint8x16_t m7f = vdupq_n_u8(0x7fu);
  for (; x + 4 <= xe; x += 4) {
    uint8x16_t vc = vreinterpretq_u8_u32(vld1q_u32(src + row + x));
    uint8x16_t vl = vreinterpretq_u8_u32(vld1q_u32(src + row + x - 1));
    uint8x16_t vt = vreinterpretq_u8_u32(vld1q_u32(src + prev + x));
    uint8x16_t xr = vandq_u8(vshrq_n_u8(veorq_u8(vl, vt), 1), m7f);
    uint8x16_t avg = vaddq_u8(vandq_u8(vl, vt), xr);
    vst1q_u32(dst + row + x, vreinterpretq_u32_u8(vsubq_u8(vc, avg)));
  }
#elif defined(__x86_64__)
  if (xe - x >= 8 && (webp_x86_caps() & 2)) {
    vp8l_enc_sub_avg2_avx2(src + row + x, src + row + x - 1, src + prev + x, dst + row + x, xe - x);
    return;
  }
#endif
  for (; x < xe; x++) {
    dst[row + x] = vp8l_sub_px(src[row + x], vp8l_avg2(src[row + x - 1], src[prev + x]));
  }
}

void webp_vp8l_enc_pred_mode11_span_c(
    const uint32_t *src, uint32_t *dst, int32_t row, int32_t prev, int32_t xs, int32_t xe) {
  int32_t x = xs;
#if defined(__aarch64__)
  for (; x + 4 <= xe; x += 4) {
    uint8x16_t vc = vreinterpretq_u8_u32(vld1q_u32(src + row + x));
    uint8x16_t vl = vreinterpretq_u8_u32(vld1q_u32(src + row + x - 1));
    uint8x16_t vt = vreinterpretq_u8_u32(vld1q_u32(src + prev + x));
    uint8x16_t q  = vreinterpretq_u8_u32(vld1q_u32(src + prev + x - 1));
    uint32x4_t st32 = vpaddlq_u16(vpaddlq_u8(vabdq_u8(vt, q)));
    uint32x4_t sl32 = vpaddlq_u16(vpaddlq_u8(vabdq_u8(vl, q)));
    uint32x4_t sel = vcltq_u32(st32, sl32);
    uint8x16_t pred = vreinterpretq_u8_u32(vbslq_u32(sel, vreinterpretq_u32_u8(vl), vreinterpretq_u32_u8(vt)));
    vst1q_u32(dst + row + x, vreinterpretq_u32_u8(vsubq_u8(vc, pred)));
  }
#elif defined(__x86_64__)
  if (xe - x >= 8 && (webp_x86_caps() & 2)) {
    vp8l_enc_pred11_avx2(src, dst, row, prev, x, xe);
    return;
  }
#endif
  for (; x < xe; x++) {
    dst[row + x] = vp8l_sub_px(
        src[row + x], vp8l_pred11_c(src[row + x - 1], src[prev + x], src[prev + x - 1]));
  }
}

void webp_vp8l_enc_pred_mode12_span_c(
    const uint32_t *src, uint32_t *dst, int32_t row, int32_t prev, int32_t xs, int32_t xe) {
  int32_t x = xs;
#if defined(__aarch64__)
  for (; x + 4 <= xe; x += 4) {
    uint8x16_t vc = vreinterpretq_u8_u32(vld1q_u32(src + row + x));
    uint8x16_t vl = vreinterpretq_u8_u32(vld1q_u32(src + row + x - 1));
    uint8x16_t vt = vreinterpretq_u8_u32(vld1q_u32(src + prev + x));
    uint8x16_t q  = vreinterpretq_u8_u32(vld1q_u32(src + prev + x - 1));
    int16x8_t l_lo = vreinterpretq_s16_u16(vmovl_u8(vget_low_u8(vl)));
    int16x8_t l_hi = vreinterpretq_s16_u16(vmovl_high_u8(vl));
    int16x8_t t_lo = vreinterpretq_s16_u16(vmovl_u8(vget_low_u8(vt)));
    int16x8_t t_hi = vreinterpretq_s16_u16(vmovl_high_u8(vt));
    int16x8_t q_lo = vreinterpretq_s16_u16(vmovl_u8(vget_low_u8(q)));
    int16x8_t q_hi = vreinterpretq_s16_u16(vmovl_high_u8(q));
    uint8x16_t pred = vcombine_u8(vqmovun_s16(vsubq_s16(vaddq_s16(l_lo, t_lo), q_lo)),
                                  vqmovun_s16(vsubq_s16(vaddq_s16(l_hi, t_hi), q_hi)));
    vst1q_u32(dst + row + x, vreinterpretq_u32_u8(vsubq_u8(vc, pred)));
  }
#elif defined(__x86_64__)
  if (xe - x >= 8 && (webp_x86_caps() & 2)) {
    vp8l_enc_pred12_avx2(src, dst, row, prev, x, xe);
    return;
  }
#endif
  for (; x < xe; x++) {
    dst[row + x] = vp8l_sub_px(
        src[row + x], vp8l_clamp_add_sub_full_c(src[row + x - 1], src[prev + x], src[prev + x - 1]));
  }
}

/* =========================== VP8L Bitstream Decode Fast Paths =========================== */

static const uint8_t k_dist_map[120] = {
  0x18, 0x07, 0x17, 0x19, 0x28, 0x06, 0x27, 0x29, 0x16, 0x1a, 0x26, 0x2a, 0x38, 0x05,
  0x37, 0x39, 0x15, 0x1b, 0x36, 0x3a, 0x25, 0x2b, 0x48, 0x04, 0x47, 0x49, 0x14, 0x1c,
  0x35, 0x3b, 0x46, 0x4a, 0x24, 0x2c, 0x58, 0x45, 0x4b, 0x34, 0x3c, 0x03, 0x57, 0x59,
  0x13, 0x1d, 0x56, 0x5a, 0x23, 0x2d, 0x44, 0x4c, 0x55, 0x5b, 0x33, 0x3d, 0x68, 0x02,
  0x67, 0x69, 0x12, 0x1e, 0x66, 0x6a, 0x22, 0x2e, 0x54, 0x5c, 0x43, 0x4d, 0x65, 0x6b,
  0x32, 0x3e, 0x78, 0x01, 0x77, 0x79, 0x53, 0x5d, 0x11, 0x1f, 0x64, 0x6c, 0x42, 0x4e,
  0x76, 0x7a, 0x21, 0x2f, 0x75, 0x7b, 0x31, 0x3f, 0x63, 0x6d, 0x52, 0x5e, 0x00, 0x74,
  0x7c, 0x41, 0x4f, 0x10, 0x20, 0x62, 0x6e, 0x30, 0x73, 0x7d, 0x51, 0x5f, 0x40, 0x72,
  0x7e, 0x61, 0x6f, 0x50, 0x71, 0x7f, 0x60, 0x70,
};

static inline int32_t vp8l_plane_to_dist_c(int32_t xsize, int32_t code) {
  if (code > 120) return code - 120;
  uint8_t entry = k_dist_map[code - 1];
  int32_t y_off = entry >> 4;
  int32_t x_off = 8 - (entry & 0x0f);
  int32_t d = y_off * xsize + x_off;
  return d < 1 ? 1 : d;
}

static inline void vp8l_br_fill_c(
    const uint8_t *data, int32_t end,
    uint64_t *buf_p, int32_t *bits_p, int32_t *pos_p) {
  uint64_t buf = *buf_p;
  int32_t bits = *bits_p;
  int32_t pos = *pos_p;
  if (bits < 56 && pos + 8 <= end) {
    buf |= (rd_u64_le(data + pos) << bits);
    pos += (63 - bits) >> 3;
    bits |= 56;
  } else {
    while (bits <= 32 && pos + 4 <= end) {
      buf |= ((uint64_t)rd_u32_le(data + pos) << bits);
      pos += 4;
      bits += 32;
    }
    while (bits <= 56 && pos < end) {
      buf |= ((uint64_t)data[pos] << bits);
      pos += 1;
      bits += 8;
    }
  }
  *buf_p = buf;
  *bits_p = bits;
  *pos_p = pos;
}

static inline int32_t vp8l_huff_read_nofill(
    uint64_t *buf_p, int32_t *bits_p, const int32_t *tbl, int32_t *out_sym) {
  int32_t entry = tbl[(size_t)(*buf_p & 0x1FFull)];
  if (entry < 0) {
    int32_t s_bits = (entry >> 16) & 0xFF;
    int32_t base = entry & 0xFFFF;
    int32_t sub_idx = (int32_t)((*buf_p >> 9) & ((1ull << s_bits) - 1ull));
    entry = tbl[base + sub_idx];
  }
  int32_t len = entry >> 16;
  if (len == 0) return 2;
  if (*bits_p < len) return 1;
  *buf_p >>= len;
  *bits_p -= len;
  *out_sym = entry & 0xFFFF;
  return 0;
}

static inline int32_t vp8l_huff_read(
    const uint8_t *data, int32_t end,
    uint64_t *buf_p, int32_t *bits_p, int32_t *pos_p,
    const int32_t *tbl, int32_t *out_sym) {
  if (*bits_p < 15) vp8l_br_fill_c(data, end, buf_p, bits_p, pos_p);
  return vp8l_huff_read_nofill(buf_p, bits_p, tbl, out_sym);
}

int32_t webp_vp8l_decode_single_group_c(
    const uint8_t *br_data, int32_t br_end,
    int32_t *br_i32, uint64_t *br_u64,
    int32_t cur_width, int32_t packed_total,
    int32_t use_color_cache, int32_t cache_shift, int32_t color_cache_size,
    uint32_t *color_cache, uint32_t *pixels,
    const int32_t *tg_tbl, int32_t tg_triv, int32_t tg_sym,
    const int32_t *tr_tbl, int32_t tr_triv, int32_t tr_sym,
    const int32_t *tb_tbl, int32_t tb_triv, int32_t tb_sym,
    const int32_t *ta_tbl, int32_t ta_triv, int32_t ta_sym,
    const int32_t *td_tbl, int32_t td_triv, int32_t td_sym) {
  int32_t br_pos = br_i32[0], br_bits = br_i32[1];
  uint64_t br_buf = br_u64[0];
  int32_t pos = 0;

  while (pos < packed_total) {
    int32_t sym;
    if (tg_triv) {
      sym = tg_sym;
    } else {
      int32_t rc = vp8l_huff_read(br_data, br_end, &br_buf, &br_bits, &br_pos, tg_tbl, &sym);
      if (rc) return rc;
    }
    if (sym < 256) {
      int32_t r, b, a;
      if (!tr_triv || !tb_triv || !ta_triv) {
        if (br_bits < 45) vp8l_br_fill_c(br_data, br_end, &br_buf, &br_bits, &br_pos);
      }
      if (tr_triv) { r = tr_sym; } else {
        int32_t rc = br_bits >= 15
            ? vp8l_huff_read_nofill(&br_buf, &br_bits, tr_tbl, &r)
            : vp8l_huff_read(br_data, br_end, &br_buf, &br_bits, &br_pos, tr_tbl, &r);
        if (rc) return rc;
      }
      if (tb_triv) { b = tb_sym; } else {
        int32_t rc = br_bits >= 15
            ? vp8l_huff_read_nofill(&br_buf, &br_bits, tb_tbl, &b)
            : vp8l_huff_read(br_data, br_end, &br_buf, &br_bits, &br_pos, tb_tbl, &b);
        if (rc) return rc;
      }
      if (ta_triv) { a = ta_sym; } else {
        int32_t rc = br_bits >= 15
            ? vp8l_huff_read_nofill(&br_buf, &br_bits, ta_tbl, &a)
            : vp8l_huff_read(br_data, br_end, &br_buf, &br_bits, &br_pos, ta_tbl, &a);
        if (rc) return rc;
      }
      uint32_t argb = ((uint32_t)a << 24) | ((uint32_t)r << 16) | ((uint32_t)sym << 8) | (uint32_t)b;
      pixels[pos++] = argb;
      if (use_color_cache) {
        color_cache[(0x1e35a7bdu * argb) >> cache_shift] = argb;
      }
    } else if (sym < 280) {
      int32_t lcode = sym - 256;
      int32_t length;
      if (lcode < 4) {
        length = lcode + 1;
      } else {
        int32_t eb = (lcode - 2) >> 1;
        if (eb > 24) return 2;
        if (br_bits < eb) {
          if (br_pos + 4 <= br_end) {
            br_buf |= ((uint64_t)rd_u32_le(br_data + br_pos) << br_bits);
            br_pos += 4;
            br_bits += 32;
          } else {
            vp8l_br_fill_c(br_data, br_end, &br_buf, &br_bits, &br_pos);
          }
        }
        if (br_bits < eb) return 1;
        int32_t extra = (int32_t)(br_buf & ((1ull << eb) - 1ull));
        br_buf >>= eb;
        br_bits -= eb;
        length = ((2 + (lcode & 1)) << eb) + extra + 1;
      }
      int32_t dist_sym;
      if (td_triv) {
        dist_sym = td_sym;
      } else {
        int32_t rc = vp8l_huff_read(br_data, br_end, &br_buf, &br_bits, &br_pos, td_tbl, &dist_sym);
        if (rc) return rc;
      }
      int32_t dist_code;
      if (dist_sym < 4) {
        dist_code = dist_sym + 1;
      } else {
        int32_t eb = (dist_sym - 2) >> 1;
        if (eb > 24) return 2;
        if (br_bits < eb) {
          if (br_pos + 4 <= br_end) {
            br_buf |= ((uint64_t)rd_u32_le(br_data + br_pos) << br_bits);
            br_pos += 4;
            br_bits += 32;
          } else {
            vp8l_br_fill_c(br_data, br_end, &br_buf, &br_bits, &br_pos);
          }
        }
        if (br_bits < eb) return 1;
        int32_t extra = (int32_t)(br_buf & ((1ull << eb) - 1ull));
        br_buf >>= eb;
        br_bits -= eb;
        dist_code = ((2 + (dist_sym & 1)) << eb) + extra + 1;
      }
      int32_t dist = vp8l_plane_to_dist_c(cur_width, dist_code);
      if (pos + length > packed_total || dist > pos) return 2;
      int32_t src_base = pos - dist;
      if (dist == 1) {
        uint32_t v = pixels[src_base];
        for (int32_t k = 0; k < length; k++) pixels[pos + k] = v;
        if (use_color_cache) color_cache[(0x1e35a7bdu * v) >> cache_shift] = v;
      } else if (use_color_cache) {
        for (int32_t k = 0; k < length; k++) {
          uint32_t v = pixels[src_base + k];
          pixels[pos + k] = v;
          color_cache[(0x1e35a7bdu * v) >> cache_shift] = v;
        }
      } else if (dist >= length) {
        memcpy(pixels + pos, pixels + src_base, (size_t)length * 4);
      } else {
        for (int32_t k = 0; k < length; k++) pixels[pos + k] = pixels[src_base + k];
      }
      pos += length;
    } else {
      int32_t cidx = sym - 280;
      if (cidx >= color_cache_size) return 2;
      pixels[pos++] = color_cache[cidx];
    }
  }

  br_i32[0] = br_pos;
  br_i32[1] = br_bits;
  br_u64[0] = br_buf;
  return 0;
}

int32_t webp_vp8l_decode_alpha_fast_c(
    const uint8_t *br_data, int32_t br_end,
    int32_t *br_i32, uint64_t *br_u64,
    int32_t width, int32_t total, uint8_t *alpha,
    const int32_t *tg_tbl, int32_t tg_triv, int32_t tg_sym,
    const int32_t *td_tbl, int32_t td_triv, int32_t td_sym) {
  int32_t br_pos = br_i32[0], br_bits = br_i32[1];
  uint64_t br_buf = br_u64[0];
  int32_t pos = 0;

  while (pos < total) {
    int32_t sym;
    if (tg_triv) {
      sym = tg_sym;
    } else {
      int32_t rc = vp8l_huff_read(br_data, br_end, &br_buf, &br_bits, &br_pos, tg_tbl, &sym);
      if (rc) return rc;
    }
    if (sym < 256) {
      alpha[pos++] = (uint8_t)sym;
    } else if (sym < 280) {
      int32_t lcode = sym - 256;
      int32_t length;
      if (lcode < 4) {
        length = lcode + 1;
      } else {
        int32_t eb = (lcode - 2) >> 1;
        if (eb > 24) return 2;
        if (br_bits < eb) {
          if (br_pos + 4 <= br_end) {
            br_buf |= ((uint64_t)rd_u32_le(br_data + br_pos) << br_bits);
            br_pos += 4;
            br_bits += 32;
          } else {
            vp8l_br_fill_c(br_data, br_end, &br_buf, &br_bits, &br_pos);
          }
        }
        if (br_bits < eb) return 1;
        int32_t extra = (int32_t)(br_buf & ((1ull << eb) - 1ull));
        br_buf >>= eb;
        br_bits -= eb;
        length = ((2 + (lcode & 1)) << eb) + extra + 1;
      }
      int32_t dist_sym;
      if (td_triv) {
        dist_sym = td_sym;
      } else {
        int32_t rc = vp8l_huff_read(br_data, br_end, &br_buf, &br_bits, &br_pos, td_tbl, &dist_sym);
        if (rc) return rc;
      }
      int32_t dist_code;
      if (dist_sym < 4) {
        dist_code = dist_sym + 1;
      } else {
        int32_t eb = (dist_sym - 2) >> 1;
        if (eb > 24) return 2;
        if (br_bits < eb) {
          if (br_pos + 4 <= br_end) {
            br_buf |= ((uint64_t)rd_u32_le(br_data + br_pos) << br_bits);
            br_pos += 4;
            br_bits += 32;
          } else {
            vp8l_br_fill_c(br_data, br_end, &br_buf, &br_bits, &br_pos);
          }
        }
        if (br_bits < eb) return 1;
        int32_t extra = (int32_t)(br_buf & ((1ull << eb) - 1ull));
        br_buf >>= eb;
        br_bits -= eb;
        dist_code = ((2 + (dist_sym & 1)) << eb) + extra + 1;
      }
      int32_t dist = vp8l_plane_to_dist_c(width, dist_code);
      if (pos + length > total || dist > pos) return 2;
      int32_t src_base = pos - dist;
      if (dist == 1) {
        memset(alpha + pos, alpha[src_base], (size_t)length);
      } else if (dist >= length) {
        memcpy(alpha + pos, alpha + src_base, (size_t)length);
      } else {
        for (int32_t k = 0; k < length; k++) alpha[pos + k] = alpha[src_base + k];
      }
      pos += length;
    } else {
      return 2;
    }
  }

  br_i32[0] = br_pos;
  br_i32[1] = br_bits;
  br_u64[0] = br_buf;
  return 0;
}

void webp_vp8l_apply_alpha_filter_c(
    uint8_t *alpha, int32_t width, int32_t height, int32_t filter) {
  if (width <= 0 || height <= 0 || filter < 1 || filter > 3) return;
  int32_t total = width * height;
  uint8_t prev_x = alpha[0];
  for (int32_t x = 1; x < width; x++) {
    prev_x = (uint8_t)(alpha[x] + prev_x);
    alpha[x] = prev_x;
  }
  if (filter == 1) {
    for (int32_t y = 1; y < height; y++) {
      uint8_t *row = alpha + y * width;
      uint8_t px = (uint8_t)(row[0] + row[-width]);
      row[0] = px;
      for (int32_t x = 1; x < width; x++) {
        px = (uint8_t)(row[x] + px);
        row[x] = px;
      }
    }
  } else if (filter == 2) {
#if defined(__aarch64__)
    for (int32_t y = 1; y < height; y++) {
      uint8_t *row = alpha + y * width;
      const uint8_t *prev = row - width;
      int32_t x = 0;
      for (; x + 16 <= width; x += 16) {
        vst1q_u8(row + x, vaddq_u8(vld1q_u8(row + x), vld1q_u8(prev + x)));
      }
      for (; x < width; x++) row[x] = (uint8_t)(row[x] + prev[x]);
    }
    (void)total;
#elif defined(__x86_64__)
    if (webp_x86_caps() & 2) { vp8l_alpha_vfilter_avx2(alpha, width, height); return; }
    for (int32_t idx = width; idx < total; idx++) {
      alpha[idx] = (uint8_t)(alpha[idx] + alpha[idx - width]);
    }
#else
    for (int32_t idx = width; idx < total; idx++) {
      alpha[idx] = (uint8_t)(alpha[idx] + alpha[idx - width]);
    }
#endif
  } else {
    for (int32_t y = 1; y < height; y++) {
      uint8_t *row = alpha + y * width;
      const uint8_t *prev = row - width;
      int32_t tl = prev[0];
      int32_t l = (row[0] + tl) & 0xff;
      row[0] = (uint8_t)l;
      for (int32_t x = 1; x < width; x++) {
        int32_t t = prev[x];
        int32_t pred = (int32_t)vp8l_clamp_u8_u(l + t - tl);
        int32_t cur = (row[x] + pred) & 0xff;
        row[x] = (uint8_t)cur;
        l = cur;
        tl = t;
      }
    }
  }
}

/* =========================== VP8L LZ77 Match & Collect =========================== */

static uint8_t g_inv_dist_tbl[160];
static int g_inv_dist_init = 0;
static inline void ensure_inv_dist_tbl(void) {
  if (!g_inv_dist_init) {
    memset(g_inv_dist_tbl, 0, sizeof(g_inv_dist_tbl));
    for (int32_t code = 1; code <= 120; code++) {
      uint8_t entry = k_dist_map[code - 1];
      if (entry < 160 && g_inv_dist_tbl[entry] == 0) {
        g_inv_dist_tbl[entry] = (uint8_t)code;
      }
    }
    g_inv_dist_init = 1;
  }
}

static inline int32_t vp8l_prefix_code_of_c(int32_t val) {
  if (val <= 4) return val - 1;
  uint32_t v = (uint32_t)(val - 1);
  int32_t hb = 31 - __builtin_clz(v);
  return (hb << 1) | (int32_t)((v >> (hb - 1)) & 1u);
}

static inline int32_t vp8l_dist_to_plane_c(int32_t width, int32_t dist) {
  if (dist > 8 * width + 8) return dist + 120;
  int32_t dy = (dist + 7) / width;
  int32_t dx = dist - dy * width;
  if (dy <= 8 && dx >= -7 && dx <= 8) {
    int32_t entry = (dy << 4) | (8 - dx);
    int32_t code = g_inv_dist_tbl[entry];
    if (code > 0 && vp8l_plane_to_dist_c(width, code) == dist) return code;
  }
  return dist + 120;
}

static inline int32_t vp8l_match_len(const uint32_t *a, const uint32_t *b, int32_t max_l, int32_t start) {
  int32_t k = start;
  while (k + 2 <= max_l && rd_u64_le((const uint8_t *)(a + k)) == rd_u64_le((const uint8_t *)(b + k))) {
    k += 2;
  }
  while (k < max_l && a[k] == b[k]) k++;
  return k;
}

static inline int32_t vp8l_hash_pair_c(uint32_t a, uint32_t b) {
  return (int32_t)(((a * 0x1e35a7bdu) ^ (b * 0x9e3779b1u)) >> (32 - 15));
}

int32_t webp_vp8l_lz77_collect_c(
    const uint32_t *pixels, int32_t width, int32_t height,
    int32_t effort, int32_t use_cache, int32_t cache_bits,
    int32_t *head, int32_t hbase, int32_t *chain,
    uint32_t *color_cache, uint8_t *cache_valid,
    int32_t *tok_sym, uint32_t *tok_val, int32_t *tok_ds, int32_t *tok_de,
    int32_t *freq_g, int32_t *freq_r, int32_t *freq_b, int32_t *freq_a, int32_t *freq_d) {
  ensure_inv_dist_tbl();
  int32_t total = width * height;
  int32_t max_chain = effort == 0 ? 0 : (effort == 1 ? 4 : (effort == 2 ? 8 : (effort == 3 ? 16 : (effort == 4 ? 32 : 64))));
  int32_t cache_shift = 32 - cache_bits;
  if (use_cache) memset(cache_valid, 0, (size_t)(1 << cache_bits));

  int32_t num_toks = 0;
  int32_t pos = 0;
  while (pos < total) {
    int32_t best_len = 1;
    int32_t best_dist = 0;
    if (max_chain > 0 && pos + 2 < total) {
      uint32_t p0 = pixels[pos];
      uint32_t p1 = pixels[pos + 1];
      int32_t h = vp8l_hash_pair_c(p0, p1);
      int32_t max_l = (pos + 4096 < total) ? 4096 : (total - pos);

      if (pos > 0 && pixels[pos - 1] == p0) {
        uint64_t p0_pair = ((uint64_t)p0 << 32) | p0;
        int32_t rlen = 1;
        while (rlen + 2 <= max_l && rd_u64_le((const uint8_t *)(pixels + pos + rlen)) == p0_pair) rlen += 2;
        while (rlen < max_l && pixels[pos + rlen] == p0) rlen++;
        if (rlen >= 2) { best_len = rlen; best_dist = 1; }
      }
      if (width > 1 && pos >= width && best_len < 4096) {
        int32_t up = pos - width;
        if (pixels[up] == p0 && pixels[up + 1] == p1) {
          int32_t rlen2 = vp8l_match_len(pixels + up, pixels + pos, max_l, 2);
          if (rlen2 > best_len) { best_len = rlen2; best_dist = width; }
        }
      }
      if (width > 2 && pos >= width - 1 && best_len < 4096) {
        int32_t up_r = pos - width + 1;
        if (pixels[up_r] == p0 && pixels[up_r + 1] == p1) {
          int32_t rlen_r = vp8l_match_len(pixels + up_r, pixels + pos, max_l, 2);
          if (rlen_r > best_len) { best_len = rlen_r; best_dist = width - 1; }
        }
      }
      if (width > 1 && pos >= width + 1 && best_len < 4096) {
        int32_t up_l = pos - width - 1;
        if (pixels[up_l] == p0 && pixels[up_l + 1] == p1) {
          int32_t rlen_l = vp8l_match_len(pixels + up_l, pixels + pos, max_l, 2);
          if (rlen_l > best_len) { best_len = rlen_l; best_dist = width + 1; }
        }
      }
      if (best_len < 64 && best_len < max_l) {
        int32_t mpos = head[h] - hbase;
        int32_t steps = 0;
        int32_t min_pos = (pos >= 32768) ? (pos - 32767) : 0;
        while (mpos >= min_pos && steps < max_chain) {
          int32_t dist = pos - mpos;
          if (dist > 0 &&
              pixels[mpos + best_len] == pixels[pos + best_len] &&
              pixels[mpos] == p0 && pixels[mpos + 1] == p1) {
            int32_t mlen = vp8l_match_len(pixels + mpos, pixels + pos, max_l, 2);
            if (mlen > best_len && (mlen >= 3 || (mlen == 2 && dist <= 120))) {
              best_len = mlen;
              best_dist = dist;
              if (best_len >= 128 || best_len >= max_l) break;
            }
          }
          mpos = chain[mpos & 32767] - hbase;
          steps++;
        }
      }
      chain[pos & 32767] = head[h];
      head[h] = hbase + pos;
    }

    if (best_len >= 2 && best_dist > 0) {
      int32_t lcode = vp8l_prefix_code_of_c(best_len);
      int32_t l_eb = (lcode < 4) ? 0 : ((lcode - 2) >> 1);
      int32_t l_ex = (lcode < 4) ? 0 : ((best_len - 1) & ((1 << l_eb) - 1));
      int32_t pcode = vp8l_dist_to_plane_c(width, best_dist);
      int32_t dcode = vp8l_prefix_code_of_c(pcode);
      int32_t d_eb = (dcode < 4) ? 0 : ((dcode - 2) >> 1);
      int32_t d_ex = (dcode < 4) ? 0 : ((pcode - 1) & ((1 << d_eb) - 1));
      int32_t sym = 256 + lcode;
      tok_sym[num_toks] = sym;
      tok_val[num_toks] = (uint32_t)l_ex;
      tok_ds[num_toks] = dcode;
      tok_de[num_toks] = d_ex;
      freq_g[sym]++;
      freq_d[dcode]++;
      num_toks++;
      if (use_cache) {
        if (best_dist == 1) {
          uint32_t v = pixels[pos];
          uint32_t ch = (0x1e35a7bdu * v) >> cache_shift;
          color_cache[ch] = v;
          cache_valid[ch] = 1;
        } else {
          for (int32_t k = 0; k < best_len; k++) {
            uint32_t v = pixels[pos + k];
            uint32_t ch = (0x1e35a7bdu * v) >> cache_shift;
            color_cache[ch] = v;
            cache_valid[ch] = 1;
          }
        }
      }
      if (max_chain > 8 && best_len <= 8) {
        for (int32_t k = 1; k < best_len && pos + k + 2 < total; k++) {
          int32_t h = vp8l_hash_pair_c(pixels[pos + k], pixels[pos + k + 1]);
          chain[(pos + k) & 32767] = head[h];
          head[h] = hbase + pos + k;
        }
      }
      pos += best_len;
    } else {
      uint32_t argb = pixels[pos];
      int32_t emitted = 0;
      if (use_cache) {
        uint32_t ch = (0x1e35a7bdu * argb) >> cache_shift;
        if (cache_valid[ch] && color_cache[ch] == argb) {
          int32_t sym = 280 + (int32_t)ch;
          tok_sym[num_toks++] = sym;
          freq_g[sym]++;
          emitted = 1;
        } else {
          color_cache[ch] = argb;
          cache_valid[ch] = 1;
        }
      }
      if (!emitted) {
        uint32_t a = argb >> 24, r = (argb >> 16) & 0xffu, g = (argb >> 8) & 0xffu, b = argb & 0xffu;
        tok_sym[num_toks] = (int32_t)g;
        tok_val[num_toks] = argb;
        freq_g[g]++;
        freq_r[r]++;
        freq_b[b]++;
        freq_a[a]++;
        num_toks++;
      }
      pos += 1;
    }
  }
  return num_toks;
}

/* =========================== Fused VP8 / VP8L / Anim Kernels =========================== */

#define VP8_BPS 32
#define VP8_B_PRED 4

static inline uint8_t avg2_u8_c(int32_t a, int32_t b) {
  return (uint8_t)((a + b + 1) >> 1);
}

static inline uint8_t avg3_u8_c(int32_t a, int32_t b, int32_t c) {
  return (uint8_t)((a + 2 * b + c + 2) >> 2);
}

static inline void pred4x4_c(int32_t mode, uint8_t *dst, int32_t off, int32_t stride) {
  uint8_t *p0 = dst + off;
  const uint8_t *top = p0 - stride;
  int32_t p = top[-1];
  int32_t a0 = top[0], a1 = top[1], a2 = top[2], a3 = top[3];
  int32_t l0 = p0[-1], l1 = p0[stride - 1], l2 = p0[stride * 2 - 1], l3 = p0[stride * 3 - 1];
  uint8_t *r0 = p0, *r1 = p0 + stride, *r2 = p0 + stride * 2, *r3 = p0 + stride * 3;
  switch (mode) {
    case 0: {
      uint8_t dc = (uint8_t)((a0 + a1 + a2 + a3 + l0 + l1 + l2 + l3 + 4) >> 3);
      uint32_t dc4 = (uint32_t)dc * 0x01010101u;
      memcpy(r0, &dc4, 4); memcpy(r1, &dc4, 4);
      memcpy(r2, &dc4, 4); memcpy(r3, &dc4, 4);
      break;
    }
    case 1: {
      int32_t b0 = l0 - p, b1 = l1 - p, b2 = l2 - p, b3 = l3 - p;
      r0[0] = clamp_u8_i(b0 + a0); r0[1] = clamp_u8_i(b0 + a1); r0[2] = clamp_u8_i(b0 + a2); r0[3] = clamp_u8_i(b0 + a3);
      r1[0] = clamp_u8_i(b1 + a0); r1[1] = clamp_u8_i(b1 + a1); r1[2] = clamp_u8_i(b1 + a2); r1[3] = clamp_u8_i(b1 + a3);
      r2[0] = clamp_u8_i(b2 + a0); r2[1] = clamp_u8_i(b2 + a1); r2[2] = clamp_u8_i(b2 + a2); r2[3] = clamp_u8_i(b2 + a3);
      r3[0] = clamp_u8_i(b3 + a0); r3[1] = clamp_u8_i(b3 + a1); r3[2] = clamp_u8_i(b3 + a2); r3[3] = clamp_u8_i(b3 + a3);
      break;
    }
    case 2: {
      int32_t a4 = top[4];
      r0[0] = avg3_u8_c(p, a0, a1); r0[1] = avg3_u8_c(a0, a1, a2);
      r0[2] = avg3_u8_c(a1, a2, a3); r0[3] = avg3_u8_c(a2, a3, a4);
      memcpy(r1, r0, 4); memcpy(r2, r0, 4); memcpy(r3, r0, 4);
      break;
    }
    case 3: {
      uint8_t h0 = avg3_u8_c(p, l0, l1), h1 = avg3_u8_c(l0, l1, l2);
      uint8_t h2 = avg3_u8_c(l1, l2, l3), h3 = avg3_u8_c(l2, l3, l3);
      memset(r0, h0, 4); memset(r1, h1, 4); memset(r2, h2, 4); memset(r3, h3, 4);
      break;
    }
    case 4: {
      int32_t a4 = top[4], a5 = top[5], a6 = top[6], a7 = top[7];
      uint8_t d0 = avg3_u8_c(a0, a1, a2), d1 = avg3_u8_c(a1, a2, a3), d2 = avg3_u8_c(a2, a3, a4);
      uint8_t d3 = avg3_u8_c(a3, a4, a5), d4 = avg3_u8_c(a4, a5, a6), d5 = avg3_u8_c(a5, a6, a7), d6 = avg3_u8_c(a6, a7, a7);
      r0[0] = d0; r0[1] = d1; r0[2] = d2; r0[3] = d3;
      r1[0] = d1; r1[1] = d2; r1[2] = d3; r1[3] = d4;
      r2[0] = d2; r2[1] = d3; r2[2] = d4; r2[3] = d5;
      r3[0] = d3; r3[1] = d4; r3[2] = d5; r3[3] = d6;
      break;
    }
    case 5: {
      uint8_t d0 = avg3_u8_c(l3, l2, l1), d1 = avg3_u8_c(l2, l1, l0), d2 = avg3_u8_c(l1, l0, p);
      uint8_t d3 = avg3_u8_c(l0, p, a0), d4 = avg3_u8_c(p, a0, a1), d5 = avg3_u8_c(a0, a1, a2), d6 = avg3_u8_c(a1, a2, a3);
      r0[0] = d3; r0[1] = d4; r0[2] = d5; r0[3] = d6;
      r1[0] = d2; r1[1] = d3; r1[2] = d4; r1[3] = d5;
      r2[0] = d1; r2[1] = d2; r2[2] = d3; r2[3] = d4;
      r3[0] = d0; r3[1] = d1; r3[2] = d2; r3[3] = d3;
      break;
    }
    case 6: {
      uint8_t v00 = avg2_u8_c(p, a0), v01 = avg2_u8_c(a0, a1), v02 = avg2_u8_c(a1, a2), v03 = avg2_u8_c(a2, a3);
      uint8_t v10 = avg3_u8_c(l0, p, a0), v11 = avg3_u8_c(p, a0, a1), v12 = avg3_u8_c(a0, a1, a2), v13 = avg3_u8_c(a1, a2, a3);
      uint8_t v20 = avg3_u8_c(l1, l0, p), v30 = avg3_u8_c(l2, l1, l0);
      r0[0] = v00; r0[1] = v01; r0[2] = v02; r0[3] = v03;
      r1[0] = v10; r1[1] = v11; r1[2] = v12; r1[3] = v13;
      r2[0] = v20; r2[1] = v00; r2[2] = v01; r2[3] = v02;
      r3[0] = v30; r3[1] = v10; r3[2] = v11; r3[3] = v12;
      break;
    }
    case 7: {
      int32_t a4 = top[4], a5 = top[5], a6 = top[6], a7 = top[7];
      uint8_t v00 = avg2_u8_c(a0, a1), v01 = avg2_u8_c(a1, a2), v02 = avg2_u8_c(a2, a3), v03 = avg2_u8_c(a3, a4);
      uint8_t v10 = avg3_u8_c(a0, a1, a2), v11 = avg3_u8_c(a1, a2, a3), v12 = avg3_u8_c(a2, a3, a4), v13 = avg3_u8_c(a3, a4, a5);
      r0[0] = v00; r0[1] = v01; r0[2] = v02; r0[3] = v03;
      r1[0] = v10; r1[1] = v11; r1[2] = v12; r1[3] = v13;
      r2[0] = v01; r2[1] = v02; r2[2] = v03; r2[3] = avg3_u8_c(a4, a5, a6);
      r3[0] = v11; r3[1] = v12; r3[2] = v13; r3[3] = avg3_u8_c(a5, a6, a7);
      break;
    }
    case 8: {
      uint8_t v00 = avg2_u8_c(l0, p), v01 = avg3_u8_c(l0, p, a0), v02 = avg3_u8_c(p, a0, a1), v03 = avg3_u8_c(a0, a1, a2);
      uint8_t v10 = avg2_u8_c(l1, l0), v11 = avg3_u8_c(l1, l0, p);
      uint8_t v20 = avg2_u8_c(l2, l1), v21 = avg3_u8_c(l2, l1, l0);
      uint8_t v30 = avg2_u8_c(l3, l2), v31 = avg3_u8_c(l3, l2, l1);
      r0[0] = v00; r0[1] = v01; r0[2] = v02; r0[3] = v03;
      r1[0] = v10; r1[1] = v11; r1[2] = v00; r1[3] = v01;
      r2[0] = v20; r2[1] = v21; r2[2] = v10; r2[3] = v11;
      r3[0] = v30; r3[1] = v31; r3[2] = v20; r3[3] = v21;
      break;
    }
    default: {
      uint8_t v00 = avg2_u8_c(l0, l1), v01 = avg3_u8_c(l0, l1, l2);
      uint8_t v10 = avg2_u8_c(l1, l2), v11 = avg3_u8_c(l1, l2, l3);
      uint8_t v20 = avg2_u8_c(l2, l3), v21 = avg3_u8_c(l2, l3, l3);
      uint8_t l3b = (uint8_t)l3;
      r0[0] = v00; r0[1] = v01; r0[2] = v10; r0[3] = v11;
      r1[0] = v10; r1[1] = v11; r1[2] = v20; r1[3] = v21;
      r2[0] = v20; r2[1] = v21; r2[2] = l3b; r2[3] = l3b;
      r3[0] = l3b; r3[1] = l3b; r3[2] = l3b; r3[3] = l3b;
      break;
    }
  }
}

static inline int32_t sse4x4_c(
    const uint8_t *a, int32_t a_off, int32_t as,
    const uint8_t *b, int32_t b_off, int32_t bs) {
  const uint8_t *pa = a + a_off, *pb = b + b_off;
  int32_t sum = 0;
  for (int r = 0; r < 4; r++) {
    int32_t d0 = (int32_t)pa[0] - (int32_t)pb[0];
    int32_t d1 = (int32_t)pa[1] - (int32_t)pb[1];
    int32_t d2 = (int32_t)pa[2] - (int32_t)pb[2];
    int32_t d3 = (int32_t)pa[3] - (int32_t)pb[3];
    sum += d0 * d0 + d1 * d1 + d2 * d2 + d3 * d3;
    pa += as; pb += bs;
  }
  return sum;
}

static inline void fwht4x4_c(const int32_t in_dc[16], int32_t out_dc[16]) {
  int32_t m[16];
  for (int r = 0; r < 4; r++) {
    int32_t d0 = in_dc[r * 4], d1 = in_dc[r * 4 + 1], d2 = in_dc[r * 4 + 2], d3 = in_dc[r * 4 + 3];
    int32_t a = d0 + d3, b = d1 + d2, c = d1 - d2, e = d0 - d3;
    m[r * 4 + 0] = a + b; m[r * 4 + 1] = c + e; m[r * 4 + 2] = a - b; m[r * 4 + 3] = e - c;
  }
  for (int c = 0; c < 4; c++) {
    int32_t ca = m[c] + m[12 + c], cb = m[4 + c] + m[8 + c];
    int32_t cc = m[4 + c] - m[8 + c], cd = m[c] - m[12 + c];
    out_dc[0 + c] = (ca + cb) >> 1;
    out_dc[4 + c] = (cc + cd) >> 1;
    out_dc[8 + c] = (ca - cb) >> 1;
    out_dc[12 + c] = (cd - cc) >> 1;
  }
}

static inline void iwht4x4_c(const int32_t in_dc[16], int32_t *out_blocks) {
  int32_t m[16];
  for (int c = 0; c < 4; c++) {
    int32_t d0 = in_dc[c], d1 = in_dc[4 + c], d2 = in_dc[8 + c], d3 = in_dc[12 + c];
    int32_t a = d0 + d3, b = d1 + d2, cc = d1 - d2, e = d0 - d3;
    m[0 + c] = a + b; m[4 + c] = cc + e; m[8 + c] = a - b; m[12 + c] = e - cc;
  }
  for (int r = 0; r < 4; r++) {
    int32_t m0 = m[r * 4], m1 = m[r * 4 + 1], m2 = m[r * 4 + 2], m3 = m[r * 4 + 3];
    int32_t ra = m0 + m3, rb = m1 + m2, rc = m1 - m2, rd = m0 - m3;
    out_blocks[(r * 4 + 0) * 16] = (ra + rb + 3) >> 3;
    out_blocks[(r * 4 + 1) * 16] = (rc + rd + 3) >> 3;
    out_blocks[(r * 4 + 2) * 16] = (ra - rb + 3) >> 3;
    out_blocks[(r * 4 + 3) * 16] = (rd - rc + 3) >> 3;
  }
}

void webp_vp8_filter_mb_row_c(
    uint8_t *y_cache, uint8_t *u_cache, uint8_t *v_cache,
    const int32_t *row_lf, const int32_t *lf_params,
    int32_t mb_w, int32_t mby, int32_t y_stride, int32_t uv_stride, int32_t simple) {
  const int32_t extra_y = 8, extra_uv = 5;
  for (int32_t mbx = 0; mbx < mb_w; mbx++) {
    int32_t meta = row_lf[mbx * 2];
    int32_t seg = meta & 3;
    int32_t is_b = (meta >> 2) & 1;
    int32_t do_sub = row_lf[mbx * 2 + 1] != 0;
    const int32_t *lp = lf_params + (seg * 2 + is_b) * 5;
    int32_t fl = lp[0];
    if (fl == 0) continue;
    int32_t interior = lp[1], hev = lp[2], mb_edge = lp[3], sub_edge = lp[4];
    int32_t x_y = mbx * 16 + 8;
    int32_t x_uv = mbx * 8 + 8;
    if (mbx > 0) {
      if (simple) {
        webp_simple_filter_h_edge_c(y_cache, extra_y * y_stride + x_y, y_stride, mb_edge);
      } else {
        webp_filter_h_edge_c(y_cache, extra_y * y_stride + x_y, y_stride, 16, 1, hev, interior, mb_edge);
        webp_filter_h_edge_c(u_cache, extra_uv * uv_stride + x_uv, uv_stride, 8, 1, hev, interior, mb_edge);
        webp_filter_h_edge_c(v_cache, extra_uv * uv_stride + x_uv, uv_stride, 8, 1, hev, interior, mb_edge);
      }
    }
    if (do_sub) {
      if (simple) {
        for (int32_t sx = 1; sx < 4; sx++) {
          webp_simple_filter_h_edge_c(y_cache, extra_y * y_stride + x_y + sx * 4, y_stride, sub_edge);
        }
      } else {
        for (int32_t sx = 1; sx < 4; sx++) {
          webp_filter_h_edge_c(y_cache, extra_y * y_stride + x_y + sx * 4, y_stride, 16, 0, hev, interior, sub_edge);
        }
        webp_filter_h_edge_c(u_cache, extra_uv * uv_stride + x_uv + 4, uv_stride, 8, 0, hev, interior, sub_edge);
        webp_filter_h_edge_c(v_cache, extra_uv * uv_stride + x_uv + 4, uv_stride, 8, 0, hev, interior, sub_edge);
      }
    }
    if (mby > 0) {
      if (simple) {
        webp_simple_filter_v_edge_c(y_cache, extra_y * y_stride + x_y, y_stride, mb_edge);
      } else {
        webp_filter_v_edge_c(y_cache, extra_y * y_stride + x_y, y_stride, 16, 1, hev, interior, mb_edge);
        webp_filter_v_edge_c(u_cache, extra_uv * uv_stride + x_uv, uv_stride, 8, 1, hev, interior, mb_edge);
        webp_filter_v_edge_c(v_cache, extra_uv * uv_stride + x_uv, uv_stride, 8, 1, hev, interior, mb_edge);
      }
    }
    if (do_sub) {
      if (simple) {
        for (int32_t sy = 1; sy < 4; sy++) {
          webp_simple_filter_v_edge_c(y_cache, (extra_y + sy * 4) * y_stride + x_y, y_stride, sub_edge);
        }
      } else {
        for (int32_t sy = 1; sy < 4; sy++) {
          webp_filter_v_edge_c(y_cache, (extra_y + sy * 4) * y_stride + x_y, y_stride, 16, 0, hev, interior, sub_edge);
        }
        webp_filter_v_edge_c(u_cache, (extra_uv + 4) * uv_stride + x_uv, uv_stride, 8, 0, hev, interior, sub_edge);
        webp_filter_v_edge_c(v_cache, (extra_uv + 4) * uv_stride + x_uv, uv_stride, 8, 0, hev, interior, sub_edge);
      }
    }
  }
}

void webp_vp8_encode_mb_c(
    int32_t mbx, int32_t mby, int32_t mb_w, int32_t try_i4, int32_t effort,
    int32_t lambda_i16, int32_t lambda_i4,
    const uint8_t *y_in, const uint8_t *u_in, const uint8_t *v_in,
    int32_t y_stride, int32_t uv_stride,
    uint8_t *y_top, int32_t y_top_len, uint8_t *u_top, uint8_t *v_top,
    uint8_t *y_left, uint8_t *u_left, uint8_t *v_left,
    const int32_t *qm, const int32_t *y1_sharpen, const int32_t *zero_sharpen,
    int32_t *y2_q, int32_t *y_q_blocks, int32_t *y_i4_q_blocks, int32_t *uv_q_blocks,
    int32_t *y1_nz, int32_t *y_i4_nz, int32_t *uv_nz, int32_t *y_i4_bmodes,
    int32_t *mb_res) {
  static const int32_t k_fixed_i16[4] = { 663, 872, 919, 919 };
  static const int32_t k_fixed_uv[4] = { 302, 439, 642, 984 };
  uint8_t y_work[17 * VP8_BPS], y_best[17 * VP8_BPS], y_i4_work[17 * VP8_BPS];
  uint8_t u_work[9 * VP8_BPS], v_work[9 * VP8_BPS];
  int32_t dct_tmp[16], dq_tmp[16], y_dc_in[16], y2_dct[16], y2_dq[16];
  int32_t y_dq_blocks[256], uv_dq_blocks[128];

  int32_t y_src_off = mby * 16 * y_stride + mbx * 16;
  int32_t uv_src_off = mby * 8 * uv_stride + mbx * 8;
  int32_t has_top = mby > 0 ? 1 : 0, has_left = mbx > 0 ? 1 : 0;

  /* Load Y borders */
  if (mby == 0) {
    memset(y_work, 0x7f, VP8_BPS);
  } else {
    int32_t top_off = mbx * 16;
    memcpy(y_work + 1, y_top + top_off, 16);
    if (mbx + 1 == mb_w) {
      memset(y_work + 17, y_top[top_off + 15], 15);
    } else {
      int32_t rem = y_top_len - (top_off + 16);
      int32_t copy_n = rem < 15 ? rem : 15;
      if (copy_n > 0) memcpy(y_work + 17, y_top + top_off + 16, (size_t)copy_n);
    }
  }
  for (int k = 17; k < 21; k++) {
    uint8_t v = y_work[k];
    y_work[4 * VP8_BPS + k] = v;
    y_work[8 * VP8_BPS + k] = v;
    y_work[12 * VP8_BPS + k] = v;
  }
  if (mbx == 0) {
    for (int r = 0; r < 16; r++) y_work[(r + 1) * VP8_BPS] = 0x81;
    y_work[0] = (mby == 0) ? 0x7f : 0x81;
  } else {
    for (int r = 0; r < 16; r++) y_work[(r + 1) * VP8_BPS] = y_left[r + 1];
    y_work[0] = (mby == 0) ? 0x7f : y_left[0];
  }

  /* Luma I16 mode selection */
  int32_t best_i16_mode = 0, best_i16_score = 0x7fffffff, last_i16_m = -1;
  for (int32_t m = 0; m < 4; m++) {
    if ((m == 1 && !has_top) || (m == 2 && !has_left) || (m == 3 && (!has_left || !has_top))) continue;
    webp_pred16x16_c(m, y_work, VP8_BPS + 1, VP8_BPS, has_top, has_left);
    last_i16_m = m;
    int32_t d = webp_sse16x16_c(y_in, y_src_off, y_stride, y_work, VP8_BPS + 1, VP8_BPS);
    int32_t score = d + ((k_fixed_i16[m] * lambda_i16) >> 10);
    if (score < best_i16_score) { best_i16_score = score; best_i16_mode = m; }
  }
  if (best_i16_mode != last_i16_m) {
    webp_pred16x16_c(best_i16_mode, y_work, VP8_BPS + 1, VP8_BPS, has_top, has_left);
  }
  memcpy(y_best, y_work, 17 * VP8_BPS);

  /* Transform & quantize I16 */
  int32_t y1_ac_mask = 0;
  for (int by = 0; by < 4; by++) {
    for (int bx = 0; bx < 4; bx++) {
      int i = by * 4 + bx;
      int32_t blk_off = VP8_BPS + 1 + by * 4 * VP8_BPS + bx * 4;
      int32_t src_blk = y_src_off + by * 4 * y_stride + bx * 4;
      webp_fdct4x4_c(y_in, src_blk, y_stride, y_work, blk_off, VP8_BPS, dct_tmp, 0);
      y_dc_in[i] = dct_tmp[0];
      dct_tmp[0] = 0;
      int32_t ac_nz = webp_quantize_block_c(
          dct_tmp, 0, qm[0], qm[1], qm[2], qm[3], qm[4], qm[5], y1_sharpen,
          y_q_blocks, i * 16, y_dq_blocks, i * 16);
      y1_nz[i] = ac_nz;
      if (ac_nz > 0) y1_ac_mask |= (1 << i);
    }
  }
  fwht4x4_c(y_dc_in, y2_dct);
  int32_t y2_nz = webp_quantize_block_c(
      y2_dct, 0, qm[6], qm[7], qm[8], qm[9], qm[10], qm[11], zero_sharpen,
      y2_q, 0, y2_dq, 0);
  if (y2_nz > 0) iwht4x4_c(y2_dq, y_dq_blocks);
  if (y2_nz > 0 || y1_ac_mask != 0) {
    for (int by = 0; by < 4; by++) {
      for (int bx = 0; bx < 4; bx++) {
        int i = by * 4 + bx;
        int32_t blk_off = VP8_BPS + 1 + by * 4 * VP8_BPS + bx * 4;
        if ((y1_ac_mask >> i) & 1) {
          webp_idct4x4_add_c(y_dq_blocks, i * 16, y_best, blk_off, VP8_BPS);
        } else if (y2_nz > 0 && y_dq_blocks[i * 16] != 0) {
          webp_idct4x4_dc_add_c(y_dq_blocks[i * 16], y_best, blk_off, VP8_BPS);
        }
      }
    }
  }

  int32_t chosen_ymode = best_i16_mode;
  if (try_i4) {
    int32_t i16_sse = webp_sse16x16_c(y_in, y_src_off, y_stride, y_best, VP8_BPS + 1, VP8_BPS);
    int32_t i16_rd = i16_sse + lambda_i16;
    memcpy(y_i4_work, y_work, 17 * VP8_BPS);
    int32_t i4_rd_total = 0;
    int32_t max_m = effort >= 4 ? 10 : 4;
    for (int by = 0; by < 4; by++) {
      for (int bx = 0; bx < 4; bx++) {
        int i = by * 4 + bx;
        int32_t blk_off = VP8_BPS + 1 + by * 4 * VP8_BPS + bx * 4;
        int32_t src_blk = y_src_off + by * 4 * y_stride + bx * 4;
        int32_t bm_best = 0, bm_best_score = 0x7fffffff;
        for (int32_t bm = 0; bm < max_m; bm++) {
          pred4x4_c(bm, y_i4_work, blk_off, VP8_BPS);
          int32_t d = sse4x4_c(y_in, src_blk, y_stride, y_i4_work, blk_off, VP8_BPS);
          int32_t sc = d + ((120 * lambda_i4) >> 4);
          if (sc < bm_best_score) { bm_best_score = sc; bm_best = bm; }
        }
        pred4x4_c(bm_best, y_i4_work, blk_off, VP8_BPS);
        webp_fdct4x4_c(y_in, src_blk, y_stride, y_i4_work, blk_off, VP8_BPS, dct_tmp, 0);
        int32_t nz = webp_quantize_block_c(
            dct_tmp, 0, qm[0], qm[1], qm[2], qm[3], qm[4], qm[5], y1_sharpen,
            y_i4_q_blocks, i * 16, dq_tmp, 0);
        y_i4_nz[i] = nz;
        if (nz > 1) {
          webp_idct4x4_add_c(dq_tmp, 0, y_i4_work, blk_off, VP8_BPS);
        } else if (nz == 1 && dq_tmp[0] != 0) {
          webp_idct4x4_dc_add_c(dq_tmp[0], y_i4_work, blk_off, VP8_BPS);
        }
        y_i4_bmodes[i] = bm_best;
        i4_rd_total += sse4x4_c(y_in, src_blk, y_stride, y_i4_work, blk_off, VP8_BPS) + nz * lambda_i4;
      }
    }
    if (i4_rd_total < i16_rd) {
      chosen_ymode = VP8_B_PRED;
      memcpy(y_best, y_i4_work, 17 * VP8_BPS);
    }
  }
  y_left[0] = y_top[mbx * 16 + 15];
  for (int r = 0; r < 16; r++) y_left[r + 1] = y_best[(r + 1) * VP8_BPS + 16];
  memcpy(y_top + mbx * 16, y_best + 16 * VP8_BPS + 1, 16);

  /* Load UV borders */
  if (mby == 0) {
    memset(u_work, 0x7f, VP8_BPS);
    memset(v_work, 0x7f, VP8_BPS);
  } else {
    memcpy(u_work + 1, u_top + mbx * 8, 8);
    memcpy(v_work + 1, v_top + mbx * 8, 8);
  }
  if (mbx == 0) {
    for (int r = 0; r < 8; r++) {
      u_work[(r + 1) * VP8_BPS] = 0x81;
      v_work[(r + 1) * VP8_BPS] = 0x81;
    }
    u_work[0] = (mby == 0) ? 0x7f : 0x81;
    v_work[0] = (mby == 0) ? 0x7f : 0x81;
  } else {
    for (int r = 0; r < 8; r++) {
      u_work[(r + 1) * VP8_BPS] = u_left[r + 1];
      v_work[(r + 1) * VP8_BPS] = v_left[r + 1];
    }
    u_work[0] = (mby == 0) ? 0x7f : u_left[0];
    v_work[0] = (mby == 0) ? 0x7f : v_left[0];
  }

  /* Chroma 8x8 mode selection */
  int32_t best_uv_mode = 0, best_uv_score = 0x7fffffff, last_uv_m = -1;
  for (int32_t m = 0; m < 4; m++) {
    if ((m == 1 && !has_top) || (m == 2 && !has_left) || (m == 3 && (!has_left || !has_top))) continue;
    webp_pred8x8_c(m, u_work, VP8_BPS + 1, VP8_BPS, has_top, has_left);
    webp_pred8x8_c(m, v_work, VP8_BPS + 1, VP8_BPS, has_top, has_left);
    last_uv_m = m;
    int32_t d = webp_sse8x8_c(u_in, uv_src_off, uv_stride, u_work, VP8_BPS + 1, VP8_BPS)
              + webp_sse8x8_c(v_in, uv_src_off, uv_stride, v_work, VP8_BPS + 1, VP8_BPS);
    int32_t score = d + ((k_fixed_uv[m] * lambda_i4) >> 4);
    if (score < best_uv_score) { best_uv_score = score; best_uv_mode = m; }
  }
  if (best_uv_mode != last_uv_m) {
    webp_pred8x8_c(best_uv_mode, u_work, VP8_BPS + 1, VP8_BPS, has_top, has_left);
    webp_pred8x8_c(best_uv_mode, v_work, VP8_BPS + 1, VP8_BPS, has_top, has_left);
  }
  for (int sub = 0; sub < 4; sub++) {
    int bx = (sub & 1) * 4, by = (sub >> 1) * 4;
    int32_t blk_off = VP8_BPS + 1 + by * VP8_BPS + bx;
    int32_t src_blk = uv_src_off + by * uv_stride + bx;
    int u_off = sub * 16, v_off = (4 + sub) * 16;

    webp_fdct4x4_c(u_in, src_blk, uv_stride, u_work, blk_off, VP8_BPS, dct_tmp, 0);
    int32_t unz = webp_quantize_block_c(
        dct_tmp, 0, qm[12], qm[13], qm[14], qm[15], qm[16], qm[17], zero_sharpen,
        uv_q_blocks, u_off, uv_dq_blocks, u_off);
    uv_nz[sub] = unz;
    if (unz > 1) {
      webp_idct4x4_add_c(uv_dq_blocks, u_off, u_work, blk_off, VP8_BPS);
    } else if (unz == 1 && uv_dq_blocks[u_off] != 0) {
      webp_idct4x4_dc_add_c(uv_dq_blocks[u_off], u_work, blk_off, VP8_BPS);
    }

    webp_fdct4x4_c(v_in, src_blk, uv_stride, v_work, blk_off, VP8_BPS, dct_tmp, 0);
    int32_t vnz = webp_quantize_block_c(
        dct_tmp, 0, qm[12], qm[13], qm[14], qm[15], qm[16], qm[17], zero_sharpen,
        uv_q_blocks, v_off, uv_dq_blocks, v_off);
    uv_nz[4 + sub] = vnz;
    if (vnz > 1) {
      webp_idct4x4_add_c(uv_dq_blocks, v_off, v_work, blk_off, VP8_BPS);
    } else if (vnz == 1 && uv_dq_blocks[v_off] != 0) {
      webp_idct4x4_dc_add_c(uv_dq_blocks[v_off], v_work, blk_off, VP8_BPS);
    }
  }
  u_left[0] = u_top[mbx * 8 + 7];
  v_left[0] = v_top[mbx * 8 + 7];
  for (int r = 0; r < 8; r++) {
    u_left[r + 1] = u_work[(r + 1) * VP8_BPS + 8];
    v_left[r + 1] = v_work[(r + 1) * VP8_BPS + 8];
  }
  memcpy(u_top + mbx * 8, u_work + 8 * VP8_BPS + 1, 8);
  memcpy(v_top + mbx * 8, v_work + 8 * VP8_BPS + 1, 8);

  mb_res[0] = chosen_ymode;
  mb_res[1] = best_uv_mode;
  mb_res[2] = y2_nz;
  mb_res[3] = y1_ac_mask;
}

int32_t webp_vp8_decode_mb_c(
    const uint8_t *data, int32_t end, int32_t *st_i32, uint64_t *st_u64,
    const int32_t *probs, const int32_t *dq_params,
    int32_t y_mode, int32_t uv_mode, int32_t coeffs_skipped,
    int32_t has_top, int32_t has_left, int32_t tnz_off,
    int32_t *top_nz, int32_t *left_nz, const int32_t *bmodes,
    int32_t *coeffs, int32_t *y2_dc,
    uint8_t *y_cache, int32_t y_base, int32_t y_stride,
    uint8_t *u_cache, uint8_t *v_cache, int32_t uv_base, int32_t uv_stride) {
  int32_t nz_y = 0, nz_uv = 0;
  if (coeffs_skipped) {
    memset(top_nz + tnz_off, 0, 32);
    memset(left_nz, 0, 32);
    if (y_mode != VP8_B_PRED) {
      top_nz[tnz_off + 8] = 0;
      left_nz[8] = 0;
    }
  } else {
    int32_t has_y2 = y_mode != VP8_B_PRED;
    int32_t y_plane_base, first_y;
    if (has_y2) {
      memset(y2_dc, 0, 64);
      int32_t cplx = top_nz[tnz_off + 8] + left_nz[8];
      int32_t y2_nz = webp_vp8_read_coeffs_c(
          data, end, st_i32, st_u64, probs, 1 * 17 * 33, 0, cplx,
          dq_params[2], dq_params[3], y2_dc, 0);
      int32_t y2_ctx = y2_nz > 0 ? 1 : 0;
      top_nz[tnz_off + 8] = y2_ctx;
      left_nz[8] = y2_ctx;
      if (y2_nz > 1) {
        iwht4x4_c(y2_dc, coeffs);
      } else if (y2_nz == 1) {
        int32_t dc0 = (y2_dc[0] + 3) >> 3;
        if (dc0 != 0) {
          for (int k = 0; k < 16; k++) coeffs[k * 16] = dc0;
        }
      }
      y_plane_base = 0; first_y = 1;
    } else {
      y_plane_base = 3 * 17 * 33; first_y = 0;
    }
    int32_t y_dq_dc = dq_params[0], y_dq_ac = dq_params[1];
    for (int by = 0; by < 4; by++) {
      int32_t lctx = left_nz[by];
      for (int bx = 0; bx < 4; bx++) {
        int i = by * 4 + bx;
        int32_t cplx = top_nz[tnz_off + bx] + lctx;
        int32_t nz = webp_vp8_read_coeffs_c(
            data, end, st_i32, st_u64, probs, y_plane_base, first_y, cplx,
            y_dq_dc, y_dq_ac, coeffs, i * 16);
        int32_t code = nz > 3 ? 3 : (nz > 1 ? 2 : (coeffs[i * 16] != 0 ? 1 : 0));
        nz_y |= (code << (i * 2));
        int32_t c = nz > first_y ? 1 : 0;
        lctx = c;
        top_nz[tnz_off + bx] = c;
      }
      left_nz[by] = lctx;
    }
    int32_t uv_dq_dc = dq_params[4], uv_dq_ac = dq_params[5];
    const int32_t uv_plane_base = 2 * 17 * 33;
    for (int ch = 0; ch < 2; ch++) {
      int32_t t_base = tnz_off + 4 + ch * 2;
      int32_t l_base = 4 + ch * 2;
      int blk_base = 16 + ch * 4, shift_base = ch * 4;
      for (int cy = 0; cy < 2; cy++) {
        int32_t lctx = left_nz[l_base + cy];
        for (int cx = 0; cx < 2; cx++) {
          int sub = cy * 2 + cx;
          int32_t cplx = top_nz[t_base + cx] + lctx;
          int32_t nz = webp_vp8_read_coeffs_c(
              data, end, st_i32, st_u64, probs, uv_plane_base, 0, cplx,
              uv_dq_dc, uv_dq_ac, coeffs, (blk_base + sub) * 16);
          int32_t code = nz > 3 ? 3 : (nz > 1 ? 2 : (coeffs[(blk_base + sub) * 16] != 0 ? 1 : 0));
          nz_uv |= (code << ((shift_base + sub) * 2));
          int32_t c = nz > 0 ? 1 : 0;
          lctx = c;
          top_nz[t_base + cx] = c;
        }
        left_nz[l_base + cy] = lctx;
      }
    }
    if (st_i32[3] != 0) return -1;
  }

  /* Reconstruct luma */
  if (y_mode != VP8_B_PRED) {
    webp_pred16x16_c(y_mode, y_cache, y_base, y_stride, has_top, has_left);
    if (nz_y != 0) {
      for (int by = 0; by < 4; by++) {
        for (int bx = 0; bx < 4; bx++) {
          int i = by * 4 + bx;
          int32_t code = (nz_y >> (i * 2)) & 3;
          if (code == 0) continue;
          int32_t dst_off = y_base + by * 4 * y_stride + bx * 4;
          if (code == 1) {
            webp_idct4x4_dc_add_c(coeffs[i * 16], y_cache, dst_off, y_stride);
            coeffs[i * 16] = 0;
          } else {
            webp_idct4x4_add_c(coeffs, i * 16, y_cache, dst_off, y_stride);
            memset(coeffs + i * 16, 0, 64);
          }
        }
      }
    }
  } else {
    for (int by = 0; by < 4; by++) {
      for (int bx = 0; bx < 4; bx++) {
        int i = by * 4 + bx;
        int32_t dst_off = y_base + by * 4 * y_stride + bx * 4;
        pred4x4_c(bmodes[i], y_cache, dst_off, y_stride);
        int32_t code = (nz_y >> (i * 2)) & 3;
        if (code == 1) {
          webp_idct4x4_dc_add_c(coeffs[i * 16], y_cache, dst_off, y_stride);
          coeffs[i * 16] = 0;
        } else if (code >= 2) {
          webp_idct4x4_add_c(coeffs, i * 16, y_cache, dst_off, y_stride);
          memset(coeffs + i * 16, 0, 64);
        }
      }
    }
  }

  /* Reconstruct chroma */
  webp_pred8x8_c(uv_mode, u_cache, uv_base, uv_stride, has_top, has_left);
  webp_pred8x8_c(uv_mode, v_cache, uv_base, uv_stride, has_top, has_left);
  if (nz_uv != 0) {
    for (int sub = 0; sub < 4; sub++) {
      int bx = (sub & 1) * 4, by = (sub >> 1) * 4;
      int32_t dst_off = uv_base + by * uv_stride + bx;
      int32_t u_code = (nz_uv >> (sub * 2)) & 3;
      if (u_code == 1) {
        webp_idct4x4_dc_add_c(coeffs[(16 + sub) * 16], u_cache, dst_off, uv_stride);
        coeffs[(16 + sub) * 16] = 0;
      } else if (u_code >= 2) {
        webp_idct4x4_add_c(coeffs, (16 + sub) * 16, u_cache, dst_off, uv_stride);
        memset(coeffs + (16 + sub) * 16, 0, 64);
      }
      int32_t v_code = (nz_uv >> ((4 + sub) * 2)) & 3;
      if (v_code == 1) {
        webp_idct4x4_dc_add_c(coeffs[(20 + sub) * 16], v_cache, dst_off, uv_stride);
        coeffs[(20 + sub) * 16] = 0;
      } else if (v_code >= 2) {
        webp_idct4x4_add_c(coeffs, (20 + sub) * 16, v_cache, dst_off, uv_stride);
        memset(coeffs + (20 + sub) * 16, 0, 64);
      }
    }
  }
  return (nz_y | nz_uv) != 0 ? 1 : 0;
}

void webp_vp8l_enc_apply_predictor_c(
    const uint32_t *src, uint32_t *dst, int32_t width, int32_t height,
    int32_t bits, int32_t txsize, const uint32_t *modes) {
  if (width <= 0 || height <= 0) return;
  dst[0] = vp8l_sub_px(src[0], 0xff000000u);
  webp_vp8l_enc_pred_mode1_span_c(src, dst, 0, 1, width);
  int32_t tile_w = 1 << bits;
  for (int32_t y = 1; y < height; y++) {
    int32_t row = y * width, prev = (y - 1) * width;
    int32_t trow = (y >> bits) * txsize;
    dst[row] = vp8l_sub_px(src[row], src[prev]);
    int32_t x = 1;
    while (x < width) {
      int32_t mode = (int32_t)((modes[trow + (x >> bits)] >> 8) & 0x0fu);
      int32_t block_end = ((x >> bits) + 1) * tile_w;
      if (block_end > width) block_end = width;
      if (mode == 0) { webp_vp8l_enc_pred_mode0_span_c(src, dst, row, x, block_end); x = block_end; }
      else if (mode == 1) { webp_vp8l_enc_pred_mode1_span_c(src, dst, row, x, block_end); x = block_end; }
      else if (mode == 2) { webp_vp8l_enc_pred_mode2_span_c(src, dst, row, prev, x, block_end); x = block_end; }
      else if (mode == 7) { webp_vp8l_enc_pred_mode7_span_c(src, dst, row, prev, x, block_end); x = block_end; }
      else if (mode == 11) { webp_vp8l_enc_pred_mode11_span_c(src, dst, row, prev, x, block_end); x = block_end; }
      else if (mode == 12) { webp_vp8l_enc_pred_mode12_span_c(src, dst, row, prev, x, block_end); x = block_end; }
      else {
        uint32_t left = src[row + x - 1], tl = src[prev + x - 1];
        for (; x < block_end; x++) {
          uint32_t cur = src[row + x], top = src[prev + x];
          uint32_t tr = (x + 1 < width) ? src[prev + x + 1] : src[row];
          uint32_t pred = vp8l_pred_mode_c(mode, left, top, tl, tr);
          dst[row + x] = vp8l_sub_px(cur, pred);
          left = cur; tl = top;
        }
      }
    }
  }
}

void webp_vp8l_write_tokens_c(
    int32_t num_toks, const int32_t *tok_sym, const uint32_t *tok_val,
    const int32_t *tok_ds, const int32_t *tok_de,
    const int32_t *len_g, const uint32_t *code_g,
    const int32_t *len_r, const uint32_t *code_r,
    const int32_t *len_b, const uint32_t *code_b,
    const int32_t *len_a, const uint32_t *code_a,
    const int32_t *len_d, const uint32_t *code_d,
    uint8_t *out_buf, int32_t *st_i32, uint64_t *st_u64) {
  int32_t out_pos = st_i32[0], used = st_i32[1];
  uint64_t acc = st_u64[0];
  for (int32_t t = 0; t < num_toks; t++) {
    int32_t sym = tok_sym[t];
    acc |= ((uint64_t)code_g[sym] << used);
    used += len_g[sym];
    if (used >= 32) {
      uint32_t w = (uint32_t)acc;
      memcpy(out_buf + out_pos, &w, 4);
      out_pos += 4; acc >>= 32; used -= 32;
    }
    if (sym < 256) {
      uint32_t argb = tok_val[t];
      uint32_t r = (argb >> 16) & 0xffu, b = argb & 0xffu, a = argb >> 24;
      acc |= ((uint64_t)code_r[r] << used);
      used += len_r[r];
      acc |= ((uint64_t)code_b[b] << used);
      used += len_b[b];
      if (used >= 32) {
        uint32_t w = (uint32_t)acc;
        memcpy(out_buf + out_pos, &w, 4);
        out_pos += 4; acc >>= 32; used -= 32;
      }
      acc |= ((uint64_t)code_a[a] << used);
      used += len_a[a];
      if (used >= 32) {
        uint32_t w = (uint32_t)acc;
        memcpy(out_buf + out_pos, &w, 4);
        out_pos += 4; acc >>= 32; used -= 32;
      }
    } else if (sym < 280) {
      int32_t lcode = sym - 256;
      if (lcode >= 4) {
        int32_t l_eb = (lcode - 2) >> 1;
        acc |= (((uint64_t)tok_val[t] & ((1ull << l_eb) - 1ull)) << used);
        used += l_eb;
      }
      int32_t dcode = tok_ds[t];
      acc |= ((uint64_t)code_d[dcode] << used);
      used += len_d[dcode];
      if (used >= 32) {
        uint32_t w = (uint32_t)acc;
        memcpy(out_buf + out_pos, &w, 4);
        out_pos += 4; acc >>= 32; used -= 32;
      }
      if (dcode >= 4) {
        int32_t d_eb = (dcode - 2) >> 1;
        acc |= (((uint64_t)(uint32_t)tok_de[t] & ((1ull << d_eb) - 1ull)) << used);
        used += d_eb;
        if (used >= 32) {
          uint32_t w = (uint32_t)acc;
          memcpy(out_buf + out_pos, &w, 4);
          out_pos += 4; acc >>= 32; used -= 32;
        }
      }
    }
  }
  st_i32[0] = out_pos;
  st_i32[1] = used;
  st_u64[0] = acc;
}

int32_t webp_vp8l_decode_multi_group_c(
    const uint8_t *br_data, int32_t br_end, int32_t *br_i32, uint64_t *br_u64,
    int32_t cur_width, int32_t packed_total,
    int32_t use_color_cache, int32_t cache_shift, int32_t color_cache_size,
    uint32_t *color_cache, uint32_t *pixels,
    int32_t huffman_bits, int32_t huff_xsize, const uint32_t *huff_image,
    const int32_t *tbl_flat, const int32_t *grp_meta) {
  int32_t br_pos = br_i32[0], br_bits = br_i32[1];
  uint64_t br_buf = br_u64[0];
  int32_t mask = (1 << huffman_bits) - 1;
  int32_t pos = 0, x = 0, y = 0;
  const int32_t *cur_meta = grp_meta;
  while (pos < packed_total) {
    if ((x & mask) == 0) {
      int32_t tid = (int32_t)((huff_image[(y >> huffman_bits) * huff_xsize + (x >> huffman_bits)] >> 8) & 0xffffu);
      cur_meta = grp_meta + tid * 15;
    }
    int32_t sym;
    if (cur_meta[1]) {
      sym = cur_meta[2];
    } else {
      int32_t rc = vp8l_huff_read(br_data, br_end, &br_buf, &br_bits, &br_pos, tbl_flat + cur_meta[0], &sym);
      if (rc) return rc;
    }
    if (sym < 256) {
      int32_t r, b, a;
      if (!cur_meta[4] || !cur_meta[7] || !cur_meta[10]) {
        if (br_bits < 45) vp8l_br_fill_c(br_data, br_end, &br_buf, &br_bits, &br_pos);
      }
      if (cur_meta[4]) { r = cur_meta[5]; } else {
        int32_t rc = br_bits >= 15
            ? vp8l_huff_read_nofill(&br_buf, &br_bits, tbl_flat + cur_meta[3], &r)
            : vp8l_huff_read(br_data, br_end, &br_buf, &br_bits, &br_pos, tbl_flat + cur_meta[3], &r);
        if (rc) return rc;
      }
      if (cur_meta[7]) { b = cur_meta[8]; } else {
        int32_t rc = br_bits >= 15
            ? vp8l_huff_read_nofill(&br_buf, &br_bits, tbl_flat + cur_meta[6], &b)
            : vp8l_huff_read(br_data, br_end, &br_buf, &br_bits, &br_pos, tbl_flat + cur_meta[6], &b);
        if (rc) return rc;
      }
      if (cur_meta[10]) { a = cur_meta[11]; } else {
        int32_t rc = br_bits >= 15
            ? vp8l_huff_read_nofill(&br_buf, &br_bits, tbl_flat + cur_meta[9], &a)
            : vp8l_huff_read(br_data, br_end, &br_buf, &br_bits, &br_pos, tbl_flat + cur_meta[9], &a);
        if (rc) return rc;
      }
      uint32_t argb = ((uint32_t)a << 24) | ((uint32_t)r << 16) | ((uint32_t)sym << 8) | (uint32_t)b;
      pixels[pos++] = argb;
      if (use_color_cache) color_cache[(0x1e35a7bdu * argb) >> cache_shift] = argb;
      if (++x == cur_width) { x = 0; y++; }
    } else if (sym < 280) {
      int32_t lcode = sym - 256, length;
      if (lcode < 4) { length = lcode + 1; } else {
        int32_t eb = (lcode - 2) >> 1;
        if (eb > 24) return 2;
        if (br_bits < eb) vp8l_br_fill_c(br_data, br_end, &br_buf, &br_bits, &br_pos);
        if (br_bits < eb) return 1;
        int32_t extra = (int32_t)(br_buf & ((1ull << eb) - 1ull));
        br_buf >>= eb; br_bits -= eb;
        length = ((2 + (lcode & 1)) << eb) + extra + 1;
      }
      int32_t dist_sym;
      if (cur_meta[13]) { dist_sym = cur_meta[14]; } else {
        int32_t rc = vp8l_huff_read(br_data, br_end, &br_buf, &br_bits, &br_pos, tbl_flat + cur_meta[12], &dist_sym);
        if (rc) return rc;
      }
      int32_t dist_code;
      if (dist_sym < 4) { dist_code = dist_sym + 1; } else {
        int32_t eb = (dist_sym - 2) >> 1;
        if (eb > 24) return 2;
        if (br_bits < eb) vp8l_br_fill_c(br_data, br_end, &br_buf, &br_bits, &br_pos);
        if (br_bits < eb) return 1;
        int32_t extra = (int32_t)(br_buf & ((1ull << eb) - 1ull));
        br_buf >>= eb; br_bits -= eb;
        dist_code = ((2 + (dist_sym & 1)) << eb) + extra + 1;
      }
      int32_t dist = vp8l_plane_to_dist_c(cur_width, dist_code);
      if (pos + length > packed_total || dist > pos) return 2;
      int32_t src_base = pos - dist;
      if (dist == 1) {
        uint32_t v = pixels[src_base];
        for (int32_t k = 0; k < length; k++) pixels[pos + k] = v;
        if (use_color_cache) color_cache[(0x1e35a7bdu * v) >> cache_shift] = v;
      } else if (use_color_cache) {
        for (int32_t k = 0; k < length; k++) {
          uint32_t v = pixels[src_base + k];
          pixels[pos + k] = v;
          color_cache[(0x1e35a7bdu * v) >> cache_shift] = v;
        }
      } else if (dist >= length) {
        memcpy(pixels + pos, pixels + src_base, (size_t)length * 4);
      } else {
        for (int32_t k = 0; k < length; k++) pixels[pos + k] = pixels[src_base + k];
      }
      pos += length;
      if (pos < packed_total) {
        int32_t old_tx = x >> huffman_bits, old_ty = y >> huffman_bits;
        if (x + length < cur_width) { x += length; } else { x = pos % cur_width; y = pos / cur_width; }
        int32_t new_tx = x >> huffman_bits, new_ty = y >> huffman_bits;
        if (new_ty != old_ty || new_tx != old_tx) {
          int32_t tid = (int32_t)((huff_image[new_ty * huff_xsize + new_tx] >> 8) & 0xffffu);
          cur_meta = grp_meta + tid * 15;
        }
      }
    } else {
      int32_t cidx = sym - 280;
      if (cidx >= color_cache_size) return 2;
      pixels[pos++] = color_cache[cidx];
      if (++x == cur_width) { x = 0; y++; }
    }
  }
  br_i32[0] = br_pos; br_i32[1] = br_bits; br_u64[0] = br_buf;
  return 0;
}

void webp_anim_diff_bbox_rgba_c(
    const uint8_t *pixels, uint8_t *prev, int32_t w, int32_t h, int32_t *res4) {
  int32_t min_x = w, min_y = h, max_x = -1, max_y = -1;
  int32_t row_bytes = w * 4;
  for (int32_t y = 0; y < h; y++) {
    const uint32_t *sp = (const uint32_t *)(pixels + y * row_bytes);
    const uint32_t *pp = (const uint32_t *)(prev + y * row_bytes);
    int32_t x = 0, row_diff = 0;
    while (x < min_x) {
      if (sp[x] != pp[x]) {
        min_x = x;
        if (x > max_x) max_x = x;
        row_diff = 1;
        break;
      }
      x++;
    }
    if (max_x < 0) continue;
    int32_t rx = w - 1;
    while (rx > max_x) {
      if (sp[rx] != pp[rx]) {
        max_x = rx;
        row_diff = 1;
        break;
      }
      rx--;
    }
    if (!row_diff) {
      if (memcmp(sp + min_x, pp + min_x, (size_t)(max_x - min_x + 1) * 4) != 0) {
        row_diff = 1;
      }
    }
    if (row_diff) {
      if (y < min_y) min_y = y;
      max_y = y;
    }
  }
  if (max_x >= 0) {
    int32_t fx = min_x & -2, fy = min_y & -2;
    int32_t fw = max_x - fx + 1, fh = max_y - fy + 1;
    for (int32_t y = fy; y < fy + fh; y++) {
      memcpy(prev + (y * w + fx) * 4, pixels + (y * w + fx) * 4, (size_t)fw * 4);
    }
    res4[0] = fx; res4[1] = fy; res4[2] = fw; res4[3] = fh;
  } else {
    res4[0] = 0; res4[1] = 0; res4[2] = 0; res4[3] = 0;
  }
}

void webp_anim_blend_rect_c(
    const uint8_t *src, uint8_t *canvas, int32_t cw,
    int32_t fx, int32_t fy, int32_t fw, int32_t fh, int32_t dst_is_rgba) {
  if (dst_is_rgba) {
    for (int32_t r = 0; r < fh; r++) {
      const uint8_t *sp = src + r * fw * 4;
      uint8_t *dp = canvas + ((fy + r) * cw + fx) * 4;
      for (int32_t x = 0; x < fw; x++, sp += 4, dp += 4) {
        uint8_t sa = sp[3];
        if (sa == 255) {
          memcpy(dp, sp, 4);
        } else if (sa > 0) {
          int32_t da = dp[3], inv_sa = 255 - sa;
          int32_t da_scaled = (da * inv_sa + 127) / 255;
          int32_t out_a = sa + da_scaled;
          if (out_a == 0) {
            memset(dp, 0, 4);
          } else {
            dp[0] = (uint8_t)((sp[0] * sa + dp[0] * da_scaled + out_a / 2) / out_a);
            dp[1] = (uint8_t)((sp[1] * sa + dp[1] * da_scaled + out_a / 2) / out_a);
            dp[2] = (uint8_t)((sp[2] * sa + dp[2] * da_scaled + out_a / 2) / out_a);
            dp[3] = (uint8_t)out_a;
          }
        }
      }
    }
  } else {
    for (int32_t r = 0; r < fh; r++) {
      const uint8_t *sp = src + r * fw * 4;
      uint8_t *dp = canvas + ((fy + r) * cw + fx) * 3;
      for (int32_t x = 0; x < fw; x++, sp += 4, dp += 3) {
        int32_t a = sp[3];
        if (a == 255) {
          dp[0] = sp[0]; dp[1] = sp[1]; dp[2] = sp[2];
        } else if (a > 0) {
          int32_t inv_a = 255 - a;
          dp[0] = (uint8_t)((sp[0] * a + dp[0] * inv_a + 127) / 255);
          dp[1] = (uint8_t)((sp[1] * a + dp[1] * inv_a + 127) / 255);
          dp[2] = (uint8_t)((sp[2] * a + dp[2] * inv_a + 127) / 255);
        }
      }
    }
  }
}
