#include <stdint.h>
#include <stddef.h>
#include <string.h>
#include <moonbit.h>

#if defined(__aarch64__)
#include <arm_neon.h>
#elif defined(__x86_64__)
#include <immintrin.h>
#endif

#define CHUNK_LEN 1024
#define BLOCK_LEN 64
#define CHUNK_START 1U
#define CHUNK_END 2U
#define PARENT 4U
#define ROOT 8U
#define STACK_MAX 54

static const uint32_t B3_IV[8] = {
  0x6A09E667U, 0xBB67AE85U, 0x3C6EF372U, 0xA54FF53AU,
  0x510E527FU, 0x9B05688CU, 0x1F83D9ABU, 0x5BE0CD19U
};

static inline uint32_t rotr32(uint32_t x, int n) {
  return (x >> n) | (x << (32 - n));
}

static inline void wr32_le(uint8_t *p, uint32_t v) {
  memcpy(p, &v, 4);
}

static inline void g_scalar(
    uint32_t *state, int a, int b, int c, int d, uint32_t mx, uint32_t my) {
  state[a] = state[a] + state[b] + mx;
  state[d] = rotr32(state[d] ^ state[a], 16);
  state[c] = state[c] + state[d];
  state[b] = rotr32(state[b] ^ state[c], 12);
  state[a] = state[a] + state[b] + my;
  state[d] = rotr32(state[d] ^ state[a], 8);
  state[c] = state[c] + state[d];
  state[b] = rotr32(state[b] ^ state[c], 7);
}

static inline void compress_scalar_rounds(
    const uint32_t cv[8], const uint32_t m_in[16],
    uint64_t counter, uint32_t block_len, uint32_t flags, uint32_t s[16]) {
  for (int i = 0; i < 8; i++) s[i] = cv[i];
  s[8] = B3_IV[0]; s[9] = B3_IV[1]; s[10] = B3_IV[2]; s[11] = B3_IV[3];
  s[12] = (uint32_t)counter; s[13] = (uint32_t)(counter >> 32);
  s[14] = block_len; s[15] = flags;
  uint32_t m[16];
  memcpy(m, m_in, 64);
  for (int r = 0; r < 7; r++) {
    g_scalar(s, 0, 4, 8, 12, m[0], m[1]);
    g_scalar(s, 1, 5, 9, 13, m[2], m[3]);
    g_scalar(s, 2, 6, 10, 14, m[4], m[5]);
    g_scalar(s, 3, 7, 11, 15, m[6], m[7]);
    g_scalar(s, 0, 5, 10, 15, m[8], m[9]);
    g_scalar(s, 1, 6, 11, 12, m[10], m[11]);
    g_scalar(s, 2, 7, 8, 13, m[12], m[13]);
    g_scalar(s, 3, 4, 9, 14, m[14], m[15]);
    if (r < 6) {
      uint32_t t[16] = {
        m[2], m[6], m[3], m[10], m[7], m[0], m[4], m[13],
        m[1], m[11], m[12], m[5], m[9], m[14], m[15], m[8]
      };
      memcpy(m, t, 64);
    }
  }
}

static inline void compress_full_scalar(
    const uint32_t cv[8], const uint32_t m_in[16],
    uint64_t counter, uint32_t block_len, uint32_t flags, uint32_t out16[16]) {
  uint32_t s[16];
  compress_scalar_rounds(cv, m_in, counter, block_len, flags, s);
  for (int i = 0; i < 8; i++) {
    out16[i] = s[i] ^ s[i + 8];
    out16[i + 8] = s[i + 8] ^ cv[i];
  }
}

static inline void compress_cv_scalar(
    const uint32_t cv[8], const uint32_t m[16],
    uint64_t counter, uint32_t block_len, uint32_t flags, uint32_t out8[8]) {
  uint32_t s[16];
  compress_scalar_rounds(cv, m, counter, block_len, flags, s);
  for (int i = 0; i < 8; i++) out8[i] = s[i] ^ s[i + 8];
}

static void chunk_cv_scalar(
    const uint8_t *p, int32_t len, uint64_t counter,
    const uint32_t key_cv[8], uint32_t flags_extra, int is_root, uint32_t out8[8]) {
  uint32_t cv[8];
  memcpy(cv, key_cv, 32);
  int32_t n_blocks = len == 0 ? 1 : (len + BLOCK_LEN - 1) / BLOCK_LEN;
  for (int32_t b = 0; b < n_blocks; b++) {
    int32_t blen = (b + 1 == n_blocks) ? (len - b * BLOCK_LEN) : BLOCK_LEN;
    uint32_t m[16] = {0};
    if (blen == BLOCK_LEN) {
      memcpy(m, p + b * BLOCK_LEN, BLOCK_LEN);
    } else if (blen > 0) {
      memcpy(m, p + b * BLOCK_LEN, (size_t)blen);
    }
    uint32_t fl = flags_extra;
    if (b == 0) fl |= CHUNK_START;
    if (b + 1 == n_blocks) {
      fl |= CHUNK_END;
      if (is_root) fl |= ROOT;
    }
    compress_cv_scalar(cv, m, counter, (uint32_t)blen, fl, cv);
  }
  memcpy(out8, cv, 32);
}

#if defined(__aarch64__)
static const uint8_t NEON_ROR8_TBL[16] = {
  1, 2, 3, 0, 5, 6, 7, 4, 9, 10, 11, 8, 13, 14, 15, 12
};

static inline uint32x4_t neon_ror16(uint32x4_t x) {
  return vreinterpretq_u32_u16(vrev32q_u16(vreinterpretq_u16_u32(x)));
}

static inline uint32x4_t neon_ror12(uint32x4_t x) {
  return vsliq_n_u32(vshrq_n_u32(x, 12), x, 20);
}

static inline uint32x4_t neon_ror8(uint32x4_t x, uint8x16_t tbl) {
  return vreinterpretq_u32_u8(vqtbl1q_u8(vreinterpretq_u8_u32(x), tbl));
}

static inline uint32x4_t neon_ror7(uint32x4_t x) {
  return vsliq_n_u32(vshrq_n_u32(x, 7), x, 25);
}

static inline void neon_transpose4(
    uint32x4_t r0, uint32x4_t r1, uint32x4_t r2, uint32x4_t r3, uint32x4_t *dst) {
  uint32x4_t ab0 = vtrn1q_u32(r0, r1), ab1 = vtrn2q_u32(r0, r1);
  uint32x4_t cd0 = vtrn1q_u32(r2, r3), cd1 = vtrn2q_u32(r2, r3);
  dst[0] = vreinterpretq_u32_u64(vtrn1q_u64(vreinterpretq_u64_u32(ab0), vreinterpretq_u64_u32(cd0)));
  dst[1] = vreinterpretq_u32_u64(vtrn1q_u64(vreinterpretq_u64_u32(ab1), vreinterpretq_u64_u32(cd1)));
  dst[2] = vreinterpretq_u32_u64(vtrn2q_u64(vreinterpretq_u64_u32(ab0), vreinterpretq_u64_u32(cd0)));
  dst[3] = vreinterpretq_u32_u64(vtrn2q_u64(vreinterpretq_u64_u32(ab1), vreinterpretq_u64_u32(cd1)));
}

#define NEON_G(v, a, b, c, d, mx, my, r8tbl) \
  do { \
    v[a] = vaddq_u32(v[a], vaddq_u32(v[b], mx)); \
    v[d] = neon_ror16(veorq_u32(v[d], v[a])); \
    v[c] = vaddq_u32(v[c], v[d]); \
    v[b] = neon_ror12(veorq_u32(v[b], v[c])); \
    v[a] = vaddq_u32(v[a], vaddq_u32(v[b], my)); \
    v[d] = neon_ror8(veorq_u32(v[d], v[a]), r8tbl); \
    v[c] = vaddq_u32(v[c], v[d]); \
    v[b] = neon_ror7(veorq_u32(v[b], v[c])); \
  } while (0)

#define NEON_ROUND(v, m, r8tbl) \
  do { \
    NEON_G(v, 0, 4, 8, 12, m[0], m[1], r8tbl); \
    NEON_G(v, 1, 5, 9, 13, m[2], m[3], r8tbl); \
    NEON_G(v, 2, 6, 10, 14, m[4], m[5], r8tbl); \
    NEON_G(v, 3, 7, 11, 15, m[6], m[7], r8tbl); \
    NEON_G(v, 0, 5, 10, 15, m[8], m[9], r8tbl); \
    NEON_G(v, 1, 6, 11, 12, m[10], m[11], r8tbl); \
    NEON_G(v, 2, 7, 8, 13, m[12], m[13], r8tbl); \
    NEON_G(v, 3, 4, 9, 14, m[14], m[15], r8tbl); \
  } while (0)

#define NEON_PERMUTE(m) \
  do { \
    uint32x4_t t0=m[2],t1=m[6],t2=m[3],t3=m[10],t4=m[7],t5=m[0],t6=m[4],t7=m[13]; \
    uint32x4_t t8=m[1],t9=m[11],t10=m[12],t11=m[5],t12=m[9],t13=m[14],t14=m[15],t15=m[8]; \
    m[0]=t0;m[1]=t1;m[2]=t2;m[3]=t3;m[4]=t4;m[5]=t5;m[6]=t6;m[7]=t7; \
    m[8]=t8;m[9]=t9;m[10]=t10;m[11]=t11;m[12]=t12;m[13]=t13;m[14]=t14;m[15]=t15; \
  } while (0)

static void compress_4_chunks_neon(
    const uint8_t *p, uint64_t start_counter, const uint32_t key_cv[8],
    uint32_t flags_extra, uint32_t *out) {
  uint8x16_t r8tbl = vld1q_u8(NEON_ROR8_TBL);
  uint32x4_t cv[8];
  for (int i = 0; i < 8; i++) cv[i] = vdupq_n_u32(key_cv[i]);
  uint32_t clo_arr[4] = {
    (uint32_t)start_counter, (uint32_t)(start_counter + 1),
    (uint32_t)(start_counter + 2), (uint32_t)(start_counter + 3)
  };
  uint32_t chi_arr[4] = {
    (uint32_t)(start_counter >> 32), (uint32_t)((start_counter + 1) >> 32),
    (uint32_t)((start_counter + 2) >> 32), (uint32_t)((start_counter + 3) >> 32)
  };
  uint32x4_t cnt_lo = vld1q_u32(clo_arr), cnt_hi = vld1q_u32(chi_arr);
  uint32x4_t iv0 = vdupq_n_u32(B3_IV[0]), iv1 = vdupq_n_u32(B3_IV[1]);
  uint32x4_t iv2 = vdupq_n_u32(B3_IV[2]), iv3 = vdupq_n_u32(B3_IV[3]);
  uint32x4_t blen = vdupq_n_u32(BLOCK_LEN);
  const uint8_t *p0 = p, *p1 = p + 1024, *p2 = p + 2048, *p3 = p + 3072;
  for (int b = 0; b < 16; b++) {
    int bo = b * 64;
    uint32x4_t m[16];
    for (int g = 0; g < 4; g++) {
      int wo = bo + g * 16;
      neon_transpose4(
          vld1q_u32((const uint32_t *)(p0 + wo)),
          vld1q_u32((const uint32_t *)(p1 + wo)),
          vld1q_u32((const uint32_t *)(p2 + wo)),
          vld1q_u32((const uint32_t *)(p3 + wo)),
          m + g * 4);
    }
    uint32_t fl = flags_extra | (b == 0 ? CHUNK_START : 0U) | (b == 15 ? CHUNK_END : 0U);
    uint32x4_t v[16] = {
      cv[0], cv[1], cv[2], cv[3], cv[4], cv[5], cv[6], cv[7],
      iv0, iv1, iv2, iv3, cnt_lo, cnt_hi, blen, vdupq_n_u32(fl)
    };
    NEON_ROUND(v, m, r8tbl); NEON_PERMUTE(m);
    NEON_ROUND(v, m, r8tbl); NEON_PERMUTE(m);
    NEON_ROUND(v, m, r8tbl); NEON_PERMUTE(m);
    NEON_ROUND(v, m, r8tbl); NEON_PERMUTE(m);
    NEON_ROUND(v, m, r8tbl); NEON_PERMUTE(m);
    NEON_ROUND(v, m, r8tbl); NEON_PERMUTE(m);
    NEON_ROUND(v, m, r8tbl);
    for (int i = 0; i < 8; i++) cv[i] = veorq_u32(v[i], v[i + 8]);
  }
  uint32x4_t lo_o[4], hi_o[4];
  neon_transpose4(cv[0], cv[1], cv[2], cv[3], lo_o);
  neon_transpose4(cv[4], cv[5], cv[6], cv[7], hi_o);
  for (int lane = 0; lane < 4; lane++) {
    vst1q_u32(out + lane * 8, lo_o[lane]);
    vst1q_u32(out + lane * 8 + 4, hi_o[lane]);
  }
}

static void compress_8_chunks_neon(
    const uint8_t *p, uint64_t start_counter, const uint32_t key_cv[8],
    uint32_t flags_extra, uint32_t *out) {
  uint8x16_t r8tbl = vld1q_u8(NEON_ROR8_TBL);
  uint32x4_t cvA[8], cvB[8];
  for (int i = 0; i < 8; i++) cvA[i] = cvB[i] = vdupq_n_u32(key_cv[i]);
  uint32_t cloA[4] = {(uint32_t)start_counter, (uint32_t)(start_counter+1), (uint32_t)(start_counter+2), (uint32_t)(start_counter+3)};
  uint32_t chiA[4] = {(uint32_t)(start_counter>>32), (uint32_t)((start_counter+1)>>32), (uint32_t)((start_counter+2)>>32), (uint32_t)((start_counter+3)>>32)};
  uint32_t cloB[4] = {(uint32_t)(start_counter+4), (uint32_t)(start_counter+5), (uint32_t)(start_counter+6), (uint32_t)(start_counter+7)};
  uint32_t chiB[4] = {(uint32_t)((start_counter+4)>>32), (uint32_t)((start_counter+5)>>32), (uint32_t)((start_counter+6)>>32), (uint32_t)((start_counter+7)>>32)};
  uint32x4_t cntAlo = vld1q_u32(cloA), cntAhi = vld1q_u32(chiA);
  uint32x4_t cntBlo = vld1q_u32(cloB), cntBhi = vld1q_u32(chiB);
  uint32x4_t iv0 = vdupq_n_u32(B3_IV[0]), iv1 = vdupq_n_u32(B3_IV[1]);
  uint32x4_t iv2 = vdupq_n_u32(B3_IV[2]), iv3 = vdupq_n_u32(B3_IV[3]);
  uint32x4_t blen = vdupq_n_u32(BLOCK_LEN);
  const uint8_t *p0=p, *p1=p+1024, *p2=p+2048, *p3=p+3072;
  const uint8_t *p4=p+4096, *p5=p+5120, *p6=p+6144, *p7=p+7168;
  for (int b = 0; b < 16; b++) {
    int bo = b * 64;
    uint32x4_t mA[16], mB[16];
    for (int g = 0; g < 4; g++) {
      int wo = bo + g * 16;
      neon_transpose4(vld1q_u32((const uint32_t*)(p0+wo)), vld1q_u32((const uint32_t*)(p1+wo)),
                      vld1q_u32((const uint32_t*)(p2+wo)), vld1q_u32((const uint32_t*)(p3+wo)), mA + g*4);
      neon_transpose4(vld1q_u32((const uint32_t*)(p4+wo)), vld1q_u32((const uint32_t*)(p5+wo)),
                      vld1q_u32((const uint32_t*)(p6+wo)), vld1q_u32((const uint32_t*)(p7+wo)), mB + g*4);
    }
    uint32x4_t fl = vdupq_n_u32(flags_extra | (b==0 ? CHUNK_START : 0U) | (b==15 ? CHUNK_END : 0U));
    uint32x4_t vA[16] = {cvA[0],cvA[1],cvA[2],cvA[3],cvA[4],cvA[5],cvA[6],cvA[7], iv0,iv1,iv2,iv3, cntAlo,cntAhi,blen,fl};
    uint32x4_t vB[16] = {cvB[0],cvB[1],cvB[2],cvB[3],cvB[4],cvB[5],cvB[6],cvB[7], iv0,iv1,iv2,iv3, cntBlo,cntBhi,blen,fl};
    for (int r = 0; r < 7; r++) {
      NEON_ROUND(vA, mA, r8tbl);
      NEON_ROUND(vB, mB, r8tbl);
      if (r < 6) { NEON_PERMUTE(mA); NEON_PERMUTE(mB); }
    }
    for (int i = 0; i < 8; i++) {
      cvA[i] = veorq_u32(vA[i], vA[i + 8]);
      cvB[i] = veorq_u32(vB[i], vB[i + 8]);
    }
  }
  uint32x4_t loA[4], hiA[4], loB[4], hiB[4];
  neon_transpose4(cvA[0], cvA[1], cvA[2], cvA[3], loA);
  neon_transpose4(cvA[4], cvA[5], cvA[6], cvA[7], hiA);
  neon_transpose4(cvB[0], cvB[1], cvB[2], cvB[3], loB);
  neon_transpose4(cvB[4], cvB[5], cvB[6], cvB[7], hiB);
  for (int lane = 0; lane < 4; lane++) {
    vst1q_u32(out + lane * 8, loA[lane]);
    vst1q_u32(out + lane * 8 + 4, hiA[lane]);
    vst1q_u32(out + (lane + 4) * 8, loB[lane]);
    vst1q_u32(out + (lane + 4) * 8 + 4, hiB[lane]);
  }
}

static void compress_4_parents_neon(
    const uint32_t *src, const uint32_t key_cv[8], uint32_t fl, uint32_t *dst) {
  uint8x16_t r8tbl = vld1q_u8(NEON_ROR8_TBL);
  uint32x4_t m[16];
  for (int g = 0; g < 4; g++) {
    neon_transpose4(
        vld1q_u32(src + g * 4), vld1q_u32(src + 16 + g * 4),
        vld1q_u32(src + 32 + g * 4), vld1q_u32(src + 48 + g * 4),
        m + g * 4);
  }
  uint32x4_t v[16] = {
    vdupq_n_u32(key_cv[0]), vdupq_n_u32(key_cv[1]), vdupq_n_u32(key_cv[2]), vdupq_n_u32(key_cv[3]),
    vdupq_n_u32(key_cv[4]), vdupq_n_u32(key_cv[5]), vdupq_n_u32(key_cv[6]), vdupq_n_u32(key_cv[7]),
    vdupq_n_u32(B3_IV[0]), vdupq_n_u32(B3_IV[1]), vdupq_n_u32(B3_IV[2]), vdupq_n_u32(B3_IV[3]),
    vdupq_n_u32(0), vdupq_n_u32(0), vdupq_n_u32(BLOCK_LEN), vdupq_n_u32(fl)
  };
  NEON_ROUND(v, m, r8tbl); NEON_PERMUTE(m);
  NEON_ROUND(v, m, r8tbl); NEON_PERMUTE(m);
  NEON_ROUND(v, m, r8tbl); NEON_PERMUTE(m);
  NEON_ROUND(v, m, r8tbl); NEON_PERMUTE(m);
  NEON_ROUND(v, m, r8tbl); NEON_PERMUTE(m);
  NEON_ROUND(v, m, r8tbl); NEON_PERMUTE(m);
  NEON_ROUND(v, m, r8tbl);
  uint32x4_t lo_o[4], hi_o[4];
  neon_transpose4(veorq_u32(v[0], v[8]), veorq_u32(v[1], v[9]), veorq_u32(v[2], v[10]), veorq_u32(v[3], v[11]), lo_o);
  neon_transpose4(veorq_u32(v[4], v[12]), veorq_u32(v[5], v[13]), veorq_u32(v[6], v[14]), veorq_u32(v[7], v[15]), hi_o);
  for (int lane = 0; lane < 4; lane++) {
    vst1q_u32(dst + lane * 8, lo_o[lane]);
    vst1q_u32(dst + lane * 8 + 4, hi_o[lane]);
  }
}
#elif defined(__x86_64__)
static inline int blake3_has_avx512(void) {
  static int cached = -1;
  if (cached < 0) {
    cached = (__builtin_cpu_supports("avx512f") &&
              __builtin_cpu_supports("avx512bw") &&
              __builtin_cpu_supports("avx512vl")) ? 1 : 0;
  }
  return cached;
}

static inline int blake3_has_avx2(void) {
  static int cached = -1;
  if (cached < 0) cached = __builtin_cpu_supports("avx2") ? 1 : 0;
  return cached;
}

static inline int blake3_has_sse41(void) {
  static int cached = -1;
  if (cached < 0) cached = __builtin_cpu_supports("sse4.1") ? 1 : 0;
  return cached;
}

#define B3_SSE41_ATTR __attribute__((target("sse4.1")))
#define B3_SSE41_INLINE __attribute__((always_inline, target("sse4.1")))
#define B3_AVX2_ATTR __attribute__((target("avx2")))
#define B3_AVX2_INLINE __attribute__((always_inline, target("avx2")))
#define B3_AVX512_ATTR __attribute__((target("avx512f,avx512bw,avx512vl")))
#define B3_AVX512_INLINE __attribute__((always_inline, target("avx512f,avx512bw,avx512vl")))

B3_SSE41_INLINE static inline __m128i sse41_ror16(__m128i x) {
  return _mm_shuffle_epi8(x, _mm_set_epi8(13,12,15,14, 9,8,11,10, 5,4,7,6, 1,0,3,2));
}

B3_SSE41_INLINE static inline __m128i sse41_ror8(__m128i x) {
  return _mm_shuffle_epi8(x, _mm_set_epi8(12,15,14,13, 8,11,10,9, 4,7,6,5, 0,3,2,1));
}

B3_SSE41_INLINE static inline __m128i sse41_ror12(__m128i x) {
  return _mm_or_si128(_mm_srli_epi32(x, 12), _mm_slli_epi32(x, 20));
}

B3_SSE41_INLINE static inline __m128i sse41_ror7(__m128i x) {
  return _mm_or_si128(_mm_srli_epi32(x, 7), _mm_slli_epi32(x, 25));
}

B3_SSE41_INLINE static inline void sse41_transpose4(
    __m128i r0, __m128i r1, __m128i r2, __m128i r3, __m128i *dst) {
  __m128i ab0 = _mm_unpacklo_epi32(r0, r1);
  __m128i ab1 = _mm_unpackhi_epi32(r0, r1);
  __m128i cd0 = _mm_unpacklo_epi32(r2, r3);
  __m128i cd1 = _mm_unpackhi_epi32(r2, r3);
  dst[0] = _mm_unpacklo_epi64(ab0, cd0);
  dst[1] = _mm_unpackhi_epi64(ab0, cd0);
  dst[2] = _mm_unpacklo_epi64(ab1, cd1);
  dst[3] = _mm_unpackhi_epi64(ab1, cd1);
}

#define SSE41_G(v, a, b, c, d, mx, my) \
  do { \
    v[a] = _mm_add_epi32(v[a], _mm_add_epi32(v[b], mx)); \
    v[d] = sse41_ror16(_mm_xor_si128(v[d], v[a])); \
    v[c] = _mm_add_epi32(v[c], v[d]); \
    v[b] = sse41_ror12(_mm_xor_si128(v[b], v[c])); \
    v[a] = _mm_add_epi32(v[a], _mm_add_epi32(v[b], my)); \
    v[d] = sse41_ror8(_mm_xor_si128(v[d], v[a])); \
    v[c] = _mm_add_epi32(v[c], v[d]); \
    v[b] = sse41_ror7(_mm_xor_si128(v[b], v[c])); \
  } while (0)

#define SSE41_ROUND(v, m) \
  do { \
    SSE41_G(v, 0, 4, 8, 12, m[0], m[1]); \
    SSE41_G(v, 1, 5, 9, 13, m[2], m[3]); \
    SSE41_G(v, 2, 6, 10, 14, m[4], m[5]); \
    SSE41_G(v, 3, 7, 11, 15, m[6], m[7]); \
    SSE41_G(v, 0, 5, 10, 15, m[8], m[9]); \
    SSE41_G(v, 1, 6, 11, 12, m[10], m[11]); \
    SSE41_G(v, 2, 7, 8, 13, m[12], m[13]); \
    SSE41_G(v, 3, 4, 9, 14, m[14], m[15]); \
  } while (0)

#define SSE41_PERMUTE(m) \
  do { \
    __m128i t0=m[2],t1=m[6],t2=m[3],t3=m[10],t4=m[7],t5=m[0],t6=m[4],t7=m[13]; \
    __m128i t8=m[1],t9=m[11],t10=m[12],t11=m[5],t12=m[9],t13=m[14],t14=m[15],t15=m[8]; \
    m[0]=t0;m[1]=t1;m[2]=t2;m[3]=t3;m[4]=t4;m[5]=t5;m[6]=t6;m[7]=t7; \
    m[8]=t8;m[9]=t9;m[10]=t10;m[11]=t11;m[12]=t12;m[13]=t13;m[14]=t14;m[15]=t15; \
  } while (0)

B3_SSE41_INLINE static inline void sse41_row_round(
    __m128i r[4], const uint32_t m[16],
    int s0, int s1, int s2, int s3, int s4, int s5, int s6, int s7,
    int s8, int s9, int s10, int s11, int s12, int s13, int s14, int s15) {
  __m128i mx0 = _mm_setr_epi32((int)m[s0], (int)m[s2], (int)m[s4], (int)m[s6]);
  __m128i my0 = _mm_setr_epi32((int)m[s1], (int)m[s3], (int)m[s5], (int)m[s7]);
  SSE41_G(r, 0, 1, 2, 3, mx0, my0);
  r[1] = _mm_shuffle_epi32(r[1], _MM_SHUFFLE(0, 3, 2, 1));
  r[2] = _mm_shuffle_epi32(r[2], _MM_SHUFFLE(1, 0, 3, 2));
  r[3] = _mm_shuffle_epi32(r[3], _MM_SHUFFLE(2, 1, 0, 3));
  __m128i mx1 = _mm_setr_epi32((int)m[s8], (int)m[s10], (int)m[s12], (int)m[s14]);
  __m128i my1 = _mm_setr_epi32((int)m[s9], (int)m[s11], (int)m[s13], (int)m[s15]);
  SSE41_G(r, 0, 1, 2, 3, mx1, my1);
  r[1] = _mm_shuffle_epi32(r[1], _MM_SHUFFLE(2, 1, 0, 3));
  r[2] = _mm_shuffle_epi32(r[2], _MM_SHUFFLE(1, 0, 3, 2));
  r[3] = _mm_shuffle_epi32(r[3], _MM_SHUFFLE(0, 3, 2, 1));
}

B3_SSE41_ATTR static void compress_cv_sse41(
    const uint32_t cv[8], const uint32_t m[16],
    uint64_t counter, uint32_t block_len, uint32_t flags, uint32_t out8[8]) {
  __m128i r[4] = {
    _mm_loadu_si128((const __m128i *)cv),
    _mm_loadu_si128((const __m128i *)(cv + 4)),
    _mm_loadu_si128((const __m128i *)B3_IV),
    _mm_setr_epi32((int)(uint32_t)counter, (int)(uint32_t)(counter >> 32), (int)block_len, (int)flags)
  };
  sse41_row_round(r, m,  0, 1, 2, 3, 4, 5, 6, 7, 8, 9,10,11,12,13,14,15);
  sse41_row_round(r, m,  2, 6, 3,10, 7, 0, 4,13, 1,11,12, 5, 9,14,15, 8);
  sse41_row_round(r, m,  3, 4,10,12,13, 2, 7,14, 6, 5, 9, 0,11,15, 8, 1);
  sse41_row_round(r, m, 10, 7,12, 9,14, 3,13,15, 4, 0,11, 2, 5, 8, 1, 6);
  sse41_row_round(r, m, 12,13, 9,11,15,10,14, 8, 7, 2, 5, 3, 0, 1, 6, 4);
  sse41_row_round(r, m,  9,14,11, 5, 8,12,15, 1,13, 3, 0,10, 2, 6, 4, 7);
  sse41_row_round(r, m, 11,15, 5, 0, 1, 9, 8, 6,14,10, 2,12, 3, 4, 7,13);
  _mm_storeu_si128((__m128i *)out8, _mm_xor_si128(r[0], r[2]));
  _mm_storeu_si128((__m128i *)(out8 + 4), _mm_xor_si128(r[1], r[3]));
}

B3_SSE41_ATTR static void chunk_cv_sse41(
    const uint8_t *p, int32_t len, uint64_t counter,
    const uint32_t key_cv[8], uint32_t flags_extra, int is_root, uint32_t out8[8]) {
  uint32_t cv[8];
  memcpy(cv, key_cv, 32);
  int32_t n_blocks = len == 0 ? 1 : (len + BLOCK_LEN - 1) / BLOCK_LEN;
  for (int32_t b = 0; b < n_blocks; b++) {
    int32_t blen = (b + 1 == n_blocks) ? (len - b * BLOCK_LEN) : BLOCK_LEN;
    uint32_t m[16] = {0};
    if (blen == BLOCK_LEN) {
      memcpy(m, p + b * BLOCK_LEN, BLOCK_LEN);
    } else if (blen > 0) {
      memcpy(m, p + b * BLOCK_LEN, (size_t)blen);
    }
    uint32_t fl = flags_extra;
    if (b == 0) fl |= CHUNK_START;
    if (b + 1 == n_blocks) {
      fl |= CHUNK_END;
      if (is_root) fl |= ROOT;
    }
    compress_cv_sse41(cv, m, counter, (uint32_t)blen, fl, cv);
  }
  memcpy(out8, cv, 32);
}

B3_SSE41_ATTR static void compress_4_chunks_sse41(
    const uint8_t *p, uint64_t start_counter, const uint32_t key_cv[8],
    uint32_t flags_extra, uint32_t *out) {
  __m128i cv[8];
  for (int i = 0; i < 8; i++) cv[i] = _mm_set1_epi32((int)key_cv[i]);
  __m128i cnt_lo = _mm_setr_epi32(
      (int)(uint32_t)start_counter, (int)(uint32_t)(start_counter + 1),
      (int)(uint32_t)(start_counter + 2), (int)(uint32_t)(start_counter + 3));
  __m128i cnt_hi = _mm_setr_epi32(
      (int)(uint32_t)(start_counter >> 32), (int)(uint32_t)((start_counter + 1) >> 32),
      (int)(uint32_t)((start_counter + 2) >> 32), (int)(uint32_t)((start_counter + 3) >> 32));
  __m128i iv0 = _mm_set1_epi32((int)B3_IV[0]), iv1 = _mm_set1_epi32((int)B3_IV[1]);
  __m128i iv2 = _mm_set1_epi32((int)B3_IV[2]), iv3 = _mm_set1_epi32((int)B3_IV[3]);
  __m128i blen = _mm_set1_epi32(BLOCK_LEN);
  const uint8_t *p0 = p, *p1 = p + 1024, *p2 = p + 2048, *p3 = p + 3072;
  for (int b = 0; b < 16; b++) {
    int bo = b * 64;
    __m128i m[16];
    for (int g = 0; g < 4; g++) {
      int wo = bo + g * 16;
      sse41_transpose4(
          _mm_loadu_si128((const __m128i *)(p0 + wo)),
          _mm_loadu_si128((const __m128i *)(p1 + wo)),
          _mm_loadu_si128((const __m128i *)(p2 + wo)),
          _mm_loadu_si128((const __m128i *)(p3 + wo)),
          m + g * 4);
    }
    uint32_t fl = flags_extra | (b == 0 ? CHUNK_START : 0U) | (b == 15 ? CHUNK_END : 0U);
    __m128i v[16] = {
      cv[0], cv[1], cv[2], cv[3], cv[4], cv[5], cv[6], cv[7],
      iv0, iv1, iv2, iv3, cnt_lo, cnt_hi, blen, _mm_set1_epi32((int)fl)
    };
    for (int r = 0; r < 7; r++) {
      SSE41_ROUND(v, m);
      if (r < 6) SSE41_PERMUTE(m);
    }
    for (int i = 0; i < 8; i++) cv[i] = _mm_xor_si128(v[i], v[i + 8]);
  }
  __m128i lo_o[4], hi_o[4];
  sse41_transpose4(cv[0], cv[1], cv[2], cv[3], lo_o);
  sse41_transpose4(cv[4], cv[5], cv[6], cv[7], hi_o);
  for (int lane = 0; lane < 4; lane++) {
    _mm_storeu_si128((__m128i *)(out + lane * 8), lo_o[lane]);
    _mm_storeu_si128((__m128i *)(out + lane * 8 + 4), hi_o[lane]);
  }
}

B3_SSE41_ATTR static void compress_4_parents_sse41(
    const uint32_t *src, const uint32_t key_cv[8], uint32_t fl, uint32_t *dst) {
  __m128i m[16];
  for (int g = 0; g < 4; g++) {
    sse41_transpose4(
        _mm_loadu_si128((const __m128i *)(src + g * 4)),
        _mm_loadu_si128((const __m128i *)(src + 16 + g * 4)),
        _mm_loadu_si128((const __m128i *)(src + 32 + g * 4)),
        _mm_loadu_si128((const __m128i *)(src + 48 + g * 4)),
        m + g * 4);
  }
  __m128i v[16] = {
    _mm_set1_epi32((int)key_cv[0]), _mm_set1_epi32((int)key_cv[1]),
    _mm_set1_epi32((int)key_cv[2]), _mm_set1_epi32((int)key_cv[3]),
    _mm_set1_epi32((int)key_cv[4]), _mm_set1_epi32((int)key_cv[5]),
    _mm_set1_epi32((int)key_cv[6]), _mm_set1_epi32((int)key_cv[7]),
    _mm_set1_epi32((int)B3_IV[0]), _mm_set1_epi32((int)B3_IV[1]),
    _mm_set1_epi32((int)B3_IV[2]), _mm_set1_epi32((int)B3_IV[3]),
    _mm_setzero_si128(), _mm_setzero_si128(),
    _mm_set1_epi32(BLOCK_LEN), _mm_set1_epi32((int)fl)
  };
  for (int r = 0; r < 7; r++) {
    SSE41_ROUND(v, m);
    if (r < 6) SSE41_PERMUTE(m);
  }
  __m128i lo_o[4], hi_o[4];
  sse41_transpose4(_mm_xor_si128(v[0], v[8]), _mm_xor_si128(v[1], v[9]), _mm_xor_si128(v[2], v[10]), _mm_xor_si128(v[3], v[11]), lo_o);
  sse41_transpose4(_mm_xor_si128(v[4], v[12]), _mm_xor_si128(v[5], v[13]), _mm_xor_si128(v[6], v[14]), _mm_xor_si128(v[7], v[15]), hi_o);
  for (int lane = 0; lane < 4; lane++) {
    _mm_storeu_si128((__m128i *)(dst + lane * 8), lo_o[lane]);
    _mm_storeu_si128((__m128i *)(dst + lane * 8 + 4), hi_o[lane]);
  }
}

B3_AVX2_INLINE static inline __m256i avx2_ror16(__m256i x) {
  const __m256i sh = _mm256_set_epi8(
      13,12,15,14, 9,8,11,10, 5,4,7,6, 1,0,3,2,
      13,12,15,14, 9,8,11,10, 5,4,7,6, 1,0,3,2);
  return _mm256_shuffle_epi8(x, sh);
}

B3_AVX2_INLINE static inline __m256i avx2_ror8(__m256i x) {
  const __m256i sh = _mm256_set_epi8(
      12,15,14,13, 8,11,10,9, 4,7,6,5, 0,3,2,1,
      12,15,14,13, 8,11,10,9, 4,7,6,5, 0,3,2,1);
  return _mm256_shuffle_epi8(x, sh);
}

B3_AVX2_INLINE static inline __m256i avx2_ror12(__m256i x) {
  return _mm256_or_si256(_mm256_srli_epi32(x, 12), _mm256_slli_epi32(x, 20));
}

B3_AVX2_INLINE static inline __m256i avx2_ror7(__m256i x) {
  return _mm256_or_si256(_mm256_srli_epi32(x, 7), _mm256_slli_epi32(x, 25));
}

B3_AVX2_INLINE static inline void avx2_transpose4_pair(
    __m256i r0, __m256i r1, __m256i r2, __m256i r3, __m256i *dst) {
  __m256i ab0 = _mm256_unpacklo_epi32(r0, r1);
  __m256i ab1 = _mm256_unpackhi_epi32(r0, r1);
  __m256i cd0 = _mm256_unpacklo_epi32(r2, r3);
  __m256i cd1 = _mm256_unpackhi_epi32(r2, r3);
  dst[0] = _mm256_unpacklo_epi64(ab0, cd0);
  dst[1] = _mm256_unpackhi_epi64(ab0, cd0);
  dst[2] = _mm256_unpacklo_epi64(ab1, cd1);
  dst[3] = _mm256_unpackhi_epi64(ab1, cd1);
}

B3_AVX2_INLINE static inline __m256i avx2_load_pair16(const uint8_t *lo, const uint8_t *hi) {
  return _mm256_set_m128i(_mm_loadu_si128((const __m128i *)hi), _mm_loadu_si128((const __m128i *)lo));
}

#define AVX2_G(v, a, b, c, d, mx, my) \
  do { \
    v[a] = _mm256_add_epi32(v[a], _mm256_add_epi32(v[b], mx)); \
    v[d] = avx2_ror16(_mm256_xor_si256(v[d], v[a])); \
    v[c] = _mm256_add_epi32(v[c], v[d]); \
    v[b] = avx2_ror12(_mm256_xor_si256(v[b], v[c])); \
    v[a] = _mm256_add_epi32(v[a], _mm256_add_epi32(v[b], my)); \
    v[d] = avx2_ror8(_mm256_xor_si256(v[d], v[a])); \
    v[c] = _mm256_add_epi32(v[c], v[d]); \
    v[b] = avx2_ror7(_mm256_xor_si256(v[b], v[c])); \
  } while (0)

#define AVX2_ROUND(v, m) \
  do { \
    AVX2_G(v, 0, 4, 8, 12, m[0], m[1]); \
    AVX2_G(v, 1, 5, 9, 13, m[2], m[3]); \
    AVX2_G(v, 2, 6, 10, 14, m[4], m[5]); \
    AVX2_G(v, 3, 7, 11, 15, m[6], m[7]); \
    AVX2_G(v, 0, 5, 10, 15, m[8], m[9]); \
    AVX2_G(v, 1, 6, 11, 12, m[10], m[11]); \
    AVX2_G(v, 2, 7, 8, 13, m[12], m[13]); \
    AVX2_G(v, 3, 4, 9, 14, m[14], m[15]); \
  } while (0)

#define AVX2_PERMUTE(m) \
  do { \
    __m256i t0=m[2],t1=m[6],t2=m[3],t3=m[10],t4=m[7],t5=m[0],t6=m[4],t7=m[13]; \
    __m256i t8=m[1],t9=m[11],t10=m[12],t11=m[5],t12=m[9],t13=m[14],t14=m[15],t15=m[8]; \
    m[0]=t0;m[1]=t1;m[2]=t2;m[3]=t3;m[4]=t4;m[5]=t5;m[6]=t6;m[7]=t7; \
    m[8]=t8;m[9]=t9;m[10]=t10;m[11]=t11;m[12]=t12;m[13]=t13;m[14]=t14;m[15]=t15; \
  } while (0)

B3_AVX2_INLINE static inline void avx2_store8_cvs(__m256i cv[8], uint32_t *out) {
  __m256i lo_o[4], hi_o[4];
  avx2_transpose4_pair(cv[0], cv[1], cv[2], cv[3], lo_o);
  avx2_transpose4_pair(cv[4], cv[5], cv[6], cv[7], hi_o);
  for (int lane = 0; lane < 4; lane++) {
    _mm_storeu_si128((__m128i *)(out + lane * 8), _mm256_castsi256_si128(lo_o[lane]));
    _mm_storeu_si128((__m128i *)(out + lane * 8 + 4), _mm256_castsi256_si128(hi_o[lane]));
    _mm_storeu_si128((__m128i *)(out + (lane + 4) * 8), _mm256_extracti128_si256(lo_o[lane], 1));
    _mm_storeu_si128((__m128i *)(out + (lane + 4) * 8 + 4), _mm256_extracti128_si256(hi_o[lane], 1));
  }
}

B3_AVX2_ATTR static void compress_8_chunks_avx2(
    const uint8_t *p, uint64_t start_counter, const uint32_t key_cv[8],
    uint32_t flags_extra, uint32_t *out) {
  __m256i cv[8];
  for (int i = 0; i < 8; i++) cv[i] = _mm256_set1_epi32((int)key_cv[i]);
  __m256i cnt_lo = _mm256_set_epi32(
      (int)(uint32_t)(start_counter + 7), (int)(uint32_t)(start_counter + 6),
      (int)(uint32_t)(start_counter + 5), (int)(uint32_t)(start_counter + 4),
      (int)(uint32_t)(start_counter + 3), (int)(uint32_t)(start_counter + 2),
      (int)(uint32_t)(start_counter + 1), (int)(uint32_t)start_counter);
  __m256i cnt_hi = _mm256_set_epi32(
      (int)(uint32_t)((start_counter + 7) >> 32), (int)(uint32_t)((start_counter + 6) >> 32),
      (int)(uint32_t)((start_counter + 5) >> 32), (int)(uint32_t)((start_counter + 4) >> 32),
      (int)(uint32_t)((start_counter + 3) >> 32), (int)(uint32_t)((start_counter + 2) >> 32),
      (int)(uint32_t)((start_counter + 1) >> 32), (int)(uint32_t)(start_counter >> 32));
  __m256i iv0 = _mm256_set1_epi32((int)B3_IV[0]), iv1 = _mm256_set1_epi32((int)B3_IV[1]);
  __m256i iv2 = _mm256_set1_epi32((int)B3_IV[2]), iv3 = _mm256_set1_epi32((int)B3_IV[3]);
  __m256i blen = _mm256_set1_epi32(BLOCK_LEN);
  const uint8_t *p0=p, *p1=p+1024, *p2=p+2048, *p3=p+3072;
  const uint8_t *p4=p+4096, *p5=p+5120, *p6=p+6144, *p7=p+7168;
  for (int b = 0; b < 16; b++) {
    int bo = b * 64;
    __m256i m[16];
    for (int g = 0; g < 4; g++) {
      int wo = bo + g * 16;
      avx2_transpose4_pair(
          avx2_load_pair16(p0 + wo, p4 + wo),
          avx2_load_pair16(p1 + wo, p5 + wo),
          avx2_load_pair16(p2 + wo, p6 + wo),
          avx2_load_pair16(p3 + wo, p7 + wo),
          m + g * 4);
    }
    uint32_t fl_u = flags_extra | (b == 0 ? CHUNK_START : 0U) | (b == 15 ? CHUNK_END : 0U);
    __m256i v[16] = {
      cv[0], cv[1], cv[2], cv[3], cv[4], cv[5], cv[6], cv[7],
      iv0, iv1, iv2, iv3, cnt_lo, cnt_hi, blen, _mm256_set1_epi32((int)fl_u)
    };
    AVX2_ROUND(v, m); AVX2_PERMUTE(m);
    AVX2_ROUND(v, m); AVX2_PERMUTE(m);
    AVX2_ROUND(v, m); AVX2_PERMUTE(m);
    AVX2_ROUND(v, m); AVX2_PERMUTE(m);
    AVX2_ROUND(v, m); AVX2_PERMUTE(m);
    AVX2_ROUND(v, m); AVX2_PERMUTE(m);
    AVX2_ROUND(v, m);
    for (int i = 0; i < 8; i++) cv[i] = _mm256_xor_si256(v[i], v[i + 8]);
  }
  avx2_store8_cvs(cv, out);
}

B3_AVX2_ATTR static void compress_8_parents_avx2(
    const uint32_t *src, const uint32_t key_cv[8], uint32_t fl, uint32_t *dst) {
  __m256i m[16];
  for (int g = 0; g < 4; g++) {
    avx2_transpose4_pair(
        avx2_load_pair16((const uint8_t *)(src + g * 4), (const uint8_t *)(src + 64 + g * 4)),
        avx2_load_pair16((const uint8_t *)(src + 16 + g * 4), (const uint8_t *)(src + 80 + g * 4)),
        avx2_load_pair16((const uint8_t *)(src + 32 + g * 4), (const uint8_t *)(src + 96 + g * 4)),
        avx2_load_pair16((const uint8_t *)(src + 48 + g * 4), (const uint8_t *)(src + 112 + g * 4)),
        m + g * 4);
  }
  __m256i v[16] = {
    _mm256_set1_epi32((int)key_cv[0]), _mm256_set1_epi32((int)key_cv[1]),
    _mm256_set1_epi32((int)key_cv[2]), _mm256_set1_epi32((int)key_cv[3]),
    _mm256_set1_epi32((int)key_cv[4]), _mm256_set1_epi32((int)key_cv[5]),
    _mm256_set1_epi32((int)key_cv[6]), _mm256_set1_epi32((int)key_cv[7]),
    _mm256_set1_epi32((int)B3_IV[0]), _mm256_set1_epi32((int)B3_IV[1]),
    _mm256_set1_epi32((int)B3_IV[2]), _mm256_set1_epi32((int)B3_IV[3]),
    _mm256_setzero_si256(), _mm256_setzero_si256(),
    _mm256_set1_epi32(BLOCK_LEN), _mm256_set1_epi32((int)fl)
  };
  AVX2_ROUND(v, m); AVX2_PERMUTE(m);
  AVX2_ROUND(v, m); AVX2_PERMUTE(m);
  AVX2_ROUND(v, m); AVX2_PERMUTE(m);
  AVX2_ROUND(v, m); AVX2_PERMUTE(m);
  AVX2_ROUND(v, m); AVX2_PERMUTE(m);
  AVX2_ROUND(v, m); AVX2_PERMUTE(m);
  AVX2_ROUND(v, m);
  __m256i cv[8];
  for (int i = 0; i < 8; i++) cv[i] = _mm256_xor_si256(v[i], v[i + 8]);
  avx2_store8_cvs(cv, dst);
}

B3_AVX512_INLINE static inline void avx512_transpose4_quad(
    __m512i r0, __m512i r1, __m512i r2, __m512i r3, __m512i *dst) {
  __m512i ab0 = _mm512_unpacklo_epi32(r0, r1);
  __m512i ab1 = _mm512_unpackhi_epi32(r0, r1);
  __m512i cd0 = _mm512_unpacklo_epi32(r2, r3);
  __m512i cd1 = _mm512_unpackhi_epi32(r2, r3);
  dst[0] = _mm512_unpacklo_epi64(ab0, cd0);
  dst[1] = _mm512_unpackhi_epi64(ab0, cd0);
  dst[2] = _mm512_unpacklo_epi64(ab1, cd1);
  dst[3] = _mm512_unpackhi_epi64(ab1, cd1);
}

B3_AVX512_INLINE static inline void avx512_transpose16(const __m512i rows[16], __m512i m[16]) {
  __m512i p[4], q[4], r[4], s[4];
  avx512_transpose4_quad(rows[0],  rows[1],  rows[2],  rows[3],  p);
  avx512_transpose4_quad(rows[4],  rows[5],  rows[6],  rows[7],  q);
  avx512_transpose4_quad(rows[8],  rows[9],  rows[10], rows[11], r);
  avx512_transpose4_quad(rows[12], rows[13], rows[14], rows[15], s);
  for (int k = 0; k < 4; k++) {
    __m512i t0 = _mm512_shuffle_i32x4(p[k], q[k], 0x44);
    __m512i t1 = _mm512_shuffle_i32x4(p[k], q[k], 0xEE);
    __m512i u0 = _mm512_shuffle_i32x4(r[k], s[k], 0x44);
    __m512i u1 = _mm512_shuffle_i32x4(r[k], s[k], 0xEE);
    m[k]      = _mm512_shuffle_i32x4(t0, u0, 0x88);
    m[k + 4]  = _mm512_shuffle_i32x4(t0, u0, 0xDD);
    m[k + 8]  = _mm512_shuffle_i32x4(t1, u1, 0x88);
    m[k + 12] = _mm512_shuffle_i32x4(t1, u1, 0xDD);
  }
}

#define AVX512_HALF(v, b0, b1, b2, b3, c0, c1, c2, c3, d0, d1, d2, d3, mx0, mx1, mx2, mx3, r1, r2) \
  do { \
    v[0]  = _mm512_add_epi32(_mm512_add_epi32(v[0],  mx0), v[b0]); \
    v[1]  = _mm512_add_epi32(_mm512_add_epi32(v[1],  mx1), v[b1]); \
    v[2]  = _mm512_add_epi32(_mm512_add_epi32(v[2],  mx2), v[b2]); \
    v[3]  = _mm512_add_epi32(_mm512_add_epi32(v[3],  mx3), v[b3]); \
    v[d0] = _mm512_ror_epi32(_mm512_xor_si512(v[d0], v[0]), r1); \
    v[d1] = _mm512_ror_epi32(_mm512_xor_si512(v[d1], v[1]), r1); \
    v[d2] = _mm512_ror_epi32(_mm512_xor_si512(v[d2], v[2]), r1); \
    v[d3] = _mm512_ror_epi32(_mm512_xor_si512(v[d3], v[3]), r1); \
    v[c0] = _mm512_add_epi32(v[c0], v[d0]); \
    v[c1] = _mm512_add_epi32(v[c1], v[d1]); \
    v[c2] = _mm512_add_epi32(v[c2], v[d2]); \
    v[c3] = _mm512_add_epi32(v[c3], v[d3]); \
    v[b0] = _mm512_ror_epi32(_mm512_xor_si512(v[b0], v[c0]), r2); \
    v[b1] = _mm512_ror_epi32(_mm512_xor_si512(v[b1], v[c1]), r2); \
    v[b2] = _mm512_ror_epi32(_mm512_xor_si512(v[b2], v[c2]), r2); \
    v[b3] = _mm512_ror_epi32(_mm512_xor_si512(v[b3], v[c3]), r2); \
  } while (0)

#define AVX512_ROUND_SCHED(v, m, s0,s1,s2,s3,s4,s5,s6,s7,s8,s9,s10,s11,s12,s13,s14,s15) \
  do { \
    AVX512_HALF(v, 4,5,6,7,  8,9,10,11, 12,13,14,15, m[s0], m[s2], m[s4], m[s6],  16, 12); \
    AVX512_HALF(v, 4,5,6,7,  8,9,10,11, 12,13,14,15, m[s1], m[s3], m[s5], m[s7],   8,  7); \
    AVX512_HALF(v, 5,6,7,4, 10,11,8,9,  15,12,13,14, m[s8], m[s10],m[s12],m[s14], 16, 12); \
    AVX512_HALF(v, 5,6,7,4, 10,11,8,9,  15,12,13,14, m[s9], m[s11],m[s13],m[s15],  8,  7); \
  } while (0)

#define AVX512_COMPRESS_7ROUNDS(v, m) \
  do { \
    AVX512_ROUND_SCHED(v, m,  0, 1, 2, 3, 4, 5, 6, 7, 8, 9,10,11,12,13,14,15); \
    AVX512_ROUND_SCHED(v, m,  2, 6, 3,10, 7, 0, 4,13, 1,11,12, 5, 9,14,15, 8); \
    AVX512_ROUND_SCHED(v, m,  3, 4,10,12,13, 2, 7,14, 6, 5, 9, 0,11,15, 8, 1); \
    AVX512_ROUND_SCHED(v, m, 10, 7,12, 9,14, 3,13,15, 4, 0,11, 2, 5, 8, 1, 6); \
    AVX512_ROUND_SCHED(v, m, 12,13, 9,11,15,10,14, 8, 7, 2, 5, 3, 0, 1, 6, 4); \
    AVX512_ROUND_SCHED(v, m,  9,14,11, 5, 8,12,15, 1,13, 3, 0,10, 2, 6, 4, 7); \
    AVX512_ROUND_SCHED(v, m, 11,15, 5, 0, 1, 9, 8, 6,14,10, 2,12, 3, 4, 7,13); \
  } while (0)

B3_AVX512_INLINE static inline void avx512_store16_cvs(__m512i cv[8], uint32_t *out) {
  __m512i lo[4], hi[4];
  avx512_transpose4_quad(cv[0], cv[1], cv[2], cv[3], lo);
  avx512_transpose4_quad(cv[4], cv[5], cv[6], cv[7], hi);
  for (int i = 0; i < 4; i++) {
    _mm_storeu_si128((__m128i *)(out + i * 8),       _mm512_castsi512_si128(lo[i]));
    _mm_storeu_si128((__m128i *)(out + i * 8 + 4),   _mm512_castsi512_si128(hi[i]));
    _mm_storeu_si128((__m128i *)(out + (i+4) * 8),   _mm512_extracti32x4_epi32(lo[i], 1));
    _mm_storeu_si128((__m128i *)(out + (i+4) * 8+4), _mm512_extracti32x4_epi32(hi[i], 1));
    _mm_storeu_si128((__m128i *)(out + (i+8) * 8),   _mm512_extracti32x4_epi32(lo[i], 2));
    _mm_storeu_si128((__m128i *)(out + (i+8) * 8+4), _mm512_extracti32x4_epi32(hi[i], 2));
    _mm_storeu_si128((__m128i *)(out + (i+12)* 8),   _mm512_extracti32x4_epi32(lo[i], 3));
    _mm_storeu_si128((__m128i *)(out + (i+12)* 8+4), _mm512_extracti32x4_epi32(hi[i], 3));
  }
}

B3_AVX512_ATTR static void compress_16_chunks_avx512(
    const uint8_t *p, uint64_t start_counter, const uint32_t key_cv[8],
    uint32_t flags_extra, uint32_t *out) {
  __attribute__((aligned(64))) __m512i cv_mem[8];
  __attribute__((aligned(64))) uint32_t clo_mem[16], chi_mem[16];
  for (int i = 0; i < 8; i++) cv_mem[i] = _mm512_set1_epi32((int)key_cv[i]);
  for (int c = 0; c < 16; c++) {
    uint64_t ctr = start_counter + (uint64_t)c;
    clo_mem[c] = (uint32_t)ctr;
    chi_mem[c] = (uint32_t)(ctr >> 32);
  }
  for (int b = 0; b < 16; b++) {
    int bo = b * 64;
    __m512i rows[16];
    __attribute__((aligned(64))) __m512i m_mem[16];
    for (int c = 0; c < 16; c++) {
      rows[c] = _mm512_loadu_si512(p + c * 1024 + bo);
      if ((b & 7) == 0 && b + 8 < 16) {
        _mm_prefetch((const char *)(p + c * 1024 + bo + 512), _MM_HINT_T0);
      }
    }
    avx512_transpose16(rows, m_mem);
    uint32_t fl_u = flags_extra | (b == 0 ? CHUNK_START : 0U) | (b == 15 ? CHUNK_END : 0U);
    __m512i v[16] = {
      cv_mem[0], cv_mem[1], cv_mem[2], cv_mem[3],
      cv_mem[4], cv_mem[5], cv_mem[6], cv_mem[7],
      _mm512_set1_epi32((int)B3_IV[0]), _mm512_set1_epi32((int)B3_IV[1]),
      _mm512_set1_epi32((int)B3_IV[2]), _mm512_set1_epi32((int)B3_IV[3]),
      _mm512_load_si512(clo_mem), _mm512_load_si512(chi_mem),
      _mm512_set1_epi32(BLOCK_LEN), _mm512_set1_epi32((int)fl_u)
    };
    AVX512_COMPRESS_7ROUNDS(v, m_mem);
    for (int i = 0; i < 8; i++) cv_mem[i] = _mm512_xor_si512(v[i], v[i + 8]);
  }
  avx512_store16_cvs(cv_mem, out);
}

B3_AVX512_ATTR static void compress_16_parents_avx512(
    const uint32_t *src, const uint32_t key_cv[8], uint32_t fl, uint32_t *dst) {
  __m512i rows[16];
  __attribute__((aligned(64))) __m512i m_mem[16];
  for (int c = 0; c < 16; c++) rows[c] = _mm512_loadu_si512(src + c * 16);
  avx512_transpose16(rows, m_mem);
  __m512i v[16] = {
    _mm512_set1_epi32((int)key_cv[0]), _mm512_set1_epi32((int)key_cv[1]),
    _mm512_set1_epi32((int)key_cv[2]), _mm512_set1_epi32((int)key_cv[3]),
    _mm512_set1_epi32((int)key_cv[4]), _mm512_set1_epi32((int)key_cv[5]),
    _mm512_set1_epi32((int)key_cv[6]), _mm512_set1_epi32((int)key_cv[7]),
    _mm512_set1_epi32((int)B3_IV[0]), _mm512_set1_epi32((int)B3_IV[1]),
    _mm512_set1_epi32((int)B3_IV[2]), _mm512_set1_epi32((int)B3_IV[3]),
    _mm512_setzero_si512(), _mm512_setzero_si512(),
    _mm512_set1_epi32(BLOCK_LEN), _mm512_set1_epi32((int)fl)
  };
  AVX512_COMPRESS_7ROUNDS(v, m_mem);
  __m512i cv[8];
  for (int i = 0; i < 8; i++) cv[i] = _mm512_xor_si512(v[i], v[i + 8]);
  avx512_store16_cvs(cv, dst);
}
#endif

static void emit_xof(
    const uint32_t cv[8], const uint32_t m[16],
    uint32_t block_len, uint32_t flags, uint8_t *out, int32_t xof_len) {
  int32_t off = 0;
  uint64_t ctr = 0;
  while (off < xof_len) {
    uint32_t blk[16];
    compress_full_scalar(cv, m, ctr, block_len, flags | ROOT, blk);
    int32_t take = xof_len - off;
    if (take > 64) take = 64;
    for (int32_t i = 0; i < (take >> 2); i++) wr32_le(out + off + i * 4, blk[i]);
    int32_t tail = take & 3;
    if (tail > 0) {
      int32_t wi = take >> 2;
      uint32_t w = blk[wi];
      for (int32_t j = 0; j < tail; j++) out[off + wi * 4 + j] = (uint8_t)((w >> (j * 8)) & 0xFFU);
    }
    off += take;
    ctr++;
  }
}

static inline int32_t stack_push_cv(
    uint32_t stack[][8], int32_t sp, const uint32_t cv[8], uint64_t total, int has_more,
    const uint32_t key_cv[8], uint32_t fl) {
  uint32_t cur[8];
  memcpy(cur, cv, 32);
  uint64_t t = total;
  while ((t & 1ULL) == 0ULL && (has_more || sp > 1)) {
    sp--;
    uint32_t pair[16];
    memcpy(pair, stack[sp], 32);
    memcpy(pair + 8, cur, 32);
    compress_cv_scalar(key_cv, pair, 0ULL, BLOCK_LEN, fl, cur);
    t >>= 1;
  }
  memcpy(stack[sp], cur, 32);
  return sp + 1;
}

MOONBIT_FFI_EXPORT void blake3_compress_parent_pairs_c(
    const uint32_t *src, int32_t pair_cnt,
    const uint32_t *key_cv, uint32_t flags_extra, uint32_t *dst) {
  uint32_t fl = PARENT | flags_extra;
  int32_t p = 0;
#if defined(__aarch64__)
  while (p + 4 <= pair_cnt) {
    compress_4_parents_neon(src + p * 16, key_cv, fl, dst + p * 8);
    p += 4;
  }
#elif defined(__x86_64__)
  if (blake3_has_avx512()) {
    while (p + 16 <= pair_cnt) {
      compress_16_parents_avx512(src + p * 16, key_cv, fl, dst + p * 8);
      p += 16;
    }
  }
  if (blake3_has_avx2()) {
    while (p + 8 <= pair_cnt) {
      compress_8_parents_avx2(src + p * 16, key_cv, fl, dst + p * 8);
      p += 8;
    }
  }
  if (blake3_has_sse41()) {
    while (p + 4 <= pair_cnt) {
      compress_4_parents_sse41(src + p * 16, key_cv, fl, dst + p * 8);
      p += 4;
    }
  }
#endif
  while (p < pair_cnt) {
    compress_cv_scalar(key_cv, src + p * 16, 0ULL, BLOCK_LEN, fl, dst + p * 8);
    p++;
  }
}

static void reduce_pow2_batch_simd(
    uint32_t cvs[][8], int32_t count, const uint32_t key_cv[8],
    uint32_t flags_extra, int stop_at_two, uint32_t out[][8]) {
  uint32_t tmp[64][8];
  uint32_t (*cur)[8] = cvs;
  uint32_t (*nxt)[8] = tmp;
  int32_t n = count;
  int32_t stop = stop_at_two ? 2 : 1;
  while (n > stop) {
    int32_t pairs = n >> 1;
    blake3_compress_parent_pairs_c((const uint32_t *)cur, pairs, key_cv, flags_extra, (uint32_t *)nxt);
    uint32_t (*sw)[8] = cur;
    cur = nxt;
    nxt = sw;
    n = pairs;
  }
  if (cur != out) {
    memcpy(out, cur, (size_t)stop * 32);
  }
}

static inline int32_t push_pow2_batch_simd(
    uint32_t cvs[][8], int32_t count, int shift, int32_t ci, int32_t n_chunks,
    uint32_t stack[][8], int32_t sp, const uint32_t key_cv[8],
    uint32_t flags_extra, uint32_t parent_fl) {
  if (ci == 0 && count == n_chunks) {
    reduce_pow2_batch_simd(cvs, count, key_cv, flags_extra, 1, stack);
    return 2;
  }
  uint32_t one[1][8];
  reduce_pow2_batch_simd(cvs, count, key_cv, flags_extra, 0, one);
  return stack_push_cv(stack, sp, one[0], (uint64_t)((ci + count) >> shift),
                       ci + count < n_chunks, key_cv, parent_fl);
}

MOONBIT_FFI_EXPORT void blake3_subtree_hash_c(
    const uint8_t *data, int32_t start, int32_t len, uint64_t start_chunk,
    const uint32_t *key_cv, uint32_t flags_extra, int32_t is_root,
    uint8_t *out, int32_t xof_len) {
  const uint8_t *src = data + start;
  if (len <= BLOCK_LEN) {
    if (is_root && xof_len >= 0) {
      uint32_t m[16] = {0};
      if (len > 0) memcpy(m, src, (size_t)len);
      emit_xof(key_cv, m, (uint32_t)len, CHUNK_START | CHUNK_END | flags_extra, out, xof_len);
      return;
    }
    uint32_t cv[8];
#if defined(__x86_64__)
    if (blake3_has_sse41()) {
      chunk_cv_sse41(src, len, start_chunk, key_cv, flags_extra, is_root, cv);
    } else
#endif
    {
      chunk_cv_scalar(src, len, start_chunk, key_cv, flags_extra, is_root, cv);
    }
    memcpy(out, cv, 32);
    return;
  }
  if (len <= CHUNK_LEN) {
    if (is_root && xof_len >= 0) {
      uint32_t cur[8];
      memcpy(cur, key_cv, 32);
      int32_t n_blk = (len + BLOCK_LEN - 1) / BLOCK_LEN;
      for (int32_t b = 0; b < n_blk - 1; b++) {
        uint32_t m[16];
        memcpy(m, src + b * BLOCK_LEN, BLOCK_LEN);
        compress_cv_scalar(cur, m, start_chunk, BLOCK_LEN,
                           flags_extra | (b == 0 ? CHUNK_START : 0U), cur);
      }
      int32_t last_len = len - (n_blk - 1) * BLOCK_LEN;
      uint32_t m[16] = {0};
      memcpy(m, src + (n_blk - 1) * BLOCK_LEN, (size_t)last_len);
      emit_xof(cur, m, (uint32_t)last_len, CHUNK_END | flags_extra, out, xof_len);
      return;
    }
    uint32_t cv[8];
#if defined(__x86_64__)
    if (blake3_has_sse41()) {
      chunk_cv_sse41(src, len, start_chunk, key_cv, flags_extra, is_root, cv);
    } else
#endif
    {
      chunk_cv_scalar(src, len, start_chunk, key_cv, flags_extra, is_root, cv);
    }
    memcpy(out, cv, 32);
    return;
  }

  int32_t n_chunks = (len + CHUNK_LEN - 1) / CHUNK_LEN;
  uint32_t stack[STACK_MAX][8];
  int32_t sp = 0;
  int32_t ci = 0;
  uint32_t parent_fl = PARENT | flags_extra;
  uint32_t batch_cvs[64][8];

#if defined(__aarch64__)
  while (ci + 64 <= n_chunks && (int64_t)(ci + 64) * CHUNK_LEN <= len) {
    for (int k = 0; k < 8; k++) {
      compress_8_chunks_neon(src + (ci + k * 8) * CHUNK_LEN, start_chunk + (uint64_t)(ci + k * 8),
                             key_cv, flags_extra, batch_cvs[k * 8]);
    }
    sp = push_pow2_batch_simd(batch_cvs, 64, 6, ci, n_chunks, stack, sp, key_cv, flags_extra, parent_fl);
    ci += 64;
  }
  while ((ci & 15) == 0 && ci + 16 <= n_chunks && (int64_t)(ci + 16) * CHUNK_LEN <= len) {
    compress_8_chunks_neon(src + ci * CHUNK_LEN, start_chunk + (uint64_t)ci, key_cv, flags_extra, batch_cvs[0]);
    compress_8_chunks_neon(src + (ci + 8) * CHUNK_LEN, start_chunk + (uint64_t)(ci + 8), key_cv, flags_extra, batch_cvs[8]);
    sp = push_pow2_batch_simd(batch_cvs, 16, 4, ci, n_chunks, stack, sp, key_cv, flags_extra, parent_fl);
    ci += 16;
  }
  if ((ci & 7) == 0 && ci + 8 <= n_chunks && (int64_t)(ci + 8) * CHUNK_LEN <= len) {
    compress_8_chunks_neon(src + ci * CHUNK_LEN, start_chunk + (uint64_t)ci, key_cv, flags_extra, batch_cvs[0]);
    sp = push_pow2_batch_simd(batch_cvs, 8, 3, ci, n_chunks, stack, sp, key_cv, flags_extra, parent_fl);
    ci += 8;
  }
  if ((ci & 3) == 0 && ci + 4 <= n_chunks && (int64_t)(ci + 4) * CHUNK_LEN <= len) {
    compress_4_chunks_neon(src + ci * CHUNK_LEN, start_chunk + (uint64_t)ci, key_cv, flags_extra, batch_cvs[0]);
    sp = push_pow2_batch_simd(batch_cvs, 4, 2, ci, n_chunks, stack, sp, key_cv, flags_extra, parent_fl);
    ci += 4;
  }
#elif defined(__x86_64__)
  if (blake3_has_avx512()) {
    while (ci + 64 <= n_chunks && (int64_t)(ci + 64) * CHUNK_LEN <= len) {
      for (int k = 0; k < 4; k++) {
        compress_16_chunks_avx512(src + (ci + k * 16) * CHUNK_LEN, start_chunk + (uint64_t)(ci + k * 16),
                                  key_cv, flags_extra, batch_cvs[k * 16]);
      }
      sp = push_pow2_batch_simd(batch_cvs, 64, 6, ci, n_chunks, stack, sp, key_cv, flags_extra, parent_fl);
      ci += 64;
    }
    while ((ci & 15) == 0 && ci + 16 <= n_chunks && (int64_t)(ci + 16) * CHUNK_LEN <= len) {
      compress_16_chunks_avx512(src + ci * CHUNK_LEN, start_chunk + (uint64_t)ci, key_cv, flags_extra, batch_cvs[0]);
      sp = push_pow2_batch_simd(batch_cvs, 16, 4, ci, n_chunks, stack, sp, key_cv, flags_extra, parent_fl);
      ci += 16;
    }
  }
  if (blake3_has_avx2()) {
    while ((ci & 63) == 0 && ci + 64 <= n_chunks && (int64_t)(ci + 64) * CHUNK_LEN <= len) {
      for (int k = 0; k < 8; k++) {
        compress_8_chunks_avx2(src + (ci + k * 8) * CHUNK_LEN, start_chunk + (uint64_t)(ci + k * 8),
                               key_cv, flags_extra, batch_cvs[k * 8]);
      }
      sp = push_pow2_batch_simd(batch_cvs, 64, 6, ci, n_chunks, stack, sp, key_cv, flags_extra, parent_fl);
      ci += 64;
    }
    while ((ci & 7) == 0 && ci + 8 <= n_chunks && (int64_t)(ci + 8) * CHUNK_LEN <= len) {
      compress_8_chunks_avx2(src + ci * CHUNK_LEN, start_chunk + (uint64_t)ci, key_cv, flags_extra, batch_cvs[0]);
      sp = push_pow2_batch_simd(batch_cvs, 8, 3, ci, n_chunks, stack, sp, key_cv, flags_extra, parent_fl);
      ci += 8;
    }
  }
  if (blake3_has_sse41()) {
    while ((ci & 3) == 0 && ci + 4 <= n_chunks && (int64_t)(ci + 4) * CHUNK_LEN <= len) {
      compress_4_chunks_sse41(src + ci * CHUNK_LEN, start_chunk + (uint64_t)ci, key_cv, flags_extra, batch_cvs[0]);
      sp = push_pow2_batch_simd(batch_cvs, 4, 2, ci, n_chunks, stack, sp, key_cv, flags_extra, parent_fl);
      ci += 4;
    }
  }
#endif
  (void)batch_cvs;
  while (ci < n_chunks) {
    int32_t rem = len - ci * CHUNK_LEN;
    int32_t clen = rem > CHUNK_LEN ? CHUNK_LEN : rem;
    uint32_t one[8];
#if defined(__x86_64__)
    if (blake3_has_sse41()) {
      chunk_cv_sse41(src + ci * CHUNK_LEN, clen, start_chunk + (uint64_t)ci,
                     key_cv, flags_extra, 0, one);
    } else
#endif
    {
      chunk_cv_scalar(src + ci * CHUNK_LEN, clen, start_chunk + (uint64_t)ci,
                      key_cv, flags_extra, 0, one);
    }
    sp = stack_push_cv(stack, sp, one, (uint64_t)(ci + 1),
                       ci + 1 < n_chunks, key_cv, parent_fl);
    ci++;
  }
  while (sp > 2) {
    sp -= 2;
    uint32_t pair[16];
    memcpy(pair, stack[sp], 32);
    memcpy(pair + 8, stack[sp + 1], 32);
    compress_cv_scalar(key_cv, pair, 0ULL, BLOCK_LEN, parent_fl, stack[sp]);
    sp++;
  }
  if (sp == 1) {
    memcpy(out, stack[0], 32);
    return;
  }
  uint32_t root_pair[16];
  memcpy(root_pair, stack[0], 32);
  memcpy(root_pair + 8, stack[1], 32);
  if (is_root && xof_len >= 0) {
    emit_xof(key_cv, root_pair, BLOCK_LEN, parent_fl, out, xof_len);
    return;
  }
  uint32_t res[8];
  compress_cv_scalar(key_cv, root_pair, 0ULL, BLOCK_LEN,
                     parent_fl | (is_root ? ROOT : 0U), res);
  memcpy(out, res, 32);
}
