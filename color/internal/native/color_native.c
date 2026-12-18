#include <stdint.h>
#include <string.h>
#include <moonbit.h>

#if defined(__aarch64__)
#include <arm_neon.h>
#elif defined(__x86_64__)
#include <immintrin.h>
#endif

static inline uint8_t clamp_u8_c(int32_t v) {
  return (uint8_t)(v <= 0 ? 0 : (v >= 255 ? 255 : v));
}

static inline uint8_t rgb_to_y_c(int32_t r, int32_t g, int32_t b) {
  return clamp_u8_c((16839 * r + 33059 * g + 6420 * b + (16 << 16) + (1 << 15)) >> 16);
}

static inline uint8_t rgb4_to_u_c(int32_t r4, int32_t g4, int32_t b4) {
  return clamp_u8_c((-9719 * r4 - 19081 * g4 + 28800 * b4 + (128 << 18) + (1 << 17)) >> 18);
}

static inline uint8_t rgb4_to_v_c(int32_t r4, int32_t g4, int32_t b4) {
  return clamp_u8_c((28800 * r4 - 24116 * g4 - 4684 * b4 + (128 << 18) + (1 << 17)) >> 18);
}

static inline void yuv_to_rgb_c(
    int32_t y, int32_t u, int32_t v, uint8_t *dst, int32_t is_rgba) {
  int32_t y0 = (y * 19077) >> 8;
  dst[0] = clamp_u8_c((y0 + ((v * 26149) >> 8) - 14234) >> 6);
  dst[1] = clamp_u8_c((y0 - ((u * 6419) >> 8) - ((v * 13320) >> 8) + 8708) >> 6);
  dst[2] = clamp_u8_c((y0 + ((u * 33050) >> 8) - 17685) >> 6);
  if (is_rgba) {
    dst[3] = 0xFF;
  }
}

#if defined(__aarch64__)
static inline uint8x16_t neon_y_16(uint8x16_t r, uint8x16_t g, uint8x16_t b) {
  uint16x8_t r_lo = vmovl_u8(vget_low_u8(r)), r_hi = vmovl_high_u8(r);
  uint16x8_t g_lo = vmovl_u8(vget_low_u8(g)), g_hi = vmovl_high_u8(g);
  uint16x8_t b_lo = vmovl_u8(vget_low_u8(b)), b_hi = vmovl_high_u8(b);
  uint32x4_t bias = vdupq_n_u32((16u << 16) + (1u << 15));
  uint32x4_t a0 = vmlal_n_u16(
      vmlal_n_u16(vmlal_n_u16(bias, vget_low_u16(r_lo), 16839), vget_low_u16(g_lo), 33059),
      vget_low_u16(b_lo), 6420);
  uint32x4_t a1 = vmlal_n_u16(
      vmlal_n_u16(vmlal_n_u16(bias, vget_high_u16(r_lo), 16839), vget_high_u16(g_lo), 33059),
      vget_high_u16(b_lo), 6420);
  uint32x4_t a2 = vmlal_n_u16(
      vmlal_n_u16(vmlal_n_u16(bias, vget_low_u16(r_hi), 16839), vget_low_u16(g_hi), 33059),
      vget_low_u16(b_hi), 6420);
  uint32x4_t a3 = vmlal_n_u16(
      vmlal_n_u16(vmlal_n_u16(bias, vget_high_u16(r_hi), 16839), vget_high_u16(g_hi), 33059),
      vget_high_u16(b_hi), 6420);
  uint16x8_t y_lo = vshrn_high_n_u32(vshrn_n_u32(a0, 16), a1, 16);
  uint16x8_t y_hi = vshrn_high_n_u32(vshrn_n_u32(a2, 16), a3, 16);
  return vcombine_u8(vqmovn_u16(y_lo), vqmovn_u16(y_hi));
}

static inline void neon_store_uv_8(
    uint8x16_t r0, uint8x16_t g0, uint8x16_t b0,
    uint8x16_t r1, uint8x16_t g1, uint8x16_t b1,
    uint8_t *u_dst, uint8_t *v_dst) {
  int16x8_t sr = vreinterpretq_s16_u16(vaddq_u16(vpaddlq_u8(r0), vpaddlq_u8(r1)));
  int16x8_t sg = vreinterpretq_s16_u16(vaddq_u16(vpaddlq_u8(g0), vpaddlq_u8(g1)));
  int16x8_t sb = vreinterpretq_s16_u16(vaddq_u16(vpaddlq_u8(b0), vpaddlq_u8(b1)));
  int32x4_t bias = vdupq_n_s32((128 << 18) + (1 << 17));
  int32x4_t u_lo = vmlal_n_s16(
      vmlal_n_s16(vmlal_n_s16(bias, vget_low_s16(sr), -9719), vget_low_s16(sg), -19081),
      vget_low_s16(sb), 28800);
  int32x4_t u_hi = vmlal_n_s16(
      vmlal_n_s16(vmlal_n_s16(bias, vget_high_s16(sr), -9719), vget_high_s16(sg), -19081),
      vget_high_s16(sb), 28800);
  int32x4_t v_lo = vmlal_n_s16(
      vmlal_n_s16(vmlal_n_s16(bias, vget_low_s16(sr), 28800), vget_low_s16(sg), -24116),
      vget_low_s16(sb), -4684);
  int32x4_t v_hi = vmlal_n_s16(
      vmlal_n_s16(vmlal_n_s16(bias, vget_high_s16(sr), 28800), vget_high_s16(sg), -24116),
      vget_high_s16(sb), -4684);
  int16x8_t u16 = vcombine_s16(vmovn_s32(vshrq_n_s32(u_lo, 18)), vmovn_s32(vshrq_n_s32(u_hi, 18)));
  int16x8_t v16 = vcombine_s16(vmovn_s32(vshrq_n_s32(v_lo, 18)), vmovn_s32(vshrq_n_s32(v_hi, 18)));
  vst1_u8(u_dst, vqmovun_s16(u16));
  vst1_u8(v_dst, vqmovun_s16(v16));
}

static inline uint8x16_t neon_fancy_chroma_16(const uint8_t *main_p, const uint8_t *other_p) {
  uint8x8_t um_a = vld1_u8(main_p);
  uint8x8_t um_b = vld1_u8(main_p + 1);
  uint8x8_t uo_a = vld1_u8(other_p);
  uint8x8_t uo_b = vld1_u8(other_p + 1);
  uint16x8_t c3 = vdupq_n_u16(3);
  uint16x8_t c8 = vdupq_n_u16(8);
  uint16x8_t sum_a = vmlaq_u16(vmovl_u8(uo_a), vmovl_u8(um_a), c3);
  uint16x8_t sum_b = vmlaq_u16(vmovl_u8(uo_b), vmovl_u8(um_b), c3);
  uint16x8_t even16 = vshrq_n_u16(vaddq_u16(vmlaq_u16(sum_b, sum_a, c3), c8), 4);
  uint16x8_t odd16 = vshrq_n_u16(vaddq_u16(vmlaq_u16(sum_a, sum_b, c3), c8), 4);
  uint8x8x2_t zp = vzip_u8(vmovn_u16(even16), vmovn_u16(odd16));
  return vcombine_u8(zp.val[0], zp.val[1]);
}

static inline void neon_yuv8_to_rgb(
    uint16x8_t y16, uint16x8_t u16, uint16x8_t v16,
    int16x8_t c14234, int16x8_t c8708, int16x8_t c17685,
    uint8x8_t *r_out, uint8x8_t *g_out, uint8x8_t *b_out) {
  int16x8_t y0 = vreinterpretq_s16_u16(vshrn_high_n_u32(
      vshrn_n_u32(vmull_n_u16(vget_low_u16(y16), 19077), 8),
      vmull_n_u16(vget_high_u16(y16), 19077), 8));
  int16x8_t rv = vreinterpretq_s16_u16(vshrn_high_n_u32(
      vshrn_n_u32(vmull_n_u16(vget_low_u16(v16), 26149), 8),
      vmull_n_u16(vget_high_u16(v16), 26149), 8));
  int16x8_t gu = vreinterpretq_s16_u16(vshrn_high_n_u32(
      vshrn_n_u32(vmull_n_u16(vget_low_u16(u16), 6419), 8),
      vmull_n_u16(vget_high_u16(u16), 6419), 8));
  int16x8_t gv = vreinterpretq_s16_u16(vshrn_high_n_u32(
      vshrn_n_u32(vmull_n_u16(vget_low_u16(v16), 13320), 8),
      vmull_n_u16(vget_high_u16(v16), 13320), 8));
  int16x8_t bu = vreinterpretq_s16_u16(vshrn_high_n_u32(
      vshrn_n_u32(vmull_n_u16(vget_low_u16(u16), 33050), 8),
      vmull_n_u16(vget_high_u16(u16), 33050), 8));
  int16x8_t r16 = vshrq_n_s16(vqaddq_s16(y0, vsubq_s16(rv, c14234)), 6);
  int16x8_t g16 = vshrq_n_s16(vqsubq_s16(vaddq_s16(y0, c8708), vaddq_s16(gu, gv)), 6);
  int16x8_t b16 = vshrq_n_s16(vqaddq_s16(y0, vsubq_s16(bu, c17685)), 6);
  *r_out = vqmovun_s16(r16);
  *g_out = vqmovun_s16(g16);
  *b_out = vqmovun_s16(b16);
}
#elif defined(__x86_64__)
static inline int color_has_avx512bw(void) {
  static int cached = -1;
  if (cached < 0) {
    cached = (__builtin_cpu_supports("avx512f") &&
              __builtin_cpu_supports("avx512bw") &&
              __builtin_cpu_supports("avx512vl")) ? 1 : 0;
  }
  return cached;
}

static inline int color_has_avx2(void) {
  static int cached = -1;
  if (cached < 0) cached = __builtin_cpu_supports("avx2") ? 1 : 0;
  return cached;
}

#define COL_AVX2_INLINE __attribute__((always_inline, target("avx2")))
#define COL_AVX2_ATTR __attribute__((target("avx2")))
#define COL_AVX512_INLINE __attribute__((always_inline, target("avx512f,avx512bw,avx512vl")))
#define COL_AVX512_ATTR __attribute__((target("avx512f,avx512bw,avx512vl")))

COL_AVX2_INLINE static inline void avx2_unpack_rgba8(
    const uint8_t *p, __m128i *r_lo, __m128i *g_lo, __m128i *b_lo) {
  __m256i px = _mm256_loadu_si256((const __m256i *)p);
  __m256i sh = _mm256_setr_epi8(
      0,4,8,12, 1,5,9,13, 2,6,10,14, -1,-1,-1,-1,
      0,4,8,12, 1,5,9,13, 2,6,10,14, -1,-1,-1,-1);
  __m256i sp = _mm256_shuffle_epi8(px, sh);
  __m128i lo = _mm256_castsi256_si128(sp);
  __m128i hi = _mm256_extracti128_si256(sp, 1);
  *r_lo = _mm_cvtepu8_epi16(_mm_unpacklo_epi32(lo, hi));
  *g_lo = _mm_cvtepu8_epi16(_mm_unpacklo_epi32(_mm_srli_si128(lo, 4), _mm_srli_si128(hi, 4)));
  *b_lo = _mm_cvtepu8_epi16(_mm_unpacklo_epi32(_mm_srli_si128(lo, 8), _mm_srli_si128(hi, 8)));
}

COL_AVX2_INLINE static inline void avx2_unpack_rgb8(
    const uint8_t *p, __m128i *r_lo, __m128i *g_lo, __m128i *b_lo) {
  __m128i a = _mm_loadu_si128((const __m128i *)p);
  __m128i b = _mm_loadl_epi64((const __m128i *)(p + 16));
  __m128i ab = _mm_alignr_epi8(b, a, 12);
  __m128i mr = _mm_setr_epi8(0, 3, 6, 9, -1,-1,-1,-1, -1,-1,-1,-1, -1,-1,-1,-1);
  __m128i mg = _mm_setr_epi8(1, 4, 7, 10,-1,-1,-1,-1, -1,-1,-1,-1, -1,-1,-1,-1);
  __m128i mb = _mm_setr_epi8(2, 5, 8, 11,-1,-1,-1,-1, -1,-1,-1,-1, -1,-1,-1,-1);
  *r_lo = _mm_cvtepu8_epi16(_mm_unpacklo_epi32(_mm_shuffle_epi8(a, mr), _mm_shuffle_epi8(ab, mr)));
  *g_lo = _mm_cvtepu8_epi16(_mm_unpacklo_epi32(_mm_shuffle_epi8(a, mg), _mm_shuffle_epi8(ab, mg)));
  *b_lo = _mm_cvtepu8_epi16(_mm_unpacklo_epi32(_mm_shuffle_epi8(a, mb), _mm_shuffle_epi8(ab, mb)));
}

COL_AVX2_INLINE static inline uint64_t avx2_y_8xu8(
    __m128i r16, __m128i g16, __m128i b16,
    __m128i crg, __m128i cbg, __m128i cy_bias) {
  __m128i rg_lo = _mm_unpacklo_epi16(r16, g16), rg_hi = _mm_unpackhi_epi16(r16, g16);
  __m128i bg_lo = _mm_unpacklo_epi16(b16, g16), bg_hi = _mm_unpackhi_epi16(b16, g16);
  __m128i y_lo = _mm_srli_epi32(_mm_add_epi32(_mm_add_epi32(_mm_madd_epi16(rg_lo, crg), _mm_madd_epi16(bg_lo, cbg)), cy_bias), 16);
  __m128i y_hi = _mm_srli_epi32(_mm_add_epi32(_mm_add_epi32(_mm_madd_epi16(rg_hi, crg), _mm_madd_epi16(bg_hi, cbg)), cy_bias), 16);
  __m128i y8 = _mm_packus_epi16(_mm_packs_epi32(y_lo, y_hi), _mm_setzero_si128());
  return (uint64_t)_mm_cvtsi128_si64(y8);
}

COL_AVX2_INLINE static inline void avx2_uv_4(
    __m128i r0, __m128i g0, __m128i b0,
    __m128i r1, __m128i g1, __m128i b1,
    __m128i c_urg, __m128i c_vrg, __m128i c_uvb, __m128i cuv_bias,
    uint8_t *u_dst, uint8_t *v_dst) {
  __m128i r2 = _mm_add_epi16(r0, r1);
  __m128i g2 = _mm_add_epi16(g0, g1);
  __m128i b2 = _mm_add_epi16(b0, b1);
  __m128i rg2 = _mm_hadd_epi16(r2, g2);
  __m128i r4_g4 = _mm_unpacklo_epi16(rg2, _mm_srli_si128(rg2, 8));
  __m128i b4_0 = _mm_unpacklo_epi16(_mm_hadd_epi16(b2, b2), _mm_setzero_si128());
  __m128i u32 = _mm_srai_epi32(_mm_add_epi32(_mm_add_epi32(_mm_madd_epi16(r4_g4, c_urg), _mm_mullo_epi32(b4_0, _mm_set1_epi32(28800))), cuv_bias), 18);
  __m128i v32 = _mm_srai_epi32(_mm_add_epi32(_mm_add_epi32(_mm_madd_epi16(r4_g4, c_vrg), _mm_mullo_epi32(b4_0, c_uvb)), cuv_bias), 18);
  uint32_t u_p = (uint32_t)_mm_cvtsi128_si32(_mm_packus_epi16(_mm_packs_epi32(u32, u32), _mm_setzero_si128()));
  uint32_t v_p = (uint32_t)_mm_cvtsi128_si32(_mm_packus_epi16(_mm_packs_epi32(v32, v32), _mm_setzero_si128()));
  memcpy(u_dst, &u_p, 4);
  memcpy(v_dst, &v_p, 4);
}

COL_AVX2_ATTR static void color_rgb_to_yuv420_avx2(
    const uint8_t *src, int32_t src_stride, int32_t is_rgba,
    int32_t w, int32_t h,
    uint8_t *y_plane, int32_t y_stride,
    uint8_t *u_plane, uint8_t *v_plane, int32_t uv_stride) {
  int32_t bpp = is_rgba ? 4 : 3;
  int32_t pair_rows = h / 2;
  __m128i crg = _mm_set1_epi32((16529 << 16) | 16839);
  __m128i cbg = _mm_set1_epi32((16530 << 16) | 6420);
  __m128i cy_bias = _mm_set1_epi32((16 << 16) + (1 << 15));
  __m128i c_urg = _mm_set1_epi32(((-19081 & 0xFFFF) << 16) | (-9719 & 0xFFFF));
  __m128i c_vrg = _mm_set1_epi32(((-24116 & 0xFFFF) << 16) | 28800);
  __m128i c_uvb = _mm_set1_epi32(-4684);
  __m128i cuv_bias = _mm_set1_epi32((128 << 18) + (1 << 17));
  for (int32_t rp = 0; rp < pair_rows; rp++) {
    const uint8_t *s0 = src + (rp * 2) * src_stride;
    const uint8_t *s1 = s0 + src_stride;
    uint8_t *y0 = y_plane + (rp * 2) * y_stride;
    uint8_t *y1 = y0 + y_stride;
    uint8_t *up = u_plane + rp * uv_stride;
    uint8_t *vp = v_plane + rp * uv_stride;
    int32_t x = 0;
    if (is_rgba) {
      while (x + 8 <= w) {
        __m128i r0, g0, b0, r1, g1, b1;
        avx2_unpack_rgba8(s0 + x * 4, &r0, &g0, &b0);
        avx2_unpack_rgba8(s1 + x * 4, &r1, &g1, &b1);
        uint64_t yv0 = avx2_y_8xu8(r0, g0, b0, crg, cbg, cy_bias);
        uint64_t yv1 = avx2_y_8xu8(r1, g1, b1, crg, cbg, cy_bias);
        memcpy(y0 + x, &yv0, 8);
        memcpy(y1 + x, &yv1, 8);
        avx2_uv_4(r0, g0, b0, r1, g1, b1, c_urg, c_vrg, c_uvb, cuv_bias, up + (x >> 1), vp + (x >> 1));
        x += 8;
      }
    } else {
      while (x + 8 <= w) {
        __m128i r0, g0, b0, r1, g1, b1;
        avx2_unpack_rgb8(s0 + x * 3, &r0, &g0, &b0);
        avx2_unpack_rgb8(s1 + x * 3, &r1, &g1, &b1);
        uint64_t yv0 = avx2_y_8xu8(r0, g0, b0, crg, cbg, cy_bias);
        uint64_t yv1 = avx2_y_8xu8(r1, g1, b1, crg, cbg, cy_bias);
        memcpy(y0 + x, &yv0, 8);
        memcpy(y1 + x, &yv1, 8);
        avx2_uv_4(r0, g0, b0, r1, g1, b1, c_urg, c_vrg, c_uvb, cuv_bias, up + (x >> 1), vp + (x >> 1));
        x += 8;
      }
    }
    while (x + 2 <= w) {
      const uint8_t *p00 = s0 + x * bpp, *p01 = p00 + bpp;
      const uint8_t *p10 = s1 + x * bpp, *p11 = p10 + bpp;
      int32_t r00 = p00[0], g00 = p00[1], b00 = p00[2];
      int32_t r01 = p01[0], g01 = p01[1], b01 = p01[2];
      int32_t r10 = p10[0], g10 = p10[1], b10 = p10[2];
      int32_t r11 = p11[0], g11 = p11[1], b11 = p11[2];
      y0[x] = rgb_to_y_c(r00, g00, b00);
      y0[x + 1] = rgb_to_y_c(r01, g01, b01);
      y1[x] = rgb_to_y_c(r10, g10, b10);
      y1[x + 1] = rgb_to_y_c(r11, g11, b11);
      up[x >> 1] = rgb4_to_u_c(r00 + r01 + r10 + r11, g00 + g01 + g10 + g11, b00 + b01 + b10 + b11);
      vp[x >> 1] = rgb4_to_v_c(r00 + r01 + r10 + r11, g00 + g01 + g10 + g11, b00 + b01 + b10 + b11);
      x += 2;
    }
    if (x < w) {
      const uint8_t *p00 = s0 + x * bpp, *p10 = s1 + x * bpp;
      int32_t r00 = p00[0], g00 = p00[1], b00 = p00[2];
      int32_t r10 = p10[0], g10 = p10[1], b10 = p10[2];
      y0[x] = rgb_to_y_c(r00, g00, b00);
      y1[x] = rgb_to_y_c(r10, g10, b10);
      up[x >> 1] = rgb4_to_u_c((r00 + r10) * 2, (g00 + g10) * 2, (b00 + b10) * 2);
      vp[x >> 1] = rgb4_to_v_c((r00 + r10) * 2, (g00 + g10) * 2, (b00 + b10) * 2);
    }
  }
  if ((h & 1) != 0) {
    int32_t sy = h - 1;
    const uint8_t *s0 = src + sy * src_stride;
    uint8_t *y0 = y_plane + sy * y_stride;
    uint8_t *up = u_plane + pair_rows * uv_stride;
    uint8_t *vp = v_plane + pair_rows * uv_stride;
    int32_t x = 0;
    while (x + 2 <= w) {
      const uint8_t *p0 = s0 + x * bpp, *p1 = p0 + bpp;
      int32_t r0 = p0[0], g0 = p0[1], b0 = p0[2];
      int32_t r1 = p1[0], g1 = p1[1], b1 = p1[2];
      y0[x] = rgb_to_y_c(r0, g0, b0);
      y0[x + 1] = rgb_to_y_c(r1, g1, b1);
      up[x >> 1] = rgb4_to_u_c((r0 + r1) * 2, (g0 + g1) * 2, (b0 + b1) * 2);
      vp[x >> 1] = rgb4_to_v_c((r0 + r1) * 2, (g0 + g1) * 2, (b0 + b1) * 2);
      x += 2;
    }
    if (x < w) {
      const uint8_t *p0 = s0 + x * bpp;
      int32_t r0 = p0[0], g0 = p0[1], b0 = p0[2];
      y0[x] = rgb_to_y_c(r0, g0, b0);
      up[x >> 1] = rgb4_to_u_c(r0 * 4, g0 * 4, b0 * 4);
      vp[x >> 1] = rgb4_to_v_c(r0 * 4, g0 * 4, b0 * 4);
    }
  }
}

COL_AVX2_INLINE static inline __m256i avx2_fancy_chroma_16(
    const uint8_t *main_p, const uint8_t *other_p) {
  __m128i um_a = _mm_cvtepu8_epi16(_mm_loadl_epi64((const __m128i *)main_p));
  __m128i um_b = _mm_cvtepu8_epi16(_mm_loadl_epi64((const __m128i *)(main_p + 1)));
  __m128i uo_a = _mm_cvtepu8_epi16(_mm_loadl_epi64((const __m128i *)other_p));
  __m128i uo_b = _mm_cvtepu8_epi16(_mm_loadl_epi64((const __m128i *)(other_p + 1)));
  __m128i c3 = _mm_set1_epi16(3), c8 = _mm_set1_epi16(8);
  __m128i sum_a = _mm_add_epi16(_mm_mullo_epi16(um_a, c3), uo_a);
  __m128i sum_b = _mm_add_epi16(_mm_mullo_epi16(um_b, c3), uo_b);
  __m128i even = _mm_srli_epi16(_mm_add_epi16(_mm_add_epi16(_mm_mullo_epi16(sum_a, c3), sum_b), c8), 4);
  __m128i odd  = _mm_srli_epi16(_mm_add_epi16(_mm_add_epi16(_mm_mullo_epi16(sum_b, c3), sum_a), c8), 4);
  return _mm256_set_m128i(_mm_unpackhi_epi16(even, odd), _mm_unpacklo_epi16(even, odd));
}

COL_AVX512_INLINE static inline __m512i avx512_fancy_chroma_32(
    const uint8_t *main_p, const uint8_t *other_p) {
  __m256i um_a = _mm256_cvtepu8_epi16(_mm_loadu_si128((const __m128i *)main_p));
  __m256i um_b = _mm256_cvtepu8_epi16(_mm_loadu_si128((const __m128i *)(main_p + 1)));
  __m256i uo_a = _mm256_cvtepu8_epi16(_mm_loadu_si128((const __m128i *)other_p));
  __m256i uo_b = _mm256_cvtepu8_epi16(_mm_loadu_si128((const __m128i *)(other_p + 1)));
  __m256i c3 = _mm256_set1_epi16(3), c8 = _mm256_set1_epi16(8);
  __m256i sum_a = _mm256_add_epi16(_mm256_mullo_epi16(um_a, c3), uo_a);
  __m256i sum_b = _mm256_add_epi16(_mm256_mullo_epi16(um_b, c3), uo_b);
  __m256i even = _mm256_srli_epi16(_mm256_add_epi16(_mm256_add_epi16(_mm256_mullo_epi16(sum_a, c3), sum_b), c8), 4);
  __m256i odd  = _mm256_srli_epi16(_mm256_add_epi16(_mm256_add_epi16(_mm256_mullo_epi16(sum_b, c3), sum_a), c8), 4);
  __m256i u_lo = _mm256_unpacklo_epi16(even, odd);
  __m256i u_hi = _mm256_unpackhi_epi16(even, odd);
  __m256i lo16 = _mm256_permute2x128_si256(u_lo, u_hi, 0x20);
  __m256i hi16 = _mm256_permute2x128_si256(u_lo, u_hi, 0x31);
  return _mm512_inserti64x4(_mm512_castsi256_si512(lo16), hi16, 1);
}

COL_AVX2_INLINE static inline void avx2_store_rgb16(
    __m256i r16, __m256i g16, __m256i b16, uint8_t *op, int32_t is_rgba,
    __m256i c255, __m256i rg_shuf, __m128i rgb_shuf) {
  __m256i rg = _mm256_shuffle_epi8(_mm256_packus_epi16(r16, g16), rg_shuf);
  if (is_rgba) {
    __m256i ba = _mm256_shuffle_epi8(_mm256_packus_epi16(b16, c255), rg_shuf);
    __m256i lo = _mm256_unpacklo_epi16(rg, ba);
    __m256i hi = _mm256_unpackhi_epi16(rg, ba);
    _mm256_storeu_si256((__m256i *)op, _mm256_permute2x128_si256(lo, hi, 0x20));
    _mm256_storeu_si256((__m256i *)(op + 32), _mm256_permute2x128_si256(lo, hi, 0x31));
  } else {
    __m256i ba = _mm256_shuffle_epi8(_mm256_packus_epi16(b16, c255), rg_shuf);
    __m256i lo = _mm256_unpacklo_epi16(rg, ba);
    __m256i hi = _mm256_unpackhi_epi16(rg, ba);
    __m128i q0 = _mm_shuffle_epi8(_mm256_castsi256_si128(lo), rgb_shuf);
    __m128i q1 = _mm_shuffle_epi8(_mm256_castsi256_si128(hi), rgb_shuf);
    __m128i q2 = _mm_shuffle_epi8(_mm256_extracti128_si256(lo, 1), rgb_shuf);
    __m128i q3 = _mm_shuffle_epi8(_mm256_extracti128_si256(hi, 1), rgb_shuf);
    __m128i w0 = _mm_or_si128(q0, _mm_slli_si128(q1, 12));
    __m128i w1 = _mm_or_si128(_mm_srli_si128(q1, 4), _mm_slli_si128(q2, 8));
    __m128i w2 = _mm_or_si128(_mm_srli_si128(q2, 8), _mm_slli_si128(q3, 4));
    _mm_storeu_si128((__m128i *)op, w0);
    _mm_storeu_si128((__m128i *)(op + 16), w1);
    _mm_storeu_si128((__m128i *)(op + 32), w2);
  }
}

COL_AVX512_ATTR static void color_yuv420_fancy_row_avx512(
    const uint8_t *yp, const uint8_t *um, const uint8_t *uo,
    const uint8_t *vm, const uint8_t *vo, uint8_t *out, int32_t w, int32_t is_rgba) {
  int32_t bpp = is_rgba ? 4 : 3;
  int32_t uv_w = (w + 1) >> 1;
  yuv_to_rgb_c(yp[0], (3 * um[0] + uo[0] + 2) >> 2, (3 * vm[0] + vo[0] + 2) >> 2, out, is_rgba);
  int32_t x = 1, cx = 0;
  uint8_t *op = out + bpp;
  if (x + 32 <= w - 1) {
    __m512i cy = _mm512_set1_epi16(19077), crv = _mm512_set1_epi16(26149);
    __m512i cgu = _mm512_set1_epi16(6419), cgv = _mm512_set1_epi16(13320);
    __m512i cbu = _mm512_set1_epi16((int16_t)33050U);
    __m512i c14234 = _mm512_set1_epi16(14234), c8708 = _mm512_set1_epi16(8708);
    __m512i c17685 = _mm512_set1_epi16(17685), c255 = _mm512_set1_epi16(255);
    __m256i rg_shuf = _mm256_setr_epi8(
        0,8, 1,9, 2,10, 3,11, 4,12, 5,13, 6,14, 7,15,
        0,8, 1,9, 2,10, 3,11, 4,12, 5,13, 6,14, 7,15);
    __m128i rgb_shuf = _mm_setr_epi8(0,1,2, 4,5,6, 8,9,10, 12,13,14, -1,-1,-1,-1);
    while (x + 32 <= w - 1) {
      __m512i y16 = _mm512_cvtepu8_epi16(_mm256_loadu_si256((const __m256i *)(yp + x)));
      __m512i u16 = avx512_fancy_chroma_32(um + cx, uo + cx);
      __m512i v16 = avx512_fancy_chroma_32(vm + cx, vo + cx);
      __m512i y0 = _mm512_mulhi_epu16(_mm512_slli_epi16(y16, 8), cy);
      __m512i rv = _mm512_mulhi_epu16(_mm512_slli_epi16(v16, 8), crv);
      __m512i gu = _mm512_mulhi_epu16(_mm512_slli_epi16(u16, 8), cgu);
      __m512i gv = _mm512_mulhi_epu16(_mm512_slli_epi16(v16, 8), cgv);
      __m512i bu = _mm512_mulhi_epu16(_mm512_slli_epi16(u16, 8), cbu);
      __m512i r16 = _mm512_srai_epi16(_mm512_adds_epi16(y0, _mm512_sub_epi16(rv, c14234)), 6);
      __m512i g16 = _mm512_srai_epi16(_mm512_subs_epi16(_mm512_add_epi16(y0, c8708), _mm512_add_epi16(gu, gv)), 6);
      __m512i b16 = _mm512_srai_epi16(_mm512_adds_epi16(y0, _mm512_sub_epi16(bu, c17685)), 6);
      __m256i c255_256 = _mm512_castsi512_si256(c255);
      avx2_store_rgb16(
          _mm512_castsi512_si256(r16), _mm512_castsi512_si256(g16),
          _mm512_castsi512_si256(b16), op, is_rgba, c255_256, rg_shuf, rgb_shuf);
      avx2_store_rgb16(
          _mm512_extracti64x4_epi64(r16, 1), _mm512_extracti64x4_epi64(g16, 1),
          _mm512_extracti64x4_epi64(b16, 1), op + 16 * bpp, is_rgba, c255_256, rg_shuf, rgb_shuf);
      cx += 16;
      x += 32;
      op += 32 * bpp;
    }
  }
  if (x + 16 <= w - 1) {
    __m256i cy = _mm256_set1_epi16(19077), crv = _mm256_set1_epi16(26149);
    __m256i cgu = _mm256_set1_epi16(6419), cgv = _mm256_set1_epi16(13320);
    __m256i cbu = _mm256_set1_epi16((int16_t)33050U);
    __m256i c14234 = _mm256_set1_epi16(14234), c8708 = _mm256_set1_epi16(8708);
    __m256i c17685 = _mm256_set1_epi16(17685), c255 = _mm256_set1_epi16(255);
    __m256i rg_shuf = _mm256_setr_epi8(
        0,8, 1,9, 2,10, 3,11, 4,12, 5,13, 6,14, 7,15,
        0,8, 1,9, 2,10, 3,11, 4,12, 5,13, 6,14, 7,15);
    __m128i rgb_shuf = _mm_setr_epi8(0,1,2, 4,5,6, 8,9,10, 12,13,14, -1,-1,-1,-1);
    while (x + 16 <= w - 1) {
      __m256i y16 = _mm256_cvtepu8_epi16(_mm_loadu_si128((const __m128i *)(yp + x)));
      __m256i u16 = avx2_fancy_chroma_16(um + cx, uo + cx);
      __m256i v16 = avx2_fancy_chroma_16(vm + cx, vo + cx);
      __m256i y0 = _mm256_mulhi_epu16(_mm256_slli_epi16(y16, 8), cy);
      __m256i rv = _mm256_mulhi_epu16(_mm256_slli_epi16(v16, 8), crv);
      __m256i gu = _mm256_mulhi_epu16(_mm256_slli_epi16(u16, 8), cgu);
      __m256i gv = _mm256_mulhi_epu16(_mm256_slli_epi16(v16, 8), cgv);
      __m256i bu = _mm256_mulhi_epu16(_mm256_slli_epi16(u16, 8), cbu);
      __m256i r16 = _mm256_srai_epi16(_mm256_adds_epi16(y0, _mm256_sub_epi16(rv, c14234)), 6);
      __m256i g16 = _mm256_srai_epi16(_mm256_subs_epi16(_mm256_add_epi16(y0, c8708), _mm256_add_epi16(gu, gv)), 6);
      __m256i b16 = _mm256_srai_epi16(_mm256_adds_epi16(y0, _mm256_sub_epi16(bu, c17685)), 6);
      avx2_store_rgb16(r16, g16, b16, op, is_rgba, c255, rg_shuf, rgb_shuf);
      cx += 8;
      x += 16;
      op += 16 * bpp;
    }
  }
  if (x + 1 < w) {
    int32_t ua = um[cx] * 3 + uo[cx], va = vm[cx] * 3 + vo[cx];
    while (x + 1 < w) {
      int32_t cx1 = cx + 1;
      int32_t ub = um[cx1] * 3 + uo[cx1], vb = vm[cx1] * 3 + vo[cx1];
      yuv_to_rgb_c(yp[x], (ua * 3 + ub + 8) >> 4, (va * 3 + vb + 8) >> 4, op, is_rgba);
      yuv_to_rgb_c(yp[x + 1], (ub * 3 + ua + 8) >> 4, (vb * 3 + va + 8) >> 4, op + bpp, is_rgba);
      ua = ub; va = vb; cx = cx1; op += bpp * 2; x += 2;
    }
  }
  if (x < w) {
    yuv_to_rgb_c(yp[x], (3 * um[uv_w - 1] + uo[uv_w - 1] + 2) >> 2,
                 (3 * vm[uv_w - 1] + vo[uv_w - 1] + 2) >> 2, op, is_rgba);
  }
}

COL_AVX2_ATTR static void color_yuv420_fancy_row_avx2(
    const uint8_t *yp, const uint8_t *um, const uint8_t *uo,
    const uint8_t *vm, const uint8_t *vo, uint8_t *out, int32_t w, int32_t is_rgba) {
  int32_t bpp = is_rgba ? 4 : 3;
  int32_t uv_w = (w + 1) >> 1;
  yuv_to_rgb_c(yp[0], (3 * um[0] + uo[0] + 2) >> 2, (3 * vm[0] + vo[0] + 2) >> 2, out, is_rgba);
  int32_t x = 1, cx = 0;
  uint8_t *op = out + bpp;
  if (x + 16 <= w - 1) {
    __m256i cy = _mm256_set1_epi16(19077), crv = _mm256_set1_epi16(26149);
    __m256i cgu = _mm256_set1_epi16(6419), cgv = _mm256_set1_epi16(13320);
    __m256i cbu = _mm256_set1_epi16((int16_t)33050U);
    __m256i c14234 = _mm256_set1_epi16(14234), c8708 = _mm256_set1_epi16(8708);
    __m256i c17685 = _mm256_set1_epi16(17685), c255 = _mm256_set1_epi16(255);
    __m256i rg_shuf = _mm256_setr_epi8(
        0,8, 1,9, 2,10, 3,11, 4,12, 5,13, 6,14, 7,15,
        0,8, 1,9, 2,10, 3,11, 4,12, 5,13, 6,14, 7,15);
    __m128i rgb_shuf = _mm_setr_epi8(0,1,2, 4,5,6, 8,9,10, 12,13,14, -1,-1,-1,-1);
    while (x + 16 <= w - 1) {
      __m256i y16 = _mm256_cvtepu8_epi16(_mm_loadu_si128((const __m128i *)(yp + x)));
      __m256i u16 = avx2_fancy_chroma_16(um + cx, uo + cx);
      __m256i v16 = avx2_fancy_chroma_16(vm + cx, vo + cx);
      __m256i y0 = _mm256_mulhi_epu16(_mm256_slli_epi16(y16, 8), cy);
      __m256i rv = _mm256_mulhi_epu16(_mm256_slli_epi16(v16, 8), crv);
      __m256i gu = _mm256_mulhi_epu16(_mm256_slli_epi16(u16, 8), cgu);
      __m256i gv = _mm256_mulhi_epu16(_mm256_slli_epi16(v16, 8), cgv);
      __m256i bu = _mm256_mulhi_epu16(_mm256_slli_epi16(u16, 8), cbu);
      __m256i r16 = _mm256_srai_epi16(_mm256_adds_epi16(y0, _mm256_sub_epi16(rv, c14234)), 6);
      __m256i g16 = _mm256_srai_epi16(_mm256_subs_epi16(_mm256_add_epi16(y0, c8708), _mm256_add_epi16(gu, gv)), 6);
      __m256i b16 = _mm256_srai_epi16(_mm256_adds_epi16(y0, _mm256_sub_epi16(bu, c17685)), 6);
      avx2_store_rgb16(r16, g16, b16, op, is_rgba, c255, rg_shuf, rgb_shuf);
      cx += 8;
      x += 16;
      op += 16 * bpp;
    }
  }
  if (x + 1 < w) {
    int32_t ua = um[cx] * 3 + uo[cx], va = vm[cx] * 3 + vo[cx];
    while (x + 1 < w) {
      int32_t cx1 = cx + 1;
      int32_t ub = um[cx1] * 3 + uo[cx1], vb = vm[cx1] * 3 + vo[cx1];
      yuv_to_rgb_c(yp[x], (ua * 3 + ub + 8) >> 4, (va * 3 + vb + 8) >> 4, op, is_rgba);
      yuv_to_rgb_c(yp[x + 1], (ub * 3 + ua + 8) >> 4, (vb * 3 + va + 8) >> 4, op + bpp, is_rgba);
      ua = ub; va = vb; cx = cx1; op += bpp * 2; x += 2;
    }
  }
  if (x < w) {
    yuv_to_rgb_c(yp[x], (3 * um[uv_w - 1] + uo[uv_w - 1] + 2) >> 2,
                 (3 * vm[uv_w - 1] + vo[uv_w - 1] + 2) >> 2, op, is_rgba);
  }
}
#endif

MOONBIT_FFI_EXPORT void color_rgb_to_yuv420_c(
    const uint8_t *src, int32_t src_stride, int32_t is_rgba,
    int32_t w, int32_t h,
    uint8_t *y_plane, int32_t y_stride,
    uint8_t *u_plane, uint8_t *v_plane, int32_t uv_stride) {
  if (w <= 0 || h <= 0) return;
#if defined(__x86_64__)
  if (w >= 8 && color_has_avx2()) {
    color_rgb_to_yuv420_avx2(src, src_stride, is_rgba, w, h, y_plane, y_stride, u_plane, v_plane, uv_stride);
    goto pad_planes;
  }
#endif
  int32_t bpp = is_rgba ? 4 : 3;
  int32_t pair_rows = h / 2;
  for (int32_t rp = 0; rp < pair_rows; rp++) {
    const uint8_t *s0 = src + (rp * 2) * src_stride;
    const uint8_t *s1 = s0 + src_stride;
    uint8_t *y0 = y_plane + (rp * 2) * y_stride;
    uint8_t *y1 = y0 + y_stride;
    uint8_t *up = u_plane + rp * uv_stride;
    uint8_t *vp = v_plane + rp * uv_stride;
    int32_t x = 0;
#if defined(__aarch64__)
    if (is_rgba) {
      while (x + 16 <= w) {
        uint8x16x4_t q0 = vld4q_u8(s0 + x * 4);
        uint8x16x4_t q1 = vld4q_u8(s1 + x * 4);
        vst1q_u8(y0 + x, neon_y_16(q0.val[0], q0.val[1], q0.val[2]));
        vst1q_u8(y1 + x, neon_y_16(q1.val[0], q1.val[1], q1.val[2]));
        neon_store_uv_8(q0.val[0], q0.val[1], q0.val[2], q1.val[0], q1.val[1], q1.val[2],
                        up + (x >> 1), vp + (x >> 1));
        x += 16;
      }
    } else {
      while (x + 16 <= w) {
        uint8x16x3_t q0 = vld3q_u8(s0 + x * 3);
        uint8x16x3_t q1 = vld3q_u8(s1 + x * 3);
        vst1q_u8(y0 + x, neon_y_16(q0.val[0], q0.val[1], q0.val[2]));
        vst1q_u8(y1 + x, neon_y_16(q1.val[0], q1.val[1], q1.val[2]));
        neon_store_uv_8(q0.val[0], q0.val[1], q0.val[2], q1.val[0], q1.val[1], q1.val[2],
                        up + (x >> 1), vp + (x >> 1));
        x += 16;
      }
    }
#endif
    while (x + 2 <= w) {
      const uint8_t *p00 = s0 + x * bpp, *p01 = p00 + bpp;
      const uint8_t *p10 = s1 + x * bpp, *p11 = p10 + bpp;
      int32_t r00 = p00[0], g00 = p00[1], b00 = p00[2];
      int32_t r01 = p01[0], g01 = p01[1], b01 = p01[2];
      int32_t r10 = p10[0], g10 = p10[1], b10 = p10[2];
      int32_t r11 = p11[0], g11 = p11[1], b11 = p11[2];
      y0[x] = rgb_to_y_c(r00, g00, b00);
      y0[x + 1] = rgb_to_y_c(r01, g01, b01);
      y1[x] = rgb_to_y_c(r10, g10, b10);
      y1[x + 1] = rgb_to_y_c(r11, g11, b11);
      up[x >> 1] = rgb4_to_u_c(r00 + r01 + r10 + r11, g00 + g01 + g10 + g11, b00 + b01 + b10 + b11);
      vp[x >> 1] = rgb4_to_v_c(r00 + r01 + r10 + r11, g00 + g01 + g10 + g11, b00 + b01 + b10 + b11);
      x += 2;
    }
    if (x < w) {
      const uint8_t *p00 = s0 + x * bpp, *p10 = s1 + x * bpp;
      int32_t r00 = p00[0], g00 = p00[1], b00 = p00[2];
      int32_t r10 = p10[0], g10 = p10[1], b10 = p10[2];
      y0[x] = rgb_to_y_c(r00, g00, b00);
      y1[x] = rgb_to_y_c(r10, g10, b10);
      up[x >> 1] = rgb4_to_u_c((r00 + r10) * 2, (g00 + g10) * 2, (b00 + b10) * 2);
      vp[x >> 1] = rgb4_to_v_c((r00 + r10) * 2, (g00 + g10) * 2, (b00 + b10) * 2);
    }
  }
  if ((h & 1) != 0) {
    int32_t sy = h - 1;
    const uint8_t *s0 = src + sy * src_stride;
    uint8_t *y0 = y_plane + sy * y_stride;
    uint8_t *up = u_plane + pair_rows * uv_stride;
    uint8_t *vp = v_plane + pair_rows * uv_stride;
    int32_t x = 0;
    while (x + 2 <= w) {
      const uint8_t *p0 = s0 + x * bpp, *p1 = p0 + bpp;
      int32_t r0 = p0[0], g0 = p0[1], b0 = p0[2];
      int32_t r1 = p1[0], g1 = p1[1], b1 = p1[2];
      y0[x] = rgb_to_y_c(r0, g0, b0);
      y0[x + 1] = rgb_to_y_c(r1, g1, b1);
      up[x >> 1] = rgb4_to_u_c((r0 + r1) * 2, (g0 + g1) * 2, (b0 + b1) * 2);
      vp[x >> 1] = rgb4_to_v_c((r0 + r1) * 2, (g0 + g1) * 2, (b0 + b1) * 2);
      x += 2;
    }
    if (x < w) {
      const uint8_t *p0 = s0 + x * bpp;
      int32_t r0 = p0[0], g0 = p0[1], b0 = p0[2];
      y0[x] = rgb_to_y_c(r0, g0, b0);
      up[x >> 1] = rgb4_to_u_c(r0 * 4, g0 * 4, b0 * 4);
      vp[x >> 1] = rgb4_to_v_c(r0 * 4, g0 * 4, b0 * 4);
    }
  }
pad_planes:
  if (w < y_stride) {
    for (int32_t y = 0; y < h; y++) {
      memset(y_plane + y * y_stride + w, y_plane[y * y_stride + w - 1], (size_t)(y_stride - w));
    }
  }
  int32_t mb_h = (h + 15) / 16;
  const uint8_t *last_y = y_plane + (h - 1) * y_stride;
  for (int32_t y = h; y < mb_h * 16; y++) {
    memcpy(y_plane + y * y_stride, last_y, (size_t)y_stride);
  }
  int32_t uv_w = (w + 1) / 2;
  int32_t uv_h = (h + 1) / 2;
  if (uv_w < uv_stride) {
    for (int32_t y = 0; y < uv_h; y++) {
      memset(u_plane + y * uv_stride + uv_w, u_plane[y * uv_stride + uv_w - 1], (size_t)(uv_stride - uv_w));
      memset(v_plane + y * uv_stride + uv_w, v_plane[y * uv_stride + uv_w - 1], (size_t)(uv_stride - uv_w));
    }
  }
  const uint8_t *last_u = u_plane + (uv_h - 1) * uv_stride;
  const uint8_t *last_v = v_plane + (uv_h - 1) * uv_stride;
  for (int32_t y = uv_h; y < mb_h * 8; y++) {
    memcpy(u_plane + y * uv_stride, last_u, (size_t)uv_stride);
    memcpy(v_plane + y * uv_stride, last_v, (size_t)uv_stride);
  }
}

MOONBIT_FFI_EXPORT void color_yuv420_fancy_row_c(
    const uint8_t *y_buf, int32_t y_off,
    const uint8_t *u_buf, int32_t u_off_main, int32_t u_off_other,
    const uint8_t *v_buf, int32_t v_off_main, int32_t v_off_other,
    uint8_t *dst, int32_t dst_off, int32_t w, int32_t is_rgba) {
  if (w <= 0) return;
  const uint8_t *yp = y_buf + y_off;
  const uint8_t *um = u_buf + u_off_main;
  const uint8_t *uo = u_buf + u_off_other;
  const uint8_t *vm = v_buf + v_off_main;
  const uint8_t *vo = v_buf + v_off_other;
  uint8_t *out = dst + dst_off;
#if defined(__x86_64__)
  if (w >= 34 && color_has_avx512bw()) {
    color_yuv420_fancy_row_avx512(yp, um, uo, vm, vo, out, w, is_rgba);
    return;
  }
  if (w >= 18 && color_has_avx2()) {
    color_yuv420_fancy_row_avx2(yp, um, uo, vm, vo, out, w, is_rgba);
    return;
  }
#endif
  int32_t bpp = is_rgba ? 4 : 3;
  int32_t uv_w = (w + 1) >> 1;
  yuv_to_rgb_c(yp[0], (3 * um[0] + uo[0] + 2) >> 2, (3 * vm[0] + vo[0] + 2) >> 2, out, is_rgba);
  int32_t x = 1, cx = 0;
  uint8_t *op = out + bpp;
#if defined(__aarch64__)
  if (x + 16 <= w - 1) {
    int16x8_t c14234 = vdupq_n_s16(14234), c8708 = vdupq_n_s16(8708), c17685 = vdupq_n_s16(17685);
    uint8x16_t a_ff = vdupq_n_u8(0xFF);
    while (x + 16 <= w - 1) {
      uint8x16_t yv8 = vld1q_u8(yp + x);
      uint8x16_t uv8 = neon_fancy_chroma_16(um + cx, uo + cx);
      uint8x16_t vv8 = neon_fancy_chroma_16(vm + cx, vo + cx);
      uint8x8_t r_lo, g_lo, b_lo, r_hi, g_hi, b_hi;
      neon_yuv8_to_rgb(
          vmovl_u8(vget_low_u8(yv8)),
          vmovl_u8(vget_low_u8(uv8)),
          vmovl_u8(vget_low_u8(vv8)),
          c14234, c8708, c17685, &r_lo, &g_lo, &b_lo);
      neon_yuv8_to_rgb(
          vmovl_high_u8(yv8),
          vmovl_high_u8(uv8),
          vmovl_high_u8(vv8),
          c14234, c8708, c17685, &r_hi, &g_hi, &b_hi);
      if (is_rgba) {
        uint8x16x4_t q = {{ vcombine_u8(r_lo, r_hi), vcombine_u8(g_lo, g_hi),
                            vcombine_u8(b_lo, b_hi), a_ff }};
        vst4q_u8(op, q);
        op += 64;
      } else {
        uint8x16x3_t q = {{ vcombine_u8(r_lo, r_hi), vcombine_u8(g_lo, g_hi),
                            vcombine_u8(b_lo, b_hi) }};
        vst3q_u8(op, q);
        op += 48;
      }
      cx += 8;
      x += 16;
    }
  }
#endif
  if (x + 1 < w) {
    int32_t ua = um[cx] * 3 + uo[cx];
    int32_t va = vm[cx] * 3 + vo[cx];
    while (x + 1 < w) {
      int32_t cx1 = cx + 1;
      int32_t ub = um[cx1] * 3 + uo[cx1];
      int32_t vb = vm[cx1] * 3 + vo[cx1];
      yuv_to_rgb_c(yp[x], (ua * 3 + ub + 8) >> 4, (va * 3 + vb + 8) >> 4, op, is_rgba);
      yuv_to_rgb_c(yp[x + 1], (ub * 3 + ua + 8) >> 4, (vb * 3 + va + 8) >> 4, op + bpp, is_rgba);
      ua = ub;
      va = vb;
      cx = cx1;
      op += bpp * 2;
      x += 2;
    }
  }
  if (x < w) {
    yuv_to_rgb_c(yp[x], (3 * um[uv_w - 1] + uo[uv_w - 1] + 2) >> 2,
                 (3 * vm[uv_w - 1] + vo[uv_w - 1] + 2) >> 2, op, is_rgba);
  }
}

MOONBIT_FFI_EXPORT void color_yuv420_to_rgb_full_c(
    const uint8_t *y_plane, int32_t y_stride,
    const uint8_t *u_plane, const uint8_t *v_plane, int32_t uv_stride,
    uint8_t *dst, int32_t dst_stride,
    int32_t w, int32_t h, int32_t is_rgba) {
  if (w <= 0 || h <= 0) return;
  int32_t uv_h = (h + 1) >> 1;
#if defined(__x86_64__)
  if (w >= 34 && color_has_avx512bw()) {
    for (int32_t r = 0; r < h; r++) {
      int32_t cy = r >> 1;
      int32_t uv_main = cy * uv_stride;
      int32_t uv_other = (r == 0 || r == h - 1) ? uv_main
          : ((r & 1) == 0 ? (cy - 1) * uv_stride
          : (cy + 1 < uv_h ? (cy + 1) * uv_stride : uv_main));
      color_yuv420_fancy_row_avx512(
          y_plane + r * y_stride, u_plane + uv_main, u_plane + uv_other,
          v_plane + uv_main, v_plane + uv_other, dst + r * dst_stride, w, is_rgba);
    }
    return;
  }
  if (w >= 18 && color_has_avx2()) {
    for (int32_t r = 0; r < h; r++) {
      int32_t cy = r >> 1;
      int32_t uv_main = cy * uv_stride;
      int32_t uv_other = (r == 0 || r == h - 1) ? uv_main
          : ((r & 1) == 0 ? (cy - 1) * uv_stride
          : (cy + 1 < uv_h ? (cy + 1) * uv_stride : uv_main));
      color_yuv420_fancy_row_avx2(
          y_plane + r * y_stride, u_plane + uv_main, u_plane + uv_other,
          v_plane + uv_main, v_plane + uv_other, dst + r * dst_stride, w, is_rgba);
    }
    return;
  }
#endif
  for (int32_t r = 0; r < h; r++) {
    int32_t cy = r >> 1;
    int32_t uv_main = cy * uv_stride;
    int32_t uv_other = (r == 0 || r == h - 1) ? uv_main
        : ((r & 1) == 0 ? (cy - 1) * uv_stride
        : (cy + 1 < uv_h ? (cy + 1) * uv_stride : uv_main));
    color_yuv420_fancy_row_c(
        y_plane, r * y_stride, u_plane, uv_main, uv_other,
        v_plane, uv_main, uv_other, dst, r * dst_stride, w, is_rgba);
  }
}
