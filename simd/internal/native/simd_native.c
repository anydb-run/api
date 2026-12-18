#include <stdint.h>
#include <string.h>
#include <moonbit.h>

#if !defined(__GNUC__) && !defined(__clang__)
#ifndef __builtin_expect
#define __builtin_expect(x, v) (x)
#endif
#endif

/* SimdLevel integer mapping matching simd.SimdLevel:
 *   0 = Scalar
 *   1 = Sse42
 *   2 = Avx2
 *   3 = Avx512
 *   4 = Neon
 */
#define SIMD_LEVEL_SCALAR 0
#define SIMD_LEVEL_SSE42  1
#define SIMD_LEVEL_AVX2   2
#define SIMD_LEVEL_AVX512 3
#define SIMD_LEVEL_NEON   4

static int32_t g_force_scalar = 0;
static int32_t g_detected_level = -1;

/* ---------- Portable C Scalar Fallbacks ---------- */

static int32_t scalar_find_byte(const uint8_t *p, int32_t from, int32_t end, uint8_t t) {
  if (from >= end) return -1;
  const uint8_t *hit = (const uint8_t *)memchr(p + from, t, (size_t)(end - from));
  return hit ? (int32_t)(hit - p) : -1;
}

static int32_t scalar_find_crlf(const uint8_t *p, int32_t from, int32_t end) {
  if (end - from < 2) return -1;
  int32_t i = from + 1;
  while (i < end) {
    const uint8_t *hit = (const uint8_t *)memchr(p + i, '\n', (size_t)(end - i));
    if (!hit) return -1;
    int32_t pos = (int32_t)(hit - p);
    if (p[pos - 1] == (uint8_t)'\r') return pos - 1;
    i = pos + 1;
  }
  return -1;
}

static int32_t scalar_find_crlf2(const uint8_t *p, int32_t from, int32_t end) {
  if (end - from < 4) return -1;
  int32_t i = from + 3;
  while (i < end) {
    const uint8_t *hit = (const uint8_t *)memchr(p + i, '\n', (size_t)(end - i));
    if (!hit) return -1;
    int32_t pos = (int32_t)(hit - p);
    if (p[pos - 1] == (uint8_t)'\r' &&
        p[pos - 2] == (uint8_t)'\n' &&
        p[pos - 3] == (uint8_t)'\r') {
      return pos - 3;
    }
    i = pos + 1;
  }
  return -1;
}

static int32_t scalar_is_all_ascii(const uint8_t *p, int32_t from, int32_t end) {
  int32_t i = from;
  uint64_t acc = 0ULL;
  while (i + 8 <= end) {
    uint64_t v;
    memcpy(&v, p + i, 8);
    acc |= v;
    i += 8;
  }
  if ((acc & 0x8080808080808080ULL) != 0ULL) return 0;
  uint8_t tail = 0;
  while (i < end) {
    tail |= p[i++];
  }
  return (tail & 0x80U) == 0U ? 1 : 0;
}

static inline int is_bad_ctl_u8(uint8_t b, int32_t allow_tab) {
  return (b < 0x20U && !(allow_tab && b == (uint8_t)'\t')) || b == 0x7fU;
}

static int32_t scalar_has_bad_ctl(const uint8_t *p, int32_t from, int32_t end, int32_t allow_tab) {
  for (int32_t i = from; i < end; i++) {
    if (is_bad_ctl_u8(p[i], allow_tab)) return 1;
  }
  return 0;
}

static int32_t scalar_scan_field_value(const uint8_t *p, int32_t from, int32_t end) {
  int32_t bad_ctl = 0;
  int32_t non_ascii = 0;
  for (int32_t i = from; i < end; i++) {
    uint8_t b = p[i];
    if (b >= 0x80U) non_ascii = 1;
    if (is_bad_ctl_u8(b, 1)) {
      bad_ctl = 1;
      break;
    }
  }
  if (bad_ctl && !non_ascii) {
    non_ascii = scalar_is_all_ascii(p, from, end) ? 0 : 1;
  }
  return (bad_ctl ? 1 : 0) | (non_ascii ? 2 : 0);
}

static int32_t scalar_eq_ascii_ignore_case(
  const uint8_t *a, int32_t a_off,
  const uint8_t *b, int32_t b_off,
  int32_t len
) {
  for (int32_t i = 0; i < len; i++) {
    uint8_t ca = a[a_off + i];
    uint8_t cb = b[b_off + i];
    if (ca != cb) {
      uint8_t da = (uint8_t)(ca | 0x20U);
      if (da != (uint8_t)(cb | 0x20U) || da < (uint8_t)'a' || da > (uint8_t)'z') {
        return 0;
      }
    }
  }
  return 1;
}

/* ---------- Architecture Backends ---------- */

#if defined(_WIN32) || defined(_MSC_VER)
#include <intrin.h>
#endif

#if defined(__GNUC__) || defined(__clang__)
#define SIMD_TARGET(t) __attribute__((target(t)))
static inline int simd_ctz32(uint32_t m) { return __builtin_ctz(m); }
static inline int simd_ctz64(uint64_t m) { return __builtin_ctzll(m); }
#else
#define SIMD_TARGET(t)
static inline int simd_ctz32(uint32_t m) {
  unsigned long idx = 0;
  _BitScanForward(&idx, (unsigned long)m);
  return (int)idx;
}
static inline int simd_ctz64(uint64_t m) {
  unsigned long idx = 0;
  _BitScanForward64(&idx, m);
  return (int)idx;
}
#endif

#if defined(__aarch64__) || defined(_M_ARM64)
#include <arm_neon.h>

static int32_t detect_arch_level(void) {
  return SIMD_LEVEL_NEON;
}

static inline uint16_t neon_movemask(uint8x16_t eq) {
  static const uint8_t bitmask[16] = {
    1, 2, 4, 8, 16, 32, 64, 128,
    1, 2, 4, 8, 16, 32, 64, 128
  };
  uint8x16_t masked = vandq_u8(eq, vld1q_u8(bitmask));
  uint8x8_t paired = vpadd_u8(vget_low_u8(masked), vget_high_u8(masked));
  paired = vpadd_u8(paired, paired);
  paired = vpadd_u8(paired, paired);
  return vget_lane_u16(vreinterpret_u16_u8(paired), 0);
}

static int32_t neon_find_byte(const uint8_t *p, int32_t from, int32_t end, uint8_t t) {
  int32_t i = from;
  uint8x16_t vt = vdupq_n_u8(t);
  while (i + 16 <= end) {
    uint8x16_t eq = vceqq_u8(vld1q_u8(p + i), vt);
    if (vmaxvq_u8(eq) != 0) {
      return i + simd_ctz32((uint32_t)neon_movemask(eq));
    }
    i += 16;
  }
  while (i < end) {
    if (p[i] == t) return i;
    i++;
  }
  return -1;
}

static int32_t neon_find_crlf(const uint8_t *p, int32_t from, int32_t end) {
  if (end - from < 2) return -1;
  int32_t i = from + 1;
  uint8x16_t vlf = vdupq_n_u8((uint8_t)'\n');
  while (i + 16 <= end) {
    uint8x16_t eq = vceqq_u8(vld1q_u8(p + i), vlf);
    if (vmaxvq_u8(eq) != 0) {
      uint32_t m = (uint32_t)neon_movemask(eq);
      while (m != 0U) {
        int bit = simd_ctz32(m);
        int32_t pos = i + bit;
        if (p[pos - 1] == (uint8_t)'\r') return pos - 1;
        m &= m - 1U;
      }
    }
    i += 16;
  }
  while (i < end) {
    if (p[i] == (uint8_t)'\n' && p[i - 1] == (uint8_t)'\r') return i - 1;
    i++;
  }
  return -1;
}

static int32_t neon_find_crlf2(const uint8_t *p, int32_t from, int32_t end) {
  if (end - from < 4) return -1;
  int32_t i = from + 3;
  uint8x16_t vlf = vdupq_n_u8((uint8_t)'\n');
  while (i + 16 <= end) {
    uint8x16_t eq = vceqq_u8(vld1q_u8(p + i), vlf);
    if (vmaxvq_u8(eq) != 0) {
      uint32_t m = (uint32_t)neon_movemask(eq);
      while (m != 0U) {
        int bit = simd_ctz32(m);
        int32_t pos = i + bit;
        if (p[pos - 1] == (uint8_t)'\r' &&
            p[pos - 2] == (uint8_t)'\n' &&
            p[pos - 3] == (uint8_t)'\r') {
          return pos - 3;
        }
        m &= m - 1U;
      }
    }
    i += 16;
  }
  while (i < end) {
    if (p[i] == (uint8_t)'\n' &&
        p[i - 1] == (uint8_t)'\r' &&
        p[i - 2] == (uint8_t)'\n' &&
        p[i - 3] == (uint8_t)'\r') {
      return i - 3;
    }
    i++;
  }
  return -1;
}

static int32_t neon_is_all_ascii(const uint8_t *p, int32_t from, int32_t end) {
  int32_t i = from;
  if (end - i >= 16) {
    uint8x16_t acc = vdupq_n_u8(0);
    while (i + 32 <= end) {
      acc = vorrq_u8(acc, vorrq_u8(vld1q_u8(p + i), vld1q_u8(p + i + 16)));
      i += 32;
    }
    if (i + 16 <= end) {
      acc = vorrq_u8(acc, vld1q_u8(p + i));
      i += 16;
    }
    if ((vmaxvq_u8(acc) & 0x80U) != 0U) return 0;
  }
  return scalar_is_all_ascii(p, i, end);
}

static int32_t neon_has_bad_ctl(const uint8_t *p, int32_t from, int32_t end, int32_t allow_tab) {
  int32_t i = from;
  uint8x16_t v_lim = vdupq_n_u8(0x20U);
  uint8x16_t v_del = vdupq_n_u8(0x7fU);
  uint8x16_t v_tab = vdupq_n_u8((uint8_t)'\t');
  while (i + 16 <= end) {
    uint8x16_t vec = vld1q_u8(p + i);
    uint8x16_t ctl = vorrq_u8(vcltq_u8(vec, v_lim), vceqq_u8(vec, v_del));
    if (allow_tab) {
      ctl = vbicq_u8(ctl, vceqq_u8(vec, v_tab));
    }
    if (vmaxvq_u8(ctl) != 0) return 1;
    i += 16;
  }
  return scalar_has_bad_ctl(p, i, end, allow_tab);
}

static int32_t neon_scan_field_value(const uint8_t *p, int32_t from, int32_t end) {
  int32_t i = from;
  int32_t bad_ctl = 0;
  int32_t non_ascii = 0;
  uint8x16_t v_lim = vdupq_n_u8(0x20U);
  uint8x16_t v_del = vdupq_n_u8(0x7fU);
  uint8x16_t v_tab = vdupq_n_u8((uint8_t)'\t');
  uint8x16_t v_hi = vdupq_n_u8(0x7fU);
  while (i + 16 <= end) {
    uint8x16_t vec = vld1q_u8(p + i);
    uint8x16_t ctl = vbicq_u8(
      vorrq_u8(vcltq_u8(vec, v_lim), vceqq_u8(vec, v_del)),
      vceqq_u8(vec, v_tab)
    );
    if (vmaxvq_u8(ctl) != 0) {
      bad_ctl = 1;
      break;
    }
    if (vmaxvq_u8(vcgtq_u8(vec, v_hi)) != 0) {
      non_ascii = 1;
    }
    i += 16;
  }
  if (!bad_ctl && i < end) {
    int32_t tail = scalar_scan_field_value(p, i, end);
    bad_ctl = (tail & 1) != 0;
    if (tail & 2) non_ascii = 1;
  }
  if (bad_ctl && !non_ascii) {
    non_ascii = neon_is_all_ascii(p, from, end) ? 0 : 1;
  }
  return (bad_ctl ? 1 : 0) | (non_ascii ? 2 : 0);
}

static int32_t neon_eq_ascii_ignore_case(
  const uint8_t *a, int32_t a_off,
  const uint8_t *b, int32_t b_off,
  int32_t len
) {
  int32_t i = 0;
  uint8x16_t v_zero = vdupq_n_u8(0);
  uint8x16_t v_20 = vdupq_n_u8(0x20U);
  uint8x16_t v_a = vdupq_n_u8((uint8_t)'a');
  uint8x16_t v_z = vdupq_n_u8((uint8_t)'z');
  while (i + 16 <= len) {
    uint8x16_t va = vld1q_u8(a + a_off + i);
    uint8x16_t vb = vld1q_u8(b + b_off + i);
    uint8x16_t diff = veorq_u8(va, vb);
    if (vmaxvq_u8(diff) != 0) {
      if (vmaxvq_u8(vbicq_u8(diff, v_20)) != 0) return 0;
      uint8x16_t lower = vorrq_u8(va, v_20);
      uint8x16_t not_alpha = vorrq_u8(vcltq_u8(lower, v_a), vcgtq_u8(lower, v_z));
      uint8x16_t bad = vandq_u8(vmvnq_u8(vceqq_u8(diff, v_zero)), not_alpha);
      if (vmaxvq_u8(bad) != 0) return 0;
    }
    i += 16;
  }
  return scalar_eq_ascii_ignore_case(a, a_off + i, b, b_off + i, len - i);
}

#elif defined(__x86_64__) || defined(_M_X64)
#include <immintrin.h>

static void simd_cpuid(
  uint32_t leaf, uint32_t subleaf,
  uint32_t *eax, uint32_t *ebx, uint32_t *ecx, uint32_t *edx
) {
#if defined(_MSC_VER)
  int regs[4];
  __cpuidex(regs, (int)leaf, (int)subleaf);
  *eax = (uint32_t)regs[0];
  *ebx = (uint32_t)regs[1];
  *ecx = (uint32_t)regs[2];
  *edx = (uint32_t)regs[3];
#else
  __asm__ volatile("cpuid"
    : "=a"(*eax), "=b"(*ebx), "=c"(*ecx), "=d"(*edx)
    : "a"(leaf), "c"(subleaf));
#endif
}

static uint64_t simd_xgetbv(uint32_t idx) {
#if defined(_MSC_VER)
  return (uint64_t)_xgetbv(idx);
#else
  uint32_t eax, edx;
  __asm__ volatile("xgetbv" : "=a"(eax), "=d"(edx) : "c"(idx));
  return ((uint64_t)edx << 32) | (uint64_t)eax;
#endif
}

static int32_t detect_arch_level(void) {
  uint32_t max_leaf = 0, ebx = 0, ecx = 0, edx = 0;
  simd_cpuid(0, 0, &max_leaf, &ebx, &ecx, &edx);
  if (max_leaf < 1) return SIMD_LEVEL_SCALAR;

  uint32_t eax1 = 0, ebx1 = 0, ecx1 = 0, edx1 = 0;
  simd_cpuid(1, 0, &eax1, &ebx1, &ecx1, &edx1);
  int has_sse42 = (ecx1 & (1U << 20)) != 0U;
  int has_osxsave = (ecx1 & (1U << 27)) != 0U;
  int has_avx = (ecx1 & (1U << 28)) != 0U;

  int xcr0_avx = 0;
  int xcr0_avx512 = 0;
  if (has_osxsave && has_avx) {
    uint64_t xcr0 = simd_xgetbv(0);
    xcr0_avx = (xcr0 & 0x6ULL) == 0x6ULL;
    xcr0_avx512 = (xcr0 & 0xE6ULL) == 0xE6ULL;
  }

  if (max_leaf >= 7) {
    uint32_t eax7 = 0, ebx7 = 0, ecx7 = 0, edx7 = 0;
    simd_cpuid(7, 0, &eax7, &ebx7, &ecx7, &edx7);
    int has_avx2 = (ebx7 & (1U << 5)) != 0U && xcr0_avx;
    int has_avx512bw = ((ebx7 & ((1U << 16) | (1U << 30))) == ((1U << 16) | (1U << 30))) && xcr0_avx512;
    if (has_avx512bw) return SIMD_LEVEL_AVX512;
    if (has_avx2) return SIMD_LEVEL_AVX2;
  }
  if (has_sse42) return SIMD_LEVEL_SSE42;
  return SIMD_LEVEL_SCALAR;
}

/* --- SSE4.2 / SSE2 (16-byte) --- */

static int32_t sse_find_byte(const uint8_t *p, int32_t from, int32_t end, uint8_t t) {
  int32_t i = from;
  __m128i vt = _mm_set1_epi8((char)t);
  while (i + 16 <= end) {
    __m128i v = _mm_loadu_si128((const __m128i *)(p + i));
    uint32_t m = (uint32_t)_mm_movemask_epi8(_mm_cmpeq_epi8(v, vt));
    if (m != 0U) return i + simd_ctz32(m);
    i += 16;
  }
  while (i < end) {
    if (p[i] == t) return i;
    i++;
  }
  return -1;
}

static int32_t sse_find_crlf(const uint8_t *p, int32_t from, int32_t end) {
  if (end - from < 2) return -1;
  int32_t i = from + 1;
  __m128i vlf = _mm_set1_epi8('\n');
  while (i + 16 <= end) {
    __m128i v = _mm_loadu_si128((const __m128i *)(p + i));
    uint32_t m = (uint32_t)_mm_movemask_epi8(_mm_cmpeq_epi8(v, vlf));
    while (m != 0U) {
      int bit = simd_ctz32(m);
      int32_t pos = i + bit;
      if (p[pos - 1] == (uint8_t)'\r') return pos - 1;
      m &= m - 1U;
    }
    i += 16;
  }
  while (i < end) {
    if (p[i] == (uint8_t)'\n' && p[i - 1] == (uint8_t)'\r') return i - 1;
    i++;
  }
  return -1;
}

static int32_t sse_find_crlf2(const uint8_t *p, int32_t from, int32_t end) {
  if (end - from < 4) return -1;
  int32_t i = from + 3;
  __m128i vlf = _mm_set1_epi8('\n');
  while (i + 16 <= end) {
    __m128i v = _mm_loadu_si128((const __m128i *)(p + i));
    uint32_t m = (uint32_t)_mm_movemask_epi8(_mm_cmpeq_epi8(v, vlf));
    while (m != 0U) {
      int bit = simd_ctz32(m);
      int32_t pos = i + bit;
      if (p[pos - 1] == (uint8_t)'\r' &&
          p[pos - 2] == (uint8_t)'\n' &&
          p[pos - 3] == (uint8_t)'\r') {
        return pos - 3;
      }
      m &= m - 1U;
    }
    i += 16;
  }
  while (i < end) {
    if (p[i] == (uint8_t)'\n' &&
        p[i - 1] == (uint8_t)'\r' &&
        p[i - 2] == (uint8_t)'\n' &&
        p[i - 3] == (uint8_t)'\r') {
      return i - 3;
    }
    i++;
  }
  return -1;
}

static int32_t sse_is_all_ascii(const uint8_t *p, int32_t from, int32_t end) {
  int32_t i = from;
  if (end - i >= 16) {
    __m128i acc = _mm_setzero_si128();
    while (i + 16 <= end) {
      acc = _mm_or_si128(acc, _mm_loadu_si128((const __m128i *)(p + i)));
      i += 16;
    }
    if (_mm_movemask_epi8(acc) != 0) return 0;
  }
  return scalar_is_all_ascii(p, i, end);
}

static int32_t sse_has_bad_ctl(const uint8_t *p, int32_t from, int32_t end, int32_t allow_tab) {
  int32_t i = from;
  __m128i v_bias = _mm_set1_epi8((char)0x80);
  __m128i v_lim = _mm_set1_epi8((char)(0x20 ^ 0x80));
  __m128i v_del = _mm_set1_epi8(0x7f);
  __m128i v_tab = _mm_set1_epi8('\t');
  while (i + 16 <= end) {
    __m128i v = _mm_loadu_si128((const __m128i *)(p + i));
    __m128i ctl = _mm_or_si128(
      _mm_cmplt_epi8(_mm_xor_si128(v, v_bias), v_lim),
      _mm_cmpeq_epi8(v, v_del)
    );
    if (allow_tab) {
      ctl = _mm_andnot_si128(_mm_cmpeq_epi8(v, v_tab), ctl);
    }
    if (_mm_movemask_epi8(ctl) != 0) return 1;
    i += 16;
  }
  return scalar_has_bad_ctl(p, i, end, allow_tab);
}

static int32_t sse_scan_field_value(const uint8_t *p, int32_t from, int32_t end) {
  int32_t i = from;
  int32_t bad_ctl = 0;
  int32_t non_ascii = 0;
  __m128i v_bias = _mm_set1_epi8((char)0x80);
  __m128i v_lim = _mm_set1_epi8((char)(0x20 ^ 0x80));
  __m128i v_del = _mm_set1_epi8(0x7f);
  __m128i v_tab = _mm_set1_epi8('\t');
  while (i + 16 <= end) {
    __m128i v = _mm_loadu_si128((const __m128i *)(p + i));
    __m128i ctl = _mm_andnot_si128(
      _mm_cmpeq_epi8(v, v_tab),
      _mm_or_si128(_mm_cmplt_epi8(_mm_xor_si128(v, v_bias), v_lim), _mm_cmpeq_epi8(v, v_del))
    );
    if (_mm_movemask_epi8(ctl) != 0) {
      bad_ctl = 1;
      break;
    }
    if (_mm_movemask_epi8(v) != 0) non_ascii = 1;
    i += 16;
  }
  if (!bad_ctl && i < end) {
    int32_t tail = scalar_scan_field_value(p, i, end);
    bad_ctl = (tail & 1) != 0;
    if (tail & 2) non_ascii = 1;
  }
  if (bad_ctl && !non_ascii) {
    non_ascii = sse_is_all_ascii(p, from, end) ? 0 : 1;
  }
  return (bad_ctl ? 1 : 0) | (non_ascii ? 2 : 0);
}

static int32_t sse_eq_ascii_ignore_case(
  const uint8_t *a, int32_t a_off,
  const uint8_t *b, int32_t b_off,
  int32_t len
) {
  int32_t i = 0;
  __m128i v_20 = _mm_set1_epi8(0x20);
  __m128i v_bias = _mm_set1_epi8((char)0x80);
  __m128i v_lo = _mm_set1_epi8((char)0xE0);
  __m128i v_hi = _mm_set1_epi8((char)0xFB);
  while (i + 16 <= len) {
    __m128i va = _mm_loadu_si128((const __m128i *)(a + a_off + i));
    __m128i vb = _mm_loadu_si128((const __m128i *)(b + b_off + i));
    __m128i diff = _mm_xor_si128(va, vb);
    uint32_t m_nz = (uint32_t)_mm_movemask_epi8(_mm_cmpeq_epi8(diff, _mm_setzero_si128())) ^ 0xFFFFU;
    if (m_nz != 0U) {
      if (_mm_movemask_epi8(_mm_cmpeq_epi8(_mm_andnot_si128(v_20, diff), _mm_setzero_si128())) != 0xFFFF) {
        return 0;
      }
      __m128i lower = _mm_or_si128(va, v_20);
      __m128i x = _mm_xor_si128(lower, v_bias);
      __m128i alpha = _mm_and_si128(_mm_cmpgt_epi8(x, v_lo), _mm_cmpgt_epi8(v_hi, x));
      uint32_t m_alpha = (uint32_t)_mm_movemask_epi8(alpha);
      if ((m_nz & ~m_alpha) != 0U) return 0;
    }
    i += 16;
  }
  return scalar_eq_ascii_ignore_case(a, a_off + i, b, b_off + i, len - i);
}

/* --- AVX2 (32-byte) --- */

SIMD_TARGET("avx2")
static int32_t avx2_find_byte(const uint8_t *p, int32_t from, int32_t end, uint8_t t) {
  int32_t i = from;
  if (end - i >= 32) {
    __m256i vt = _mm256_set1_epi8((char)t);
    while (i + 32 <= end) {
      __m256i v = _mm256_loadu_si256((const __m256i *)(p + i));
      uint32_t m = (uint32_t)_mm256_movemask_epi8(_mm256_cmpeq_epi8(v, vt));
      if (m != 0U) {
        _mm256_zeroupper();
        return i + simd_ctz32(m);
      }
      i += 32;
    }
    _mm256_zeroupper();
  }
  return sse_find_byte(p, i, end, t);
}

SIMD_TARGET("avx2")
static int32_t avx2_find_crlf(const uint8_t *p, int32_t from, int32_t end) {
  if (end - from < 2) return -1;
  int32_t i = from + 1;
  if (end - i >= 32) {
    __m256i vlf = _mm256_set1_epi8('\n');
    while (i + 32 <= end) {
      __m256i v = _mm256_loadu_si256((const __m256i *)(p + i));
      uint32_t m = (uint32_t)_mm256_movemask_epi8(_mm256_cmpeq_epi8(v, vlf));
      while (m != 0U) {
        int bit = simd_ctz32(m);
        int32_t pos = i + bit;
        if (p[pos - 1] == (uint8_t)'\r') {
          _mm256_zeroupper();
          return pos - 1;
        }
        m &= m - 1U;
      }
      i += 32;
    }
    _mm256_zeroupper();
  }
  return sse_find_crlf(p, i - 1, end);
}

SIMD_TARGET("avx2")
static int32_t avx2_find_crlf2(const uint8_t *p, int32_t from, int32_t end) {
  if (end - from < 4) return -1;
  int32_t i = from + 3;
  if (end - i >= 32) {
    __m256i vlf = _mm256_set1_epi8('\n');
    while (i + 32 <= end) {
      __m256i v = _mm256_loadu_si256((const __m256i *)(p + i));
      uint32_t m = (uint32_t)_mm256_movemask_epi8(_mm256_cmpeq_epi8(v, vlf));
      while (m != 0U) {
        int bit = simd_ctz32(m);
        int32_t pos = i + bit;
        if (p[pos - 1] == (uint8_t)'\r' &&
            p[pos - 2] == (uint8_t)'\n' &&
            p[pos - 3] == (uint8_t)'\r') {
          _mm256_zeroupper();
          return pos - 3;
        }
        m &= m - 1U;
      }
      i += 32;
    }
    _mm256_zeroupper();
  }
  return sse_find_crlf2(p, i - 3, end);
}

SIMD_TARGET("avx2")
static int32_t avx2_is_all_ascii(const uint8_t *p, int32_t from, int32_t end) {
  int32_t i = from;
  if (end - i >= 32) {
    __m256i acc = _mm256_setzero_si256();
    while (i + 32 <= end) {
      acc = _mm256_or_si256(acc, _mm256_loadu_si256((const __m256i *)(p + i)));
      i += 32;
    }
    int mask = _mm256_movemask_epi8(acc);
    _mm256_zeroupper();
    if (mask != 0) return 0;
  }
  return sse_is_all_ascii(p, i, end);
}

SIMD_TARGET("avx2")
static int32_t avx2_has_bad_ctl(const uint8_t *p, int32_t from, int32_t end, int32_t allow_tab) {
  int32_t i = from;
  if (end - i >= 32) {
    __m256i v_bias = _mm256_set1_epi8((char)0x80);
    __m256i v_lim = _mm256_set1_epi8((char)(0x20 ^ 0x80));
    __m256i v_del = _mm256_set1_epi8(0x7f);
    __m256i v_tab = _mm256_set1_epi8('\t');
    while (i + 32 <= end) {
      __m256i v = _mm256_loadu_si256((const __m256i *)(p + i));
      __m256i ctl = _mm256_or_si256(
        _mm256_cmpgt_epi8(v_lim, _mm256_xor_si256(v, v_bias)),
        _mm256_cmpeq_epi8(v, v_del)
      );
      if (allow_tab) {
        ctl = _mm256_andnot_si256(_mm256_cmpeq_epi8(v, v_tab), ctl);
      }
      if (_mm256_movemask_epi8(ctl) != 0) {
        _mm256_zeroupper();
        return 1;
      }
      i += 32;
    }
    _mm256_zeroupper();
  }
  return sse_has_bad_ctl(p, i, end, allow_tab);
}

SIMD_TARGET("avx2")
static int32_t avx2_scan_field_value(const uint8_t *p, int32_t from, int32_t end) {
  int32_t i = from;
  int32_t bad_ctl = 0;
  int32_t non_ascii = 0;
  if (end - i >= 32) {
    __m256i v_bias = _mm256_set1_epi8((char)0x80);
    __m256i v_lim = _mm256_set1_epi8((char)(0x20 ^ 0x80));
    __m256i v_del = _mm256_set1_epi8(0x7f);
    __m256i v_tab = _mm256_set1_epi8('\t');
    while (i + 32 <= end) {
      __m256i v = _mm256_loadu_si256((const __m256i *)(p + i));
      __m256i ctl = _mm256_andnot_si256(
        _mm256_cmpeq_epi8(v, v_tab),
        _mm256_or_si256(_mm256_cmpgt_epi8(v_lim, _mm256_xor_si256(v, v_bias)), _mm256_cmpeq_epi8(v, v_del))
      );
      if (_mm256_movemask_epi8(ctl) != 0) {
        bad_ctl = 1;
        break;
      }
      if (_mm256_movemask_epi8(v) != 0) non_ascii = 1;
      i += 32;
    }
    _mm256_zeroupper();
  }
  if (!bad_ctl && i < end) {
    int32_t tail = sse_scan_field_value(p, i, end);
    bad_ctl = (tail & 1) != 0;
    if (tail & 2) non_ascii = 1;
  }
  if (bad_ctl && !non_ascii) {
    non_ascii = avx2_is_all_ascii(p, from, end) ? 0 : 1;
  }
  return (bad_ctl ? 1 : 0) | (non_ascii ? 2 : 0);
}

SIMD_TARGET("avx2")
static int32_t avx2_eq_ascii_ignore_case(
  const uint8_t *a, int32_t a_off,
  const uint8_t *b, int32_t b_off,
  int32_t len
) {
  int32_t i = 0;
  if (len >= 32) {
    __m256i v_20 = _mm256_set1_epi8(0x20);
    __m256i v_n20 = _mm256_set1_epi8((char)~0x20);
    __m256i v_bias = _mm256_set1_epi8((char)0x80);
    __m256i v_lo = _mm256_set1_epi8((char)0xE0);
    __m256i v_hi = _mm256_set1_epi8((char)0xFB);
    while (i + 32 <= len) {
      __m256i va = _mm256_loadu_si256((const __m256i *)(a + a_off + i));
      __m256i vb = _mm256_loadu_si256((const __m256i *)(b + b_off + i));
      __m256i diff = _mm256_xor_si256(va, vb);
      if (!_mm256_testz_si256(diff, diff)) {
        if (!_mm256_testz_si256(diff, v_n20)) {
          _mm256_zeroupper();
          return 0;
        }
        uint32_t m_diff = (uint32_t)_mm256_movemask_epi8(_mm256_cmpeq_epi8(diff, v_20));
        __m256i lower = _mm256_or_si256(va, v_20);
        __m256i x = _mm256_xor_si256(lower, v_bias);
        __m256i alpha = _mm256_and_si256(_mm256_cmpgt_epi8(x, v_lo), _mm256_cmpgt_epi8(v_hi, x));
        uint32_t m_alpha = (uint32_t)_mm256_movemask_epi8(alpha);
        if ((m_diff & ~m_alpha) != 0U) {
          _mm256_zeroupper();
          return 0;
        }
      }
      i += 32;
    }
    _mm256_zeroupper();
  }
  return sse_eq_ascii_ignore_case(a, a_off + i, b, b_off + i, len - i);
}

/* --- AVX-512BW (64-byte) --- */

SIMD_TARGET("avx512bw,avx512f")
static int32_t avx512_find_byte(const uint8_t *p, int32_t from, int32_t end, uint8_t t) {
  int32_t i = from;
  if (end - i >= 64) {
    __m512i vt = _mm512_set1_epi8((char)t);
    while (i + 64 <= end) {
      __m512i v = _mm512_loadu_si512((const void *)(p + i));
      uint64_t m = (uint64_t)_mm512_cmpeq_epi8_mask(v, vt);
      if (m != 0ULL) {
        _mm256_zeroupper();
        return i + simd_ctz64(m);
      }
      i += 64;
    }
    _mm256_zeroupper();
  }
  return avx2_find_byte(p, i, end, t);
}

SIMD_TARGET("avx512bw,avx512f")
static int32_t avx512_find_crlf(const uint8_t *p, int32_t from, int32_t end) {
  if (end - from < 2) return -1;
  int32_t i = from + 1;
  if (end - i >= 64) {
    __m512i vlf = _mm512_set1_epi8('\n');
    while (i + 64 <= end) {
      __m512i v = _mm512_loadu_si512((const void *)(p + i));
      uint64_t m = (uint64_t)_mm512_cmpeq_epi8_mask(v, vlf);
      while (m != 0ULL) {
        int bit = simd_ctz64(m);
        int32_t pos = i + bit;
        if (p[pos - 1] == (uint8_t)'\r') {
          _mm256_zeroupper();
          return pos - 1;
        }
        m &= m - 1ULL;
      }
      i += 64;
    }
    _mm256_zeroupper();
  }
  return avx2_find_crlf(p, i - 1, end);
}

SIMD_TARGET("avx512bw,avx512f")
static int32_t avx512_find_crlf2(const uint8_t *p, int32_t from, int32_t end) {
  if (end - from < 4) return -1;
  int32_t i = from + 3;
  if (end - i >= 64) {
    __m512i vlf = _mm512_set1_epi8('\n');
    while (i + 64 <= end) {
      __m512i v = _mm512_loadu_si512((const void *)(p + i));
      uint64_t m = (uint64_t)_mm512_cmpeq_epi8_mask(v, vlf);
      while (m != 0ULL) {
        int bit = simd_ctz64(m);
        int32_t pos = i + bit;
        if (p[pos - 1] == (uint8_t)'\r' &&
            p[pos - 2] == (uint8_t)'\n' &&
            p[pos - 3] == (uint8_t)'\r') {
          _mm256_zeroupper();
          return pos - 3;
        }
        m &= m - 1ULL;
      }
      i += 64;
    }
    _mm256_zeroupper();
  }
  return avx2_find_crlf2(p, i - 3, end);
}

SIMD_TARGET("avx512bw,avx512f")
static int32_t avx512_is_all_ascii(const uint8_t *p, int32_t from, int32_t end) {
  int32_t i = from;
  if (end - i >= 64) {
    __m512i acc = _mm512_setzero_si512();
    while (i + 64 <= end) {
      acc = _mm512_or_si512(acc, _mm512_loadu_si512((const void *)(p + i)));
      i += 64;
    }
    uint64_t mask = (uint64_t)_mm512_movepi8_mask(acc);
    _mm256_zeroupper();
    if (mask != 0ULL) return 0;
  }
  return avx2_is_all_ascii(p, i, end);
}

SIMD_TARGET("avx512bw,avx512f")
static int32_t avx512_has_bad_ctl(const uint8_t *p, int32_t from, int32_t end, int32_t allow_tab) {
  int32_t i = from;
  if (end - i >= 64) {
    __m512i v_lim = _mm512_set1_epi8(0x20);
    __m512i v_del = _mm512_set1_epi8(0x7f);
    __m512i v_tab = _mm512_set1_epi8('\t');
    while (i + 64 <= end) {
      __m512i v = _mm512_loadu_si512((const void *)(p + i));
      __mmask64 m_ctl = _mm512_cmplt_epu8_mask(v, v_lim) | _mm512_cmpeq_epu8_mask(v, v_del);
      if (allow_tab) {
        m_ctl &= ~_mm512_cmpeq_epu8_mask(v, v_tab);
      }
      if (m_ctl != 0ULL) {
        _mm256_zeroupper();
        return 1;
      }
      i += 64;
    }
    _mm256_zeroupper();
  }
  return avx2_has_bad_ctl(p, i, end, allow_tab);
}

SIMD_TARGET("avx512bw,avx512f")
static int32_t avx512_scan_field_value(const uint8_t *p, int32_t from, int32_t end) {
  int32_t i = from;
  int32_t bad_ctl = 0;
  int32_t non_ascii = 0;
  if (end - i >= 64) {
    __m512i v_lim = _mm512_set1_epi8(0x20);
    __m512i v_del = _mm512_set1_epi8(0x7f);
    __m512i v_tab = _mm512_set1_epi8('\t');
    while (i + 64 <= end) {
      __m512i v = _mm512_loadu_si512((const void *)(p + i));
      __mmask64 m_ctl = (_mm512_cmplt_epu8_mask(v, v_lim) | _mm512_cmpeq_epu8_mask(v, v_del)) &
        ~_mm512_cmpeq_epu8_mask(v, v_tab);
      if (m_ctl != 0ULL) {
        bad_ctl = 1;
        break;
      }
      if (_mm512_movepi8_mask(v) != 0ULL) non_ascii = 1;
      i += 64;
    }
    _mm256_zeroupper();
  }
  if (!bad_ctl && i < end) {
    int32_t tail = avx2_scan_field_value(p, i, end);
    bad_ctl = (tail & 1) != 0;
    if (tail & 2) non_ascii = 1;
  }
  if (bad_ctl && !non_ascii) {
    non_ascii = avx512_is_all_ascii(p, from, end) ? 0 : 1;
  }
  return (bad_ctl ? 1 : 0) | (non_ascii ? 2 : 0);
}

SIMD_TARGET("avx512bw,avx512f")
static int32_t avx512_eq_ascii_ignore_case(
  const uint8_t *a, int32_t a_off,
  const uint8_t *b, int32_t b_off,
  int32_t len
) {
  int32_t i = 0;
  if (len >= 64) {
    __m512i v_20 = _mm512_set1_epi8(0x20);
    __m512i v_n20 = _mm512_set1_epi8((char)~0x20);
    __m512i v_a = _mm512_set1_epi8('a');
    __m512i v_z = _mm512_set1_epi8('z');
    while (i + 64 <= len) {
      __m512i va = _mm512_loadu_si512((const void *)(a + a_off + i));
      __m512i vb = _mm512_loadu_si512((const void *)(b + b_off + i));
      __m512i diff = _mm512_xor_si512(va, vb);
      __mmask64 m_diff = _mm512_test_epi8_mask(diff, diff);
      if (m_diff != 0ULL) {
        if (_mm512_test_epi8_mask(diff, v_n20) != 0ULL) {
          _mm256_zeroupper();
          return 0;
        }
        __m512i lower = _mm512_or_si512(va, v_20);
        __mmask64 alpha = _mm512_cmpge_epu8_mask(lower, v_a) & _mm512_cmple_epu8_mask(lower, v_z);
        if ((m_diff & ~alpha) != 0ULL) {
          _mm256_zeroupper();
          return 0;
        }
      }
      i += 64;
    }
    _mm256_zeroupper();
  }
  return avx2_eq_ascii_ignore_case(a, a_off + i, b, b_off + i, len - i);
}

#else

static int32_t detect_arch_level(void) {
  return SIMD_LEVEL_SCALAR;
}

#endif

/* ---------- Function-Pointer Dispatch Table ---------- */

typedef struct {
  int32_t (*find_byte)(const uint8_t *, int32_t, int32_t, uint8_t);
  int32_t (*find_crlf)(const uint8_t *, int32_t, int32_t);
  int32_t (*find_crlf2)(const uint8_t *, int32_t, int32_t);
  int32_t (*is_all_ascii)(const uint8_t *, int32_t, int32_t);
  int32_t (*has_bad_ctl)(const uint8_t *, int32_t, int32_t, int32_t);
  int32_t (*scan_field_value)(const uint8_t *, int32_t, int32_t);
  int32_t (*eq_ascii_ignore_case)(const uint8_t *, int32_t, const uint8_t *, int32_t, int32_t);
} SimdOps;

static void select_ops_for_level(int32_t lvl, SimdOps *out) {
#if defined(__aarch64__) || defined(_M_ARM64)
  if (lvl == SIMD_LEVEL_NEON) {
    out->find_byte = neon_find_byte;
    out->find_crlf = neon_find_crlf;
    out->find_crlf2 = neon_find_crlf2;
    out->is_all_ascii = neon_is_all_ascii;
    out->has_bad_ctl = neon_has_bad_ctl;
    out->scan_field_value = neon_scan_field_value;
    out->eq_ascii_ignore_case = neon_eq_ascii_ignore_case;
    return;
  }
#elif defined(__x86_64__) || defined(_M_X64)
  if (lvl == SIMD_LEVEL_AVX512) {
    out->find_byte = avx512_find_byte;
    out->find_crlf = avx512_find_crlf;
    out->find_crlf2 = avx512_find_crlf2;
    out->is_all_ascii = avx512_is_all_ascii;
    out->has_bad_ctl = avx512_has_bad_ctl;
    out->scan_field_value = avx512_scan_field_value;
    out->eq_ascii_ignore_case = avx512_eq_ascii_ignore_case;
    return;
  }
  if (lvl == SIMD_LEVEL_AVX2) {
    out->find_byte = avx2_find_byte;
    out->find_crlf = avx2_find_crlf;
    out->find_crlf2 = avx2_find_crlf2;
    out->is_all_ascii = avx2_is_all_ascii;
    out->has_bad_ctl = avx2_has_bad_ctl;
    out->scan_field_value = avx2_scan_field_value;
    out->eq_ascii_ignore_case = avx2_eq_ascii_ignore_case;
    return;
  }
  if (lvl == SIMD_LEVEL_SSE42) {
    out->find_byte = sse_find_byte;
    out->find_crlf = sse_find_crlf;
    out->find_crlf2 = sse_find_crlf2;
    out->is_all_ascii = sse_is_all_ascii;
    out->has_bad_ctl = sse_has_bad_ctl;
    out->scan_field_value = sse_scan_field_value;
    out->eq_ascii_ignore_case = sse_eq_ascii_ignore_case;
    return;
  }
#else
  (void)lvl;
#endif
  out->find_byte = scalar_find_byte;
  out->find_crlf = scalar_find_crlf;
  out->find_crlf2 = scalar_find_crlf2;
  out->is_all_ascii = scalar_is_all_ascii;
  out->has_bad_ctl = scalar_has_bad_ctl;
  out->scan_field_value = scalar_scan_field_value;
  out->eq_ascii_ignore_case = scalar_eq_ascii_ignore_case;
}

static int32_t init_find_byte(const uint8_t *p, int32_t from, int32_t end, uint8_t t);
static int32_t init_find_crlf(const uint8_t *p, int32_t from, int32_t end);
static int32_t init_find_crlf2(const uint8_t *p, int32_t from, int32_t end);
static int32_t init_is_all_ascii(const uint8_t *p, int32_t from, int32_t end);
static int32_t init_has_bad_ctl(const uint8_t *p, int32_t from, int32_t end, int32_t allow_tab);
static int32_t init_scan_field_value(const uint8_t *p, int32_t from, int32_t end);
static int32_t init_eq_ascii_ignore_case(const uint8_t *a, int32_t a_off, const uint8_t *b, int32_t b_off, int32_t len);

static SimdOps g_ops = {
  init_find_byte,
  init_find_crlf,
  init_find_crlf2,
  init_is_all_ascii,
  init_has_bad_ctl,
  init_scan_field_value,
  init_eq_ascii_ignore_case
};

MOONBIT_FFI_EXPORT int32_t anydb_simd_detect_level(void);

static void ensure_ops_init(void) {
  int32_t lvl = g_force_scalar ? SIMD_LEVEL_SCALAR : anydb_simd_detect_level();
  select_ops_for_level(lvl, &g_ops);
}

/* ---------- Public FFI Exports ---------- */

MOONBIT_FFI_EXPORT int32_t anydb_simd_detect_level(void) {
  int32_t v = g_detected_level;
  if (__builtin_expect(v < 0, 0)) {
    v = detect_arch_level();
    g_detected_level = v;
  }
  return v;
}

MOONBIT_FFI_EXPORT int32_t anydb_simd_active_level(void) {
  if (g_force_scalar) return SIMD_LEVEL_SCALAR;
  return anydb_simd_detect_level();
}

MOONBIT_FFI_EXPORT void anydb_simd_set_force_scalar(int32_t forced) {
  g_force_scalar = forced != 0 ? 1 : 0;
  ensure_ops_init();
}

static int32_t init_find_byte(const uint8_t *p, int32_t from, int32_t end, uint8_t t) {
  ensure_ops_init();
  return g_ops.find_byte(p, from, end, t);
}
static int32_t init_find_crlf(const uint8_t *p, int32_t from, int32_t end) {
  ensure_ops_init();
  return g_ops.find_crlf(p, from, end);
}
static int32_t init_find_crlf2(const uint8_t *p, int32_t from, int32_t end) {
  ensure_ops_init();
  return g_ops.find_crlf2(p, from, end);
}
static int32_t init_is_all_ascii(const uint8_t *p, int32_t from, int32_t end) {
  ensure_ops_init();
  return g_ops.is_all_ascii(p, from, end);
}
static int32_t init_has_bad_ctl(const uint8_t *p, int32_t from, int32_t end, int32_t allow_tab) {
  ensure_ops_init();
  return g_ops.has_bad_ctl(p, from, end, allow_tab);
}
static int32_t init_scan_field_value(const uint8_t *p, int32_t from, int32_t end) {
  ensure_ops_init();
  return g_ops.scan_field_value(p, from, end);
}
static int32_t init_eq_ascii_ignore_case(const uint8_t *a, int32_t a_off, const uint8_t *b, int32_t b_off, int32_t len) {
  ensure_ops_init();
  return g_ops.eq_ascii_ignore_case(a, a_off, b, b_off, len);
}

MOONBIT_FFI_EXPORT int32_t anydb_simd_find_byte(
  const uint8_t *p, int32_t from, int32_t end, int32_t target
) {
  return g_ops.find_byte(p, from, end, (uint8_t)target);
}

MOONBIT_FFI_EXPORT int32_t anydb_simd_find_crlf(
  const uint8_t *p, int32_t from, int32_t end
) {
  return g_ops.find_crlf(p, from, end);
}

MOONBIT_FFI_EXPORT int32_t anydb_simd_find_crlf2(
  const uint8_t *p, int32_t from, int32_t end
) {
  return g_ops.find_crlf2(p, from, end);
}

MOONBIT_FFI_EXPORT int32_t anydb_simd_is_all_ascii(
  const uint8_t *p, int32_t from, int32_t end
) {
  return g_ops.is_all_ascii(p, from, end);
}

MOONBIT_FFI_EXPORT int32_t anydb_simd_has_bad_ctl(
  const uint8_t *p, int32_t from, int32_t end, int32_t allow_tab
) {
  return g_ops.has_bad_ctl(p, from, end, allow_tab);
}

MOONBIT_FFI_EXPORT int32_t anydb_simd_scan_field_value(
  const uint8_t *p, int32_t from, int32_t end
) {
  return g_ops.scan_field_value(p, from, end);
}

MOONBIT_FFI_EXPORT int32_t anydb_simd_eq_ascii_ignore_case(
  const uint8_t *a, int32_t a_off,
  const uint8_t *b, int32_t b_off,
  int32_t len
) {
  return g_ops.eq_ascii_ignore_case(a, a_off, b, b_off, len);
}
