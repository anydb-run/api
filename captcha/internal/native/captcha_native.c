#include <math.h>
#include <stdint.h>

#if defined(__aarch64__) || defined(_M_ARM64)
#include <arm_neon.h>
#elif defined(__x86_64__) || defined(_M_X64)
#include <immintrin.h>
#endif

#define SKY_STEP 8
#define SKY_SHIFT 9

static inline void wheel_rgb_f32(float h, float *tr, float *tg, float *tb) {
  float s = sinf(h);
  float c = cosf(h);
  float mid = 0.5f - 0.25f * c;
  float side = 0.4330127f * s;
  *tr = 0.5f + 0.5f * c;
  *tg = mid + side;
  *tb = mid - side;
}

void captcha_sky_init_nodes_c(
    int32_t w, int32_t h, int32_t stride, int32_t rows,
    float s, float c, float hue, float offset, float phase, float spin, float freq,
    float *nodes) {
  int32_t n = stride * rows;
  float *p_s  = nodes;
  float *p_c  = nodes + n;
  float *p_a0 = nodes + n * 2;
  float *p_b0 = nodes + n * 3;
  float *p_a1 = nodes + n * 4;
  float *p_b1 = nodes + n * 5;
  float *p_a2 = nodes + n * 6;
  float *p_b2 = nodes + n * 7;
  double inv_wf = (double)SKY_STEP / (double)w;
  double inv_hf = (double)SKY_STEP / (double)h;
  double hue_d = (double)hue;
  double off_d = (double)offset;
  double phase_d = (double)phase;
  double spin_d = (double)spin;
  double freq_d = (double)freq;
  int32_t idx = 0;
  for (int32_t gy = 0; gy < rows; gy++) {
    double y = (double)gy * inv_hf - 0.5;
    double y2 = y * y;
    float yf = (float)y;
    float yf_s = yf * s;
    float yf_c = yf * c;
    for (int32_t gx = 0; gx < stride; gx++, idx++) {
      double x = (double)gx * inv_wf - 0.5;
      double twist = spin_d * exp(-4.5 * (x * x + y2));
      double sn = sin(twist);
      double cs = cos(twist);
      float xf = (float)x;
      double u = (double)(xf * c - yf_s);
      double v = (double)(xf * s + yf_c);
      double a = u * cs - v * sn;
      double b = u * sn + v * cs;
      double wave = a + 0.23 * sin(b * freq_d + phase_d) + 0.055 * cos(a * 9.0 + b * 14.0);
      double ridge = b + 0.18 * sin(wave * 6.0 + phase_d) + 0.04 * cos(wave * 18.0 - b * 3.0);
      float tr, tg, tb;
      wheel_rgb_f32((float)(hue_d + off_d * (0.55 + sin(wave * 4.0 - b * 2.0) * 0.55)), &tr, &tg, &tb);
      double abs_r = ridge < 0.0 ? -ridge : ridge;
      float density8 = (float)(0.28 + 0.72 * exp(-6.0 * abs_r)) * 8.0f;
      double ph = ridge * 27.0 + wave * 5.0 + phase_d;
      p_s[idx] = (float)sin(ph);
      p_c[idx] = (float)cos(ph);
      p_a0[idx] = 40.5f + density8 * (8.0f + 42.0f * tr);
      p_b0[idx] = density8 * (7.0f + 36.0f * tr);
      p_a1[idx] = 72.5f + density8 * (8.0f + 42.0f * tg);
      p_b1[idx] = density8 * (7.0f + 36.0f * tg);
      p_a2[idx] = 176.5f + density8 * (8.0f + 42.0f * tb);
      p_b2[idx] = density8 * (7.0f + 36.0f * tb);
    }
  }
}

#if defined(__x86_64__) || defined(_M_X64)
static __attribute__((noinline, target("avx2"))) void eval_nodes_row_avx2(
    const float *p_s, const float *p_c,
    const float *p_a0, const float *p_b0,
    const float *p_a1, const float *p_b1,
    const float *p_a2, const float *p_b2,
    int32_t stride, float sin_t, float cos_t, uint64_t *dst) {
  __m256 v_half = _mm256_set1_ps(0.5f);
  __m256 v_sin = _mm256_set1_ps(sin_t);
  __m256 v_cos = _mm256_set1_ps(cos_t);
  int32_t gx = 0;
  for (; gx + 8 <= stride; gx += 8) {
    __m256 s = _mm256_loadu_ps(p_s + gx);
    __m256 c = _mm256_loadu_ps(p_c + gx);
    __m256 d = _mm256_add_ps(v_half, _mm256_mul_ps(v_half, _mm256_sub_ps(_mm256_mul_ps(s, v_cos), _mm256_mul_ps(c, v_sin))));
    __m256 v = _mm256_mul_ps(_mm256_mul_ps(d, d), d);
    __m256i i0 = _mm256_cvttps_epi32(_mm256_add_ps(_mm256_loadu_ps(p_a0 + gx), _mm256_mul_ps(_mm256_loadu_ps(p_b0 + gx), v)));
    __m256i i1 = _mm256_cvttps_epi32(_mm256_add_ps(_mm256_loadu_ps(p_a1 + gx), _mm256_mul_ps(_mm256_loadu_ps(p_b1 + gx), v)));
    __m256i i2 = _mm256_cvttps_epi32(_mm256_add_ps(_mm256_loadu_ps(p_a2 + gx), _mm256_mul_ps(_mm256_loadu_ps(p_b2 + gx), v)));
    int32_t t0[8], t1[8], t2[8];
    _mm256_storeu_si256((__m256i *)t0, i0);
    _mm256_storeu_si256((__m256i *)t1, i1);
    _mm256_storeu_si256((__m256i *)t2, i2);
    for (int k = 0; k < 8; k++) {
      dst[gx + k] = (uint64_t)(uint32_t)t0[k] | ((uint64_t)(uint32_t)t1[k] << 20) | ((uint64_t)(uint32_t)t2[k] << 40);
    }
  }
  for (; gx < stride; gx++) {
    float d = 0.5f + 0.5f * (p_s[gx] * cos_t - p_c[gx] * sin_t);
    float v = d * d * d;
    uint64_t c0 = (uint64_t)(int32_t)(p_a0[gx] + p_b0[gx] * v);
    uint64_t c1 = (uint64_t)(int32_t)(p_a1[gx] + p_b1[gx] * v);
    uint64_t c2 = (uint64_t)(int32_t)(p_a2[gx] + p_b2[gx] * v);
    dst[gx] = c0 | (c1 << 20) | (c2 << 40);
  }
}

static inline int captcha_has_avx2(void) {
  static int32_t cached = -1;
  if (cached < 0) cached = __builtin_cpu_supports("avx2") ? 1 : 0;
  return cached;
}
#endif

static inline void eval_nodes_row(
    const float *p_s, const float *p_c,
    const float *p_a0, const float *p_b0,
    const float *p_a1, const float *p_b1,
    const float *p_a2, const float *p_b2,
    int32_t stride, float sin_t, float cos_t, uint64_t *dst) {
#if defined(__aarch64__) || defined(_M_ARM64)
  float32x4_t v_half = vdupq_n_f32(0.5f);
  float32x4_t v_sin = vdupq_n_f32(sin_t);
  float32x4_t v_cos = vdupq_n_f32(cos_t);
  int32_t gx = 0;
  for (; gx + 4 <= stride; gx += 4) {
    float32x4_t s = vld1q_f32(p_s + gx);
    float32x4_t c = vld1q_f32(p_c + gx);
    float32x4_t d = vfmaq_f32(v_half, v_half, vsubq_f32(vmulq_f32(s, v_cos), vmulq_f32(c, v_sin)));
    float32x4_t v = vmulq_f32(vmulq_f32(d, d), d);
    int32x4_t i0 = vcvtq_s32_f32(vfmaq_f32(vld1q_f32(p_a0 + gx), vld1q_f32(p_b0 + gx), v));
    int32x4_t i1 = vcvtq_s32_f32(vfmaq_f32(vld1q_f32(p_a1 + gx), vld1q_f32(p_b1 + gx), v));
    int32x4_t i2 = vcvtq_s32_f32(vfmaq_f32(vld1q_f32(p_a2 + gx), vld1q_f32(p_b2 + gx), v));
    uint64x2_t lo0 = vmovl_u32(vreinterpret_u32_s32(vget_low_s32(i0)));
    uint64x2_t hi0 = vmovl_u32(vreinterpret_u32_s32(vget_high_s32(i0)));
    uint64x2_t lo1 = vmovl_u32(vreinterpret_u32_s32(vget_low_s32(i1)));
    uint64x2_t hi1 = vmovl_u32(vreinterpret_u32_s32(vget_high_s32(i1)));
    uint64x2_t lo2 = vmovl_u32(vreinterpret_u32_s32(vget_low_s32(i2)));
    uint64x2_t hi2 = vmovl_u32(vreinterpret_u32_s32(vget_high_s32(i2)));
    uint64x2_t p0 = vorrq_u64(vorrq_u64(lo0, vshlq_n_u64(lo1, 20)), vshlq_n_u64(lo2, 40));
    uint64x2_t p1 = vorrq_u64(vorrq_u64(hi0, vshlq_n_u64(hi1, 20)), vshlq_n_u64(hi2, 40));
    vst1q_u64(dst + gx, p0);
    vst1q_u64(dst + gx + 2, p1);
  }
  for (; gx < stride; gx++) {
    float d = 0.5f + 0.5f * (p_s[gx] * cos_t - p_c[gx] * sin_t);
    float v = d * d * d;
    uint64_t c0 = (uint64_t)(int32_t)(p_a0[gx] + p_b0[gx] * v);
    uint64_t c1 = (uint64_t)(int32_t)(p_a1[gx] + p_b1[gx] * v);
    uint64_t c2 = (uint64_t)(int32_t)(p_a2[gx] + p_b2[gx] * v);
    dst[gx] = c0 | (c1 << 20) | (c2 << 40);
  }
#elif defined(__x86_64__) || defined(_M_X64)
  if (captcha_has_avx2()) {
    eval_nodes_row_avx2(p_s, p_c, p_a0, p_b0, p_a1, p_b1, p_a2, p_b2, stride, sin_t, cos_t, dst);
    return;
  }
  for (int32_t gx = 0; gx < stride; gx++) {
    float d = 0.5f + 0.5f * (p_s[gx] * cos_t - p_c[gx] * sin_t);
    float v = d * d * d;
    uint64_t c0 = (uint64_t)(int32_t)(p_a0[gx] + p_b0[gx] * v);
    uint64_t c1 = (uint64_t)(int32_t)(p_a1[gx] + p_b1[gx] * v);
    uint64_t c2 = (uint64_t)(int32_t)(p_a2[gx] + p_b2[gx] * v);
    dst[gx] = c0 | (c1 << 20) | (c2 << 40);
  }
#else
  for (int32_t gx = 0; gx < stride; gx++) {
    float d = 0.5f + 0.5f * (p_s[gx] * cos_t - p_c[gx] * sin_t);
    float v = d * d * d;
    uint64_t c0 = (uint64_t)(int32_t)(p_a0[gx] + p_b0[gx] * v);
    uint64_t c1 = (uint64_t)(int32_t)(p_a1[gx] + p_b1[gx] * v);
    uint64_t c2 = (uint64_t)(int32_t)(p_a2[gx] + p_b2[gx] * v);
    dst[gx] = c0 | (c1 << 20) | (c2 << 40);
  }
#endif
}

void captcha_sky_paint_c(
    int32_t w, int32_t h, int32_t stride, int32_t rows,
    const float *nodes, uint64_t *row0, uint64_t *row1,
    float sin_t, float cos_t, uint8_t *rgb) {
  int32_t n = stride * rows;
  const float *p_s  = nodes;
  const float *p_c  = nodes + n;
  const float *p_a0 = nodes + n * 2;
  const float *p_b0 = nodes + n * 3;
  const float *p_a1 = nodes + n * 4;
  const float *p_b1 = nodes + n * 5;
  const float *p_a2 = nodes + n * 6;
  const float *p_b2 = nodes + n * 7;
  uint64_t *top = row0;
  uint64_t *bot = row1;
  int32_t line_stride = w * 3;
  int32_t out_y = 0, row_off = 0, row_base = 0;
  for (int32_t gy = 0; gy < rows; gy++, row_base += stride) {
    eval_nodes_row(
        p_s + row_base, p_c + row_base,
        p_a0 + row_base, p_b0 + row_base,
        p_a1 + row_base, p_b1 + row_base,
        p_a2 + row_base, p_b2 + row_base,
        stride, sin_t, cos_t, bot);
    if (gy > 0) {
      for (int32_t dy = 0; dy < SKY_STEP && out_y < h; dy++) {
        uint64_t w_top = (uint64_t)(SKY_STEP - dy);
        uint64_t w_bot = (uint64_t)dy;
        uint64_t left = top[0] * w_top + bot[0] * w_bot;
        int32_t x = 0, i = 0;
        uint8_t *po = rgb + row_off;
        while (x + SKY_STEP <= w) {
          uint64_t right = top[i + 1] * w_top + bot[i + 1] * w_bot;
          uint64_t delta = right - left;
          uint64_t pixel = left * 8ULL;
          for (int k = 0; k < 8; k++) {
            po[k * 3 + 0] = (uint8_t)(pixel >> SKY_SHIFT);
            po[k * 3 + 1] = (uint8_t)(pixel >> (SKY_SHIFT + 20));
            po[k * 3 + 2] = (uint8_t)(pixel >> (SKY_SHIFT + 40));
            pixel += delta;
          }
          po += 24;
          left = right;
          x += SKY_STEP;
          i += 1;
        }
        if (x < w) {
          uint64_t right = top[i + 1] * w_top + bot[i + 1] * w_bot;
          uint64_t delta = right - left;
          uint64_t pixel = left * 8ULL;
          int32_t rem = w - x;
          for (int32_t dx = 0; dx < rem; dx++) {
            po[0] = (uint8_t)(pixel >> SKY_SHIFT);
            po[1] = (uint8_t)(pixel >> (SKY_SHIFT + 20));
            po[2] = (uint8_t)(pixel >> (SKY_SHIFT + 40));
            pixel += delta;
            po += 3;
          }
        }
        out_y++;
        row_off += line_stride;
      }
    }
    uint64_t *tmp = top;
    top = bot;
    bot = tmp;
  }
}

static inline int32_t fast_ceil_clamp_c(float v, int32_t limit) {
  if (v <= 0.0f) return 0;
  if (v >= (float)limit) return limit;
  int32_t i = (int32_t)v;
  return (float)i < v ? i + 1 : i;
}

static inline int32_t fast_floor_p1_clamp_c(float v, int32_t limit) {
  if (v < 0.0f) return 0;
  if (v >= (float)(limit - 1)) return limit;
  return (int32_t)v + 1;
}

void captcha_splat_beads_c(
    uint8_t *rgb, int32_t w, int32_t h,
    float scale, float radius, float inv_r2,
    int32_t count,
    const float *bx, const float *by,
    const float *br, const float *bg, const float *bb) {
  int32_t stride = w * 3;
  float d2q = 2.0f * inv_r2;
  for (int32_t i = 0; i < count; i++) {
    float x = bx[i] * scale;
    float y = by[i] * scale;
    int32_t left = fast_ceil_clamp_c(x - radius, w);
    int32_t right = fast_floor_p1_clamp_c(x + radius, w);
    int32_t top = fast_ceil_clamp_c(y - radius, h);
    int32_t bottom = fast_floor_p1_clamp_c(y + radius, h);
    if (left >= right || top >= bottom) continue;
    float lr = br[i], lg = bg[i], lb = bb[i];
    float dx0 = (float)left - x;
    float dy0 = (float)top - y;
    float df0 = (2.0f * dx0 + 1.0f) * inv_r2;
    float dy_step = (2.0f * dy0 + 1.0f) * inv_r2;
    float row_s = 1.0f - dy0 * dy0 * inv_r2 - dx0 * dx0 * inv_r2;
    int32_t row_off = top * stride + left * 3;
    for (int32_t py = top; py < bottom; py++) {
      float strength = row_s;
      float df = df0;
      uint8_t *po = rgb + row_off;
      for (int32_t px = left; px < right; px++, po += 3) {
        if (strength > 0.0f) {
          int32_t sr = (int32_t)po[0] + (int32_t)(strength * lr);
          int32_t sg = (int32_t)po[1] + (int32_t)(strength * lg);
          int32_t sb = (int32_t)po[2] + (int32_t)(strength * lb);
          po[0] = sr >= 255 ? 255 : (uint8_t)sr;
          po[1] = sg >= 255 ? 255 : (uint8_t)sg;
          po[2] = sb >= 255 ? 255 : (uint8_t)sb;
        }
        strength -= df;
        df += d2q;
      }
      row_s -= dy_step;
      dy_step += d2q;
      row_off += stride;
    }
  }
}
