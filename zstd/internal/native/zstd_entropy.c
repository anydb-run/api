#include "zstd_internal.h"

/* ========================================================================= */
/* RFC 8878 Constants & Predefined Distributions                           */
/* ========================================================================= */

static const int16_t LL_DEFAULT_NORM[ZSTD_MAX_LL + 1] = {
  4, 3, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 1, 1, 1, 2, 2,
  2, 2, 2, 2, 2, 2, 2, 3, 2, 1, 1, 1, 1, 1, -1, -1, -1, -1
};
#define LL_DEFAULT_NORM_LOG 6

static const int16_t ML_DEFAULT_NORM[ZSTD_MAX_ML + 1] = {
  1, 4, 3, 2, 2, 2, 2, 2, 2, 1, 1, 1, 1, 1, 1, 1, 1, 1,
  1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1,
  1, 1, 1, 1, 1, 1, 1, 1, 1, 1, -1, -1, -1, -1, -1, -1, -1
};
#define ML_DEFAULT_NORM_LOG 6

static const int16_t OF_DEFAULT_NORM[ZSTD_DEFAULT_MAX_OFF + 1] = {
  1, 1, 1, 1, 1, 1, 2, 2, 2, 1, 1, 1, 1, 1, 1,
  1, 1, 1, 1, 1, 1, 1, 1, 1, -1, -1, -1, -1, -1
};
#define OF_DEFAULT_NORM_LOG 5

static const uint8_t LL_BITS[ZSTD_MAX_LL + 1] = {
  0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
  1, 1, 1, 1, 2, 2, 3, 3, 4, 6, 7, 8, 9, 10, 11, 12,
  13, 14, 15, 16
};

static const uint32_t LL_BASE[ZSTD_MAX_LL + 1] = {
  0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15,
  16, 18, 20, 22, 24, 28, 32, 40, 48, 64, 128, 256, 512, 1024, 2048, 4096,
  8192, 16384, 32768, 65536
};

static const uint8_t ML_BITS[ZSTD_MAX_ML + 1] = {
  0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
  0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
  1, 1, 1, 1, 2, 2, 3, 3, 4, 4, 5, 7, 8, 9, 10, 11,
  12, 13, 14, 15, 16
};

static const uint32_t ML_BASE[ZSTD_MAX_ML + 1] = {
  3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17, 18,
  19, 20, 21, 22, 23, 24, 25, 26, 27, 28, 29, 30, 31, 32, 33, 34,
  35, 37, 39, 41, 43, 47, 51, 59, 67, 83, 99, 131, 259, 515, 1027, 2051,
  4099, 8195, 16387, 32771, 65539
};

static const uint8_t LL_CODE_TBL[64] = {
  0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15,
  16, 16, 17, 17, 18, 18, 19, 19, 20, 20, 20, 20, 21, 21, 21, 21,
  22, 22, 22, 22, 22, 22, 22, 22, 23, 23, 23, 23, 23, 23, 23, 23,
  24, 24, 24, 24, 24, 24, 24, 24, 24, 24, 24, 24, 24, 24, 24, 24
};

static const uint8_t ML_CODE_TBL[128] = {
  0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15,
  16, 17, 18, 19, 20, 21, 22, 23, 24, 25, 26, 27, 28, 29, 30, 31,
  32, 32, 33, 33, 34, 34, 35, 35, 36, 36, 36, 36, 37, 37, 37, 37,
  38, 38, 38, 38, 38, 38, 38, 38, 39, 39, 39, 39, 39, 39, 39, 39,
  40, 40, 40, 40, 40, 40, 40, 40, 40, 40, 40, 40, 40, 40, 40, 40,
  41, 41, 41, 41, 41, 41, 41, 41, 41, 41, 41, 41, 41, 41, 41, 41,
  42, 42, 42, 42, 42, 42, 42, 42, 42, 42, 42, 42, 42, 42, 42, 42,
  42, 42, 42, 42, 42, 42, 42, 42, 42, 42, 42, 42, 42, 42, 42, 42
};

static inline uint8_t zstd_ll_code(uint32_t ll) {
  return ll <= 63U ? LL_CODE_TBL[ll] : (uint8_t)(zstd_highbit32(ll) + 19U);
}

static inline uint8_t zstd_ml_code(uint32_t ml_base) {
  return ml_base <= 127U ? ML_CODE_TBL[ml_base] : (uint8_t)(zstd_highbit32(ml_base) + 36U);
}

static const uint32_t INV_PROB_LOG256[256] = {
  0, 2048, 1792, 1642, 1536, 1453, 1386, 1329, 1280, 1236, 1197, 1162, 1130, 1100, 1073, 1047,
  1024, 1001, 980, 960, 941, 923, 906, 889, 874, 859, 844, 830, 817, 804, 791, 779,
  768, 756, 745, 734, 724, 714, 704, 694, 685, 676, 667, 658, 650, 642, 633, 626,
  618, 610, 603, 595, 588, 581, 574, 567, 561, 554, 548, 542, 535, 529, 523, 517,
  512, 506, 500, 495, 489, 484, 478, 473, 468, 463, 458, 453, 448, 443, 438, 434,
  429, 424, 420, 415, 411, 407, 402, 398, 394, 390, 386, 382, 377, 373, 370, 366,
  362, 358, 354, 350, 347, 343, 339, 336, 332, 329, 325, 322, 318, 315, 311, 308,
  305, 302, 298, 295, 292, 289, 286, 282, 279, 276, 273, 270, 267, 264, 261, 258,
  256, 253, 250, 247, 244, 241, 239, 236, 233, 230, 228, 225, 222, 220, 217, 215,
  212, 209, 207, 204, 202, 199, 197, 194, 192, 190, 187, 185, 182, 180, 178, 175,
  173, 171, 168, 166, 164, 162, 159, 157, 155, 153, 151, 149, 146, 144, 142, 140,
  138, 136, 134, 132, 130, 128, 126, 123, 121, 119, 117, 115, 114, 112, 110, 108,
  106, 104, 102, 100, 98, 96, 94, 93, 91, 89, 87, 85, 83, 82, 80, 78,
  76, 74, 73, 71, 69, 67, 66, 64, 62, 61, 59, 57, 55, 54, 52, 50,
  49, 47, 46, 44, 42, 41, 39, 37, 36, 34, 33, 31, 30, 28, 26, 25,
  23, 22, 20, 19, 17, 16, 14, 13, 11, 10, 8, 7, 5, 4, 2, 1
};

static const uint64_t RTB_TABLE[8] = {
  0, 473195, 504333, 520860, 550000, 700000, 750000, 830000
};

/* ========================================================================= */
/* 4-Way Striped Histogram                                                   */
/* ========================================================================= */

uint32_t zstd_hist_count(uint32_t counts[256], const uint8_t *src, size_t len, uint32_t *max_sym_out) {
  if (len == 0) {
    memset(counts, 0, sizeof(uint32_t) * 256);
    *max_sym_out = 0;
    return 0;
  }
  if (len < 1500) {
    memset(counts, 0, sizeof(uint32_t) * 256);
    size_t i = 0;
    for (; i + 4 <= len; i += 4) {
      counts[src[i]]++;
      counts[src[i + 1]]++;
      counts[src[i + 2]]++;
      counts[src[i + 3]]++;
    }
    for (; i < len; i++) {
      counts[src[i]]++;
    }
  } else {
    uint32_t c0[256] = {0}, c1[256] = {0}, c2[256] = {0}, c3[256] = {0};
    size_t i = 0;
    for (; i + 4 <= len; i += 4) {
      c0[src[i]]++;
      c1[src[i + 1]]++;
      c2[src[i + 2]]++;
      c3[src[i + 3]]++;
    }
    for (; i < len; i++) {
      c0[src[i]]++;
    }
    for (int s = 0; s < 256; s++) {
      counts[s] = c0[s] + c1[s] + c2[s] + c3[s];
    }
  }
  uint32_t max_sym = 255;
  while (max_sym > 0 && counts[max_sym] == 0) max_sym--;
  uint32_t max_cnt = 0;
  for (uint32_t s = 0; s <= max_sym; s++) {
    if (counts[s] > max_cnt) max_cnt = counts[s];
  }
  *max_sym_out = max_sym;
  return max_cnt;
}

/* ========================================================================= */
/* Bit Writer (64-bit forward LE stream, Zstd RFC 8878 §4)                   */
/* ========================================================================= */

typedef struct {
  uint8_t *dst;
  size_t pos;
  size_t end; /* dst_cap - 8 */
  uint64_t container;
  uint32_t bit_pos;
} ZstdBitWriter;

static inline int zstd_bw_init(ZstdBitWriter *bw, uint8_t *dst, size_t cap) {
  if (cap <= 8) return 0;
  bw->dst = dst;
  bw->pos = 0;
  bw->end = cap - 8;
  bw->container = 0;
  bw->bit_pos = 0;
  return 1;
}

static inline void zstd_bw_add_fast(ZstdBitWriter *bw, uint64_t val, uint32_t nbits) {
  bw->container |= val << bw->bit_pos;
  bw->bit_pos += nbits;
}

static inline void zstd_bw_add(ZstdBitWriter *bw, uint64_t val, uint32_t nbits) {
  uint64_t masked = (nbits >= 64) ? val : (val & ((1ULL << nbits) - 1ULL));
  bw->container |= masked << bw->bit_pos;
  bw->bit_pos += nbits;
}

static inline void zstd_bw_flush(ZstdBitWriter *bw) {
  size_t nb_bytes = bw->bit_pos >> 3;
  size_t at = (bw->pos < bw->end) ? bw->pos : bw->end;
  zstd_write_le64(bw->dst + at, bw->container);
  bw->pos += nb_bytes;
  bw->bit_pos &= 7U;
  bw->container >>= (nb_bytes * 8U);
}

static inline size_t zstd_bw_close(ZstdBitWriter *bw) {
  zstd_bw_add_fast(bw, 1ULL, 1U);
  zstd_bw_flush(bw);
  if (bw->pos >= bw->end) return 0;
  return bw->pos + (bw->bit_pos > 0 ? 1 : 0);
}

/* ========================================================================= */
/* Bit Reader (64-bit backward RFC 8878 stream)                              */
/* ========================================================================= */

typedef struct {
  const uint8_t *start;
  const uint8_t *ptr;
  uint64_t container;
  uint32_t bits_consumed;
} ZstdBitReader;

static inline int zstd_br_init(ZstdBitReader *br, const uint8_t *src, size_t len) {
  if (len == 0) return 0;
  uint8_t last = src[len - 1];
  if (last == 0) return 0;
  uint32_t highest = zstd_highbit32(last);
  uint32_t init_consumed = 8U - highest;
  br->start = src;
  if (len >= 8) {
    br->ptr = src + len - 8;
    br->container = zstd_read_le64(br->ptr);
    br->bits_consumed = init_consumed;
  } else {
    br->ptr = src;
    br->container = 0;
    for (size_t i = 0; i < len; i++) {
      br->container |= ((uint64_t)src[i]) << (i * 8U);
    }
    br->bits_consumed = (uint32_t)((8U - (uint32_t)len) * 8U + init_consumed);
  }
  return 1;
}

typedef enum {
  BR_UNFINISHED = 0,
  BR_END_OF_BUFFER = 1,
  BR_COMPLETED = 2,
  BR_OVERFLOW = 3
} ZstdBrStatus;

static inline ZstdBrStatus zstd_br_reload(ZstdBitReader *br) {
  if (br->bits_consumed > 64U) return BR_OVERFLOW;
  if (br->ptr == br->start) {
    if (br->bits_consumed == 64U) return BR_COMPLETED;
    return BR_END_OF_BUFFER;
  }
  uint32_t nb_bytes = br->bits_consumed >> 3;
  if (br->ptr - nb_bytes < br->start) {
    nb_bytes = (uint32_t)(br->ptr - br->start);
    br->ptr = br->start;
    br->container = zstd_read_le64(br->ptr);
    br->bits_consumed -= nb_bytes * 8U;
    return BR_END_OF_BUFFER;
  }
  br->ptr -= nb_bytes;
  br->container = zstd_read_le64(br->ptr);
  br->bits_consumed &= 7U;
  return BR_UNFINISHED;
}

static inline uint64_t zstd_br_read_bits(ZstdBitReader *br, uint32_t nbits) {
  if (nbits == 0) return 0;
  if (br->bits_consumed >= 64U) {
    br->bits_consumed += nbits;
    return 0;
  }
  uint64_t v = (br->container << br->bits_consumed) >> (64U - nbits);
  br->bits_consumed += nbits;
  return v;
}

/* ========================================================================= */
/* FSE Compression                                                           */
/* ========================================================================= */

static uint32_t fse_min_table_log(size_t src_size, uint32_t max_sym) {
  uint32_t mb_src = zstd_highbit32((uint32_t)src_size) + 1U;
  uint32_t mb_sym = zstd_highbit32(max_sym | 1U) + 2U;
  return mb_src < mb_sym ? mb_src : mb_sym;
}

static uint32_t fse_optimal_table_log(uint32_t max_log, size_t src_size, uint32_t max_sym, uint32_t minus) {
  if (src_size <= 1) return 5;
  uint32_t mb_src = zstd_highbit32((uint32_t)(src_size - 1)) - minus;
  uint32_t min_bits = fse_min_table_log(src_size, max_sym);
  uint32_t tlog = max_log == 0 ? 11 : max_log;
  if (mb_src < tlog) tlog = mb_src;
  if (min_bits > tlog) tlog = min_bits;
  if (tlog < 5) tlog = 5;
  if (tlog > 12) tlog = 12;
  return tlog;
}

static int fse_normalize_m2(
    int16_t *norm, uint32_t tlog, const uint32_t *count, size_t total,
    uint32_t max_sym, int16_t low_prob_count) {
  size_t syms = (size_t)max_sym + 1;
  uint32_t distributed = 0;
  uint32_t low_thresh = (uint32_t)(total >> tlog);
  uint32_t low_one = (uint32_t)((total * 3U) >> (tlog + 1));

  for (size_t s = 0; s < syms; s++) {
    uint32_t c = count[s];
    if (c == 0) { norm[s] = 0; continue; }
    if (c <= low_thresh) {
      norm[s] = low_prob_count;
      distributed++;
      total -= c;
    } else if (c <= low_one) {
      norm[s] = 1;
      distributed++;
      total -= c;
    } else {
      norm[s] = -2;
    }
  }
  uint32_t to_dist = (1U << tlog) - distributed;
  if (to_dist == 0) return (int)tlog;

  if (total / to_dist > low_one) {
    low_one = (uint32_t)((total * 3U) / ((size_t)to_dist * 2U));
    for (size_t s = 0; s < syms; s++) {
      if (norm[s] == -2 && count[s] <= low_one) {
        norm[s] = 1;
        distributed++;
        total -= count[s];
      }
    }
    to_dist = (1U << tlog) - distributed;
  }

  if (distributed == max_sym + 1) {
    size_t max_v = 0;
    uint32_t max_c = 0;
    for (size_t s = 0; s < syms; s++) {
      if (count[s] > max_c) { max_c = count[s]; max_v = s; }
    }
    norm[max_v] += (int16_t)to_dist;
    return (int)tlog;
  }

  if (total == 0) {
    int has_pos = 0;
    for (size_t s = 0; s < syms; s++) {
      if (norm[s] > 0) { has_pos = 1; break; }
    }
    if (!has_pos) {
      for (size_t s = 0; s < syms; s++) {
        if (count[s] > 0) {
          norm[s] = (int16_t)(1 + (int)to_dist);
          return (int)tlog;
        }
      }
      return 0;
    }
    size_t s = 0;
    while (to_dist > 0) {
      if (norm[s] > 0) { to_dist--; norm[s]++; }
      s = (s + 1) % syms;
    }
    return (int)tlog;
  }

  uint64_t step_scale = 62U - tlog;
  uint64_t v_step = 1ULL << (step_scale - 20U);
  uint64_t step = (1ULL << 62U) / (uint64_t)total;
  int32_t still = (int32_t)to_dist;
  size_t largest = 0;
  int16_t largest_p = 0;

  for (size_t s = 0; s < syms; s++) {
    if (norm[s] != -2) continue;
    uint64_t scaled = (uint64_t)count[s] * step;
    int16_t proba = (int16_t)(scaled >> step_scale);
    if (proba < 8) {
      uint64_t rest_to_beat = v_step * RTB_TABLE[proba];
      if (scaled - ((uint64_t)proba << step_scale) > rest_to_beat) proba++;
    }
    if (proba > largest_p) { largest_p = proba; largest = s; }
    norm[s] = proba;
    still -= proba;
  }
  norm[largest] += (int16_t)still;
  return (int)tlog;
}

static int fse_normalize_count(
    int16_t *norm, uint32_t tlog, const uint32_t *count, size_t total,
    uint32_t max_sym, int use_low_prob) {
  if (tlog > 12 || tlog < fse_min_table_log(total, max_sym)) return -1;
  int16_t low_prob = use_low_prob ? -1 : 1;
  uint32_t scale = 62U - tlog;
  uint64_t step = (1ULL << 62U) / (uint64_t)(uint32_t)total;
  uint64_t v_step = 1ULL << (scale - 20U);
  int32_t still = (int32_t)(1U << tlog);
  size_t largest = 0;
  int16_t largest_p = 0;
  uint32_t low_thresh = (uint32_t)(total >> tlog);

  for (size_t s = 0; s <= max_sym; s++) {
    if (count[s] == total) return 0;
    if (count[s] == 0) { norm[s] = 0; continue; }
    if (count[s] <= low_thresh) {
      norm[s] = low_prob;
      still -= 1;
    } else {
      uint64_t scaled = (uint64_t)count[s] * step;
      int16_t proba = (int16_t)(scaled >> scale);
      if (proba < 8) {
        uint64_t rest = v_step * RTB_TABLE[proba];
        if (scaled - ((uint64_t)proba << scale) > rest) proba++;
      }
      if (proba > largest_p) { largest_p = proba; largest = s; }
      norm[s] = proba;
      still -= proba;
    }
  }
  if (-still >= (norm[largest] >> 1)) {
    return fse_normalize_m2(norm, tlog, count, total, max_sym, low_prob);
  }
  norm[largest] += (int16_t)still;
  return (int)tlog;
}

static size_t fse_write_ncount(
    uint8_t *dst, size_t dst_cap, const int16_t *norm, uint32_t max_sym, uint32_t tlog) {
  if (tlog > 12 || tlog < 5 || dst_cap < 4) return 0;
  size_t out = 0;
  int32_t table_size = 1 << tlog;
  size_t alpha = (size_t)max_sym + 1;
  uint32_t bs = (tlog - 5U);
  int32_t bc = 4;
  size_t sym = 0;
  int prev0 = 0;
  int32_t remaining = table_size + 1;
  int32_t threshold = table_size;
  int32_t nbits = (int32_t)tlog + 1;

  while (sym < alpha && remaining > 1) {
    if (prev0) {
      size_t start = sym;
      while (sym < alpha && norm[sym] == 0) sym++;
      if (sym == alpha) break;
      while (sym >= start + 24) {
        start += 24;
        bs += 0xFFFFU << bc;
        if (out + 2 > dst_cap) return 0;
        zstd_write_le16(dst + out, (uint16_t)bs);
        out += 2;
        bs >>= 16;
      }
      while (sym >= start + 3) {
        start += 3;
        bs += 3U << bc;
        bc += 2;
      }
      bs += (uint32_t)(sym - start) << bc;
      bc += 2;
      if (bc > 16) {
        if (out + 2 > dst_cap) return 0;
        zstd_write_le16(dst + out, (uint16_t)bs);
        out += 2;
        bs >>= 16;
        bc -= 16;
      }
    }
    int32_t c = norm[sym++];
    int32_t max_v = (2 * threshold - 1) - remaining;
    remaining -= (c < 0 ? -c : c);
    c += 1;
    if (c >= threshold) c += max_v;
    bs += ((uint32_t)c) << bc;
    bc += nbits - (c < max_v ? 1 : 0);
    prev0 = (c == 1);
    if (remaining < 1) return 0;
    while (remaining < threshold) {
      nbits--;
      threshold >>= 1;
    }
    if (bc > 16) {
      if (out + 2 > dst_cap) return 0;
      zstd_write_le16(dst + out, (uint16_t)bs);
      out += 2;
      bs >>= 16;
      bc -= 16;
    }
  }
  if (remaining != 1) return 0;
  if (out + 2 > dst_cap) return 0;
  zstd_write_le16(dst + out, (uint16_t)bs);
  out += (size_t)((bc + 7) / 8);
  return out;
}

static void fse_build_ctable(ZstdFseCTable *ct, const int16_t *norm, uint32_t max_sym, uint32_t tlog) {
  uint32_t table_size = 1U << tlog;
  uint32_t step = (table_size >> 1) + (table_size >> 3) + 3U;
  uint32_t mask = table_size - 1U;
  uint32_t syms = max_sym + 1U;
  uint32_t cumul[65];
  uint8_t table_sym[512];
  uint32_t high = mask;

  ct->table_log = tlog;
  ct->max_symbol = max_sym;
  cumul[0] = 0;
  for (uint32_t u = 1; u <= syms; u++) {
    if (norm[u - 1] == -1) {
      cumul[u] = cumul[u - 1] + 1U;
      table_sym[high--] = (uint8_t)(u - 1);
    } else {
      cumul[u] = cumul[u - 1] + (uint32_t)norm[u - 1];
    }
  }
  cumul[syms] = table_size + 1U;

  uint32_t pos = 0;
  for (uint32_t s = 0; s < syms; s++) {
    int16_t cnt = norm[s];
    for (int32_t n = 0; n < cnt; n++) {
      table_sym[pos] = (uint8_t)s;
      pos = (pos + step) & mask;
      while (pos > high) pos = (pos + step) & mask;
    }
  }
  for (uint32_t u = 0; u < table_size; u++) {
    uint8_t s = table_sym[u] & 63U;
    ct->state_table[cumul[s]++ & 511U] = (uint16_t)(table_size + u);
  }

  uint32_t total = 0;
  for (uint32_t s = 0; s < syms; s++) {
    int16_t cnt = norm[s];
    if (cnt == 0) {
      ct->sym_tt[s].delta_nb_bits = ((tlog + 1U) << 16) - (1U << tlog);
      ct->sym_tt[s].delta_find_state = 0;
    } else if (cnt == -1 || cnt == 1) {
      ct->sym_tt[s].delta_nb_bits = (tlog << 16) - (1U << tlog);
      ct->sym_tt[s].delta_find_state = (int32_t)total - 1;
      total += 1U;
    } else {
      uint32_t n = (uint32_t)cnt;
      uint32_t max_bits_out = tlog - zstd_highbit32(n - 1U);
      uint32_t min_state_plus = n << max_bits_out;
      ct->sym_tt[s].delta_nb_bits = (max_bits_out << 16) - min_state_plus;
      ct->sym_tt[s].delta_find_state = (int32_t)total - (int32_t)n;
      total += n;
    }
  }
}

static void fse_build_ctable_rle(ZstdFseCTable *ct, uint8_t sym) {
  ct->table_log = 0;
  ct->max_symbol = sym;
  ct->state_table[0] = 0;
  ct->state_table[1] = 0;
  ct->sym_tt[sym & 63U].delta_find_state = 0;
  ct->sym_tt[sym & 63U].delta_nb_bits = 0;
}

typedef struct {
  int32_t value;
  const ZstdFseCTable *ct;
} ZstdFseCState;

static inline void fse_cstate_init(ZstdFseCState *cs, const ZstdFseCTable *ct, uint32_t sym) {
  const ZstdFseSymTransform *tt = &ct->sym_tt[sym & 63U];
  uint32_t nb_bits_out = (tt->delta_nb_bits + (1U << 15)) >> 16;
  cs->ct = ct;
  int32_t st_idx = (int32_t)(nb_bits_out << 16) - (int32_t)tt->delta_nb_bits;
  cs->value = (int32_t)ct->state_table[((st_idx >> nb_bits_out) + tt->delta_find_state) & 511U];
}

static inline void fse_cstate_encode(ZstdFseCState *cs, ZstdBitWriter *bw, uint32_t sym) {
  const ZstdFseSymTransform *tt = &cs->ct->sym_tt[sym & 63U];
  uint32_t nb_bits = ((uint32_t)cs->value + tt->delta_nb_bits) >> 16;
  zstd_bw_add(bw, (uint64_t)cs->value, nb_bits);
  cs->value = (int32_t)cs->ct->state_table[((cs->value >> nb_bits) + tt->delta_find_state) & 511U];
}

static inline void fse_cstate_advance(ZstdFseCState *cs, const ZstdFseSymTransform *tt, uint64_t *bits_out, uint32_t *nb_out) {
  uint32_t nb_bits = ((uint32_t)cs->value + tt->delta_nb_bits) >> 16;
  uint64_t mask = (1ULL << nb_bits) - 1ULL;
  *bits_out = (uint64_t)cs->value & mask;
  *nb_out = nb_bits;
  cs->value = (int32_t)cs->ct->state_table[((cs->value >> nb_bits) + tt->delta_find_state) & 511U];
}

static inline void fse_cstate_flush(const ZstdFseCState *cs, ZstdBitWriter *bw) {
  zstd_bw_add(bw, (uint64_t)cs->value, cs->ct->table_log);
}

static size_t fse_compress_small(
    uint8_t *dst, size_t dst_cap, const uint8_t *src, size_t src_len,
    uint32_t max_sym_bound, uint32_t max_tlog) {
  if (src_len <= 2) return 0;
  uint32_t counts[256];
  uint32_t max_sym = 0;
  uint32_t max_cnt = zstd_hist_count(counts, src, src_len, &max_sym);
  if (max_sym > max_sym_bound) return 0;
  if (max_cnt == src_len) return 1;
  if (max_cnt == 1) return 0;
  uint32_t tlog = fse_optimal_table_log(max_tlog, src_len, max_sym, 2);
  int16_t norm[64];
  if (fse_normalize_count(norm, tlog, counts, src_len, max_sym, 0) <= 0) return 0;
  size_t hdr = fse_write_ncount(dst, dst_cap, norm, max_sym, tlog);
  if (hdr == 0) return 0;

  ZstdFseCTable ct;
  fse_build_ctable(&ct, norm, max_sym, tlog);

  ZstdBitWriter bw;
  if (!zstd_bw_init(&bw, dst + hdr, dst_cap - hdr)) return 0;

  size_t ip = src_len;
  ZstdFseCState s1, s2;
  if (src_len & 1U) {
    fse_cstate_init(&s1, &ct, src[--ip]);
    fse_cstate_init(&s2, &ct, src[--ip]);
    fse_cstate_encode(&s1, &bw, src[--ip]);
    zstd_bw_flush(&bw);
  } else {
    fse_cstate_init(&s2, &ct, src[--ip]);
    fse_cstate_init(&s1, &ct, src[--ip]);
  }
  if ((src_len - 2) & 2U) {
    fse_cstate_encode(&s2, &bw, src[--ip]);
    fse_cstate_encode(&s1, &bw, src[--ip]);
    zstd_bw_flush(&bw);
  }
  while (ip > 0) {
    fse_cstate_encode(&s2, &bw, src[--ip]);
    fse_cstate_encode(&s1, &bw, src[--ip]);
    fse_cstate_encode(&s2, &bw, src[--ip]);
    fse_cstate_encode(&s1, &bw, src[--ip]);
    zstd_bw_flush(&bw);
  }
  fse_cstate_flush(&s2, &bw);
  fse_cstate_flush(&s1, &bw);
  size_t sz = zstd_bw_close(&bw);
  if (sz == 0) return 0;
  return hdr + sz;
}

/* ========================================================================= */
/* Huffman Tree Build + 4-Stream Unrolled Encoder                            */
/* ========================================================================= */

typedef struct {
  uint32_t count;
  uint16_t parent;
  uint8_t byte;
  uint8_t nb_bits;
} HufNode;

static void huf_build_ctable(ZstdHufCTable *ht, const uint32_t counts[256], uint32_t max_sym, uint32_t max_bits) {
  HufNode nodes[514];
  memset(nodes, 0, sizeof(nodes));
  uint32_t n_syms = 0;
  for (uint32_t s = 0; s <= max_sym; s++) {
    if (counts[s] != 0) {
      nodes[1 + n_syms].count = counts[s];
      nodes[1 + n_syms].byte = (uint8_t)s;
      n_syms++;
    }
  }
  /* Insertion sort descending by count (ties broken by symbol asc -> lower leaf gets smaller byte) */
  for (uint32_t i = 2; i <= n_syms; i++) {
    HufNode key = nodes[i];
    uint32_t j = i;
    while (j > 1 && (nodes[j - 1].count < key.count ||
                     (nodes[j - 1].count == key.count && nodes[j - 1].byte > key.byte))) {
      nodes[j] = nodes[j - 1];
      j--;
    }
    nodes[j] = key;
  }

  /* Tree leaves at 1..n_syms, internal nodes at 257.. */
  nodes[0].count = (1U << 30);
  const uint32_t start_node = 257;
  uint32_t low_s = n_syms;
  uint32_t node_nb = start_node;
  uint32_t node_root = start_node + n_syms - 2U;
  uint32_t low_n = start_node;

  if (n_syms < 2) {
    memset(ht->nb_bits, 0, sizeof(ht->nb_bits));
    memset(ht->code_val, 0, sizeof(ht->code_val));
    ht->table_log = 1;
    ht->max_symbol = max_sym;
    if (n_syms == 1) {
      ht->nb_bits[nodes[1].byte] = 1;
      ht->code_val[nodes[1].byte] = 0;
    }
    return;
  }

  nodes[node_nb].count = nodes[low_s].count + nodes[low_s - 1].count;
  nodes[low_s].parent = (uint16_t)node_nb;
  nodes[low_s - 1].parent = (uint16_t)node_nb;
  node_nb++;
  low_s -= 2;
  for (uint32_t n = node_nb; n <= node_root; n++) nodes[n].count = (1U << 30);

  while (node_nb <= node_root) {
    uint32_t n1 = (nodes[low_s].count < nodes[low_n].count) ? low_s-- : low_n++;
    uint32_t n2 = (nodes[low_s].count < nodes[low_n].count) ? low_s-- : low_n++;
    nodes[node_nb].count = nodes[n1].count + nodes[n2].count;
    nodes[n1].parent = (uint16_t)node_nb;
    nodes[n2].parent = (uint16_t)node_nb;
    node_nb++;
  }

  nodes[node_root].nb_bits = 0;
  for (int32_t n = (int32_t)node_root - 1; n >= (int32_t)start_node; n--) {
    nodes[n].nb_bits = (uint8_t)(nodes[nodes[n].parent].nb_bits + 1U);
  }
  for (uint32_t n = 1; n <= n_syms; n++) {
    nodes[n].nb_bits = (uint8_t)(nodes[nodes[n].parent].nb_bits + 1U);
  }

  uint32_t largest_bits = nodes[n_syms].nb_bits;
  if (largest_bits > max_bits) {
    int32_t total_cost = 0;
    int32_t base_cost = 1 << (largest_bits - max_bits);
    int32_t n = (int32_t)n_syms;
    while (n >= 1 && nodes[n].nb_bits > max_bits) {
      total_cost += base_cost - (1 << (largest_bits - nodes[n].nb_bits));
      nodes[n].nb_bits = (uint8_t)max_bits;
      n--;
    }
    while (n >= 1 && nodes[n].nb_bits == max_bits) n--;
    total_cost >>= (largest_bits - max_bits);

    const uint32_t NO_SYM = 0xF0F0F0F0U;
    uint32_t rank_last[14];
    for (int i = 0; i < 14; i++) rank_last[i] = NO_SYM;
    uint32_t cur_bits = max_bits;
    for (int32_t pos = n; pos >= 1; pos--) {
      if (nodes[pos].nb_bits < cur_bits) {
        cur_bits = nodes[pos].nb_bits;
        rank_last[max_bits - cur_bits] = (uint32_t)pos;
      }
    }
    while (total_cost > 0) {
      uint32_t nb_dec = zstd_highbit32((uint32_t)total_cost) + 1U;
      while (nb_dec > 1) {
        uint32_t hp = rank_last[nb_dec];
        uint32_t lp = rank_last[nb_dec - 1U];
        if (hp == NO_SYM) { nb_dec--; continue; }
        if (lp == NO_SYM) break;
        if (nodes[hp].count <= 2U * nodes[lp].count) break;
        nb_dec--;
      }
      while (nb_dec <= max_bits && rank_last[nb_dec] == NO_SYM) nb_dec++;
      total_cost -= (int32_t)(1U << (nb_dec - 1U));
      uint32_t promoted = rank_last[nb_dec];
      nodes[promoted].nb_bits++;
      if (rank_last[nb_dec - 1U] == NO_SYM) rank_last[nb_dec - 1U] = promoted;
      if (promoted <= 1U) {
        rank_last[nb_dec] = NO_SYM;
      } else {
        rank_last[nb_dec]--;
        if (nodes[rank_last[nb_dec]].nb_bits != max_bits - nb_dec) {
          rank_last[nb_dec] = NO_SYM;
        }
      }
    }
    while (total_cost < 0) {
      if (rank_last[1] == NO_SYM) {
        while (nodes[n].nb_bits == max_bits) n--;
        nodes[n + 1].nb_bits--;
        rank_last[1] = (uint32_t)(n + 1);
        total_cost++;
        continue;
      }
      uint32_t pos = rank_last[1] + 1U;
      nodes[pos].nb_bits--;
      rank_last[1]++;
      total_cost++;
    }
    largest_bits = max_bits;
  }

  uint16_t nb_per_rank[13] = {0};
  uint16_t val_per_rank[13] = {0};
  memset(ht->nb_bits, 0, sizeof(ht->nb_bits));
  for (uint32_t n = 1; n <= n_syms; n++) {
    nb_per_rank[nodes[n].nb_bits]++;
    ht->nb_bits[nodes[n].byte] = nodes[n].nb_bits;
  }
  uint16_t min_code = 0;
  for (uint32_t b = largest_bits; b >= 1; b--) {
    val_per_rank[b] = min_code;
    min_code += nb_per_rank[b];
    min_code >>= 1;
  }
  for (uint32_t s = 0; s <= max_sym; s++) {
    uint16_t b = ht->nb_bits[s];
    if (b != 0) {
      ht->code_val[s] = val_per_rank[b]++;
    } else {
      ht->code_val[s] = 0;
    }
  }
  ht->table_log = largest_bits;
  ht->max_symbol = max_sym;
}

static size_t huf_write_ctable(uint8_t *dst, size_t dst_cap, const ZstdHufCTable *ht) {
  if (dst_cap < 2 || ht->max_symbol == 0 || ht->max_symbol > 255) return 0;
  uint8_t bits_to_w[13] = {0};
  for (uint32_t b = 1; b <= ht->table_log; b++) {
    bits_to_w[b] = (uint8_t)(ht->table_log + 1U - b);
  }
  uint8_t weights[256];
  uint32_t listed = ht->max_symbol;
  for (uint32_t s = 0; s < listed; s++) {
    weights[s] = bits_to_w[ht->nb_bits[s]];
  }
  weights[listed] = 0;

  if (listed >= 4) {
    size_t h_sz = fse_compress_small(dst + 1, dst_cap - 1, weights, listed, 12, 6);
    if (h_sz > 1 && h_sz < 128 && (listed > 128 || h_sz < (listed + 1U) / 2U)) {
      dst[0] = (uint8_t)h_sz;
      return 1 + h_sz;
    }
  }
  if (listed > 128) return 0;
  size_t raw_sz = 1 + (listed + 1U) / 2U;
  if (raw_sz > dst_cap) return 0;
  dst[0] = (uint8_t)(127U + listed);
  for (size_t i = 0; i < (listed + 1U) / 2U; i++) {
    dst[1 + i] = (uint8_t)((weights[2 * i] << 4) | weights[2 * i + 1]);
  }
  return raw_sz;
}

static size_t huf_compress_1x_stream(
    uint8_t *dst, size_t dst_cap, const uint8_t *src, size_t src_len,
    const uint64_t packed[256]) {
  if (dst_cap <= 8 || src_len == 0) return 0;
  uint8_t *out_ptr = dst;
  size_t pos = 0;
  size_t end = dst_cap - 8;
  uint64_t c0 = 0, b0 = 0;

  size_t n = src_len;
  size_t rem = n & 3U;
  for (size_t i = n; i > n - rem; i--) {
    uint64_t code = packed[src[i - 1]];
    c0 = (c0 >> (code & 63U)) | (code & ~0xFFULL);
    b0 += (code & 0xFFU);
  }
  {
    uint32_t nb_bits = (uint32_t)(b0 & 0xFFU);
    uint64_t bits = (nb_bits == 0) ? 0 : (c0 >> (64U - nb_bits));
    size_t at = pos < end ? pos : end;
    zstd_write_le64(out_ptr + at, bits);
    pos += (nb_bits >> 3);
    b0 &= 7U;
  }
  n -= rem;

  while (n >= 8) {
    n -= 8;
    uint64_t x0 = packed[src[n + 7]];
    uint64_t x1 = packed[src[n + 6]];
    uint64_t x2 = packed[src[n + 5]];
    uint64_t x3 = packed[src[n + 4]];
    c0 = (c0 >> (x0 & 63U)) | x0; b0 += x0;
    c0 = (c0 >> (x1 & 63U)) | x1; b0 += x1;
    c0 = (c0 >> (x2 & 63U)) | x2; b0 += x2;
    c0 = (c0 >> (x3 & 63U)) | (x3 & ~0xFFULL); b0 += (x3 & 0xFFULL);

    uint64_t y0 = packed[src[n + 3]];
    uint64_t y1 = packed[src[n + 2]];
    uint64_t y2 = packed[src[n + 1]];
    uint64_t y3 = packed[src[n]];
    uint64_t c1 = 0, b1 = 0;
    c1 = (c1 >> (y0 & 63U)) | y0; b1 += y0;
    c1 = (c1 >> (y1 & 63U)) | y1; b1 += y1;
    c1 = (c1 >> (y2 & 63U)) | y2; b1 += y2;
    c1 = (c1 >> (y3 & 63U)) | (y3 & ~0xFFULL); b1 += (y3 & 0xFFULL);

    uint32_t nb = (uint32_t)(b0 & 0xFFU);
    uint64_t bits = (nb == 0) ? 0 : (c0 >> (64U - nb));
    size_t at = pos < end ? pos : end;
    zstd_write_le64(out_ptr + at, bits);
    pos += (nb >> 3);
    b0 &= 7U;

    uint32_t nb1 = (uint32_t)(b1 & 0xFFU);
    c0 = (c0 >> (nb1 & 63U)) | c1;
    b0 += nb1;
    nb = (uint32_t)(b0 & 0xFFU);
    bits = (nb == 0) ? 0 : (c0 >> (64U - nb));
    at = pos < end ? pos : end;
    zstd_write_le64(out_ptr + at, bits);
    pos += (nb >> 3);
    b0 &= 7U;
  }
  if (n == 4) {
    uint64_t y0 = packed[src[3]];
    uint64_t y1 = packed[src[2]];
    uint64_t y2 = packed[src[1]];
    uint64_t y3 = packed[src[0]];
    c0 = (c0 >> (y0 & 63U)) | y0; b0 += y0;
    c0 = (c0 >> (y1 & 63U)) | y1; b0 += y1;
    c0 = (c0 >> (y2 & 63U)) | y2; b0 += y2;
    c0 = (c0 >> (y3 & 63U)) | (y3 & ~0xFFULL); b0 += (y3 & 0xFFULL);
    uint32_t nb = (uint32_t)(b0 & 0xFFU);
    uint64_t bits = (nb == 0) ? 0 : (c0 >> (64U - nb));
    size_t at = pos < end ? pos : end;
    zstd_write_le64(out_ptr + at, bits);
    pos += (nb >> 3);
    b0 &= 7U;
  }
  /* Close stream: push trailing 1 bit */
  c0 = (c0 >> 1) | (1ULL << 63);
  b0 += 1U;
  uint32_t final_nb = (uint32_t)(b0 & 0xFFU);
  uint64_t final_bits = (final_nb == 0) ? 0 : (c0 >> (64U - final_nb));
  size_t at = pos < end ? pos : end;
  zstd_write_le64(out_ptr + at, final_bits);
  pos += (final_nb >> 3);
  b0 &= 7U;
  if (pos >= end) return 0;
  return pos + ((b0 & 0xFFU) > 0 ? 1 : 0);
}

static size_t huf_compress_4x_stream(
    uint8_t *dst, size_t dst_cap, const uint8_t *src, size_t src_len,
    const uint64_t packed[256]) {
  if (dst_cap < 17 || src_len < 12) return 0;
  size_t seg = (src_len + 3U) / 4U;
  size_t op = 6;
  size_t ip = 0;
  for (int st = 0; st < 4; st++) {
    size_t end = (st == 3) ? src_len : (ip + seg);
    size_t sz = huf_compress_1x_stream(dst + op, dst_cap - op, src + ip, end - ip, packed);
    if (sz == 0 || sz > 65535U) return 0;
    if (st < 3) zstd_write_le16(dst + st * 2, (uint16_t)sz);
    op += sz;
    ip = end;
  }
  return op;
}

static inline void write_comp_lit_hdr(
    uint8_t *dst, size_t lh_size, uint32_t kind, int single_stream,
    size_t lit_len, size_t c_sz) {
  if (lh_size == 3) {
    uint32_t lhc = kind | ((single_stream ? 0U : 1U) << 2) |
                   ((uint32_t)lit_len << 4) | ((uint32_t)c_sz << 14);
    dst[0] = (uint8_t)lhc;
    dst[1] = (uint8_t)(lhc >> 8);
    dst[2] = (uint8_t)(lhc >> 16);
  } else if (lh_size == 4) {
    uint32_t lhc = kind | (2U << 2) | ((uint32_t)lit_len << 4) | ((uint32_t)c_sz << 18);
    zstd_write_le32(dst, lhc);
  } else {
    uint32_t lhc = kind | (3U << 2) | ((uint32_t)lit_len << 4) | ((uint32_t)c_sz << 22);
    zstd_write_le32(dst, lhc);
    dst[4] = (uint8_t)(c_sz >> 10);
  }
}

static size_t zstd_compress_literals_section(
    ZstdCctxNative *ctx, const uint8_t *src, size_t lit_len,
    uint8_t *dst, size_t dst_cap, int suspect_incomp) {
  size_t raw_hdr = 1 + (lit_len > 31) + (lit_len > 4095);
  if (ctx->prev.huf_repeat_valid) ctx->next.huf_ctable = ctx->prev.huf_ctable;
  ctx->next.huf_repeat_valid = ctx->prev.huf_repeat_valid;

  size_t min_lits = ctx->prev.huf_repeat_valid ? 6 : 64;
  if (lit_len >= min_lits && dst_cap >= 16) {
    uint32_t counts[256];
    uint32_t max_sym = 0;
    /* Check RLE quickly when small or after hist */
    int try_huf = 1;
    if (suspect_incomp && lit_len >= 512) {
      uint32_t scnt[256];
      uint32_t smax = 0;
      uint32_t top = zstd_hist_count(scnt, src, 64, &smax);
      if (top < 6) try_huf = 0;
    }

    if (try_huf) {
      uint32_t max_cnt = zstd_hist_count(counts, src, lit_len, &max_sym);
      if (max_cnt == lit_len) {
        ctx->next.huf_repeat_valid = 0;
        if (raw_hdr + 1 > dst_cap) return 0;
        if (raw_hdr == 1) dst[0] = (uint8_t)(ZSTD_ENC_RLE | (lit_len << 3));
        else if (raw_hdr == 2) zstd_write_le16(dst, (uint16_t)(ZSTD_ENC_RLE | (1U << 2) | (lit_len << 4)));
        else {
          uint32_t v = (uint32_t)(ZSTD_ENC_RLE | (3U << 2) | (lit_len << 4));
          dst[0] = (uint8_t)v; dst[1] = (uint8_t)(v >> 8); dst[2] = (uint8_t)(v >> 16);
        }
        dst[raw_hdr] = src[0];
        return raw_hdr + 1;
      }

      /* Also allow raw RLE fast check done above; now check Repeat vs fresh HUF */
      size_t lh_size = 3 + (lit_len >= 1024) + (lit_len >= 16384);
      int single_stream = (lit_len < 256);

      /* Check if previous HUF table covers every present symbol and estimates smaller */
      int can_repeat = 0;
      size_t rep_est = (size_t)-1;
      if (ctx->prev.huf_repeat_valid && ctx->prev.huf_ctable.max_symbol >= max_sym) {
        can_repeat = 1;
        size_t bits = 0;
        for (uint32_t s = 0; s <= max_sym; s++) {
          if (counts[s] != 0) {
            uint16_t nb = ctx->prev.huf_ctable.nb_bits[s];
            if (nb == 0) { can_repeat = 0; break; }
            bits += (size_t)nb * counts[s];
          }
        }
        if (can_repeat) rep_est = bits >> 3;
      }

      ZstdHufCTable new_ht;
      uint32_t tlog = fse_optimal_table_log(ZSTD_LIT_HUF_LOG, lit_len, max_sym, 1);
      huf_build_ctable(&new_ht, counts, max_sym, tlog);
      size_t new_bits = 0;
      for (uint32_t s = 0; s <= max_sym; s++) {
        new_bits += (size_t)new_ht.nb_bits[s] * counts[s];
      }
      size_t new_est = (new_bits >> 3) + (max_sym >> 1) + 4;

      size_t min_gain = (lit_len >> 6) + 2;
      if (can_repeat && rep_est <= new_est && lh_size + rep_est + 8 < lit_len - min_gain) {
        if (lh_size == 3) single_stream = 1;
        uint64_t packed[256];
        const ZstdHufCTable *pt = &ctx->prev.huf_ctable;
        for (int s = 0; s < 256; s++) {
          uint32_t nb = pt->nb_bits[s];
          packed[s] = ((uint64_t)pt->code_val[s] << ((64U - nb) & 63U)) | nb;
        }
        size_t c_sz = single_stream
            ? huf_compress_1x_stream(dst + lh_size, dst_cap - lh_size, src, lit_len, packed)
            : huf_compress_4x_stream(dst + lh_size, dst_cap - lh_size, src, lit_len, packed);
        if (c_sz > 0 && c_sz < lit_len - min_gain) {
          write_comp_lit_hdr(dst, lh_size, ZSTD_ENC_REPEAT, single_stream, lit_len, c_sz);
          return lh_size + c_sz;
        }
      }

      if (dst_cap > lh_size + 16 && (new_bits >> 3) + 8 < lit_len - min_gain) {
        size_t h_sz = huf_write_ctable(dst + lh_size, dst_cap - lh_size, &new_ht);
        if (h_sz > 0 && h_sz + lh_size < dst_cap) {
          uint64_t packed[256];
          for (int s = 0; s < 256; s++) {
            uint32_t nb = new_ht.nb_bits[s];
            packed[s] = ((uint64_t)new_ht.code_val[s] << ((64U - nb) & 63U)) | nb;
          }
          size_t stream_sz = single_stream
              ? huf_compress_1x_stream(dst + lh_size + h_sz, dst_cap - lh_size - h_sz, src, lit_len, packed)
              : huf_compress_4x_stream(dst + lh_size + h_sz, dst_cap - lh_size - h_sz, src, lit_len, packed);
          size_t c_sz = (stream_sz > 0) ? (h_sz + stream_sz) : 0;
          if (c_sz > 0 && c_sz < lit_len - min_gain) {
            ctx->next.huf_ctable = new_ht;
            ctx->next.huf_repeat_valid = 1;
            write_comp_lit_hdr(dst, lh_size, ZSTD_ENC_COMPRESSED, single_stream, lit_len, c_sz);
            return lh_size + c_sz;
          }
        }
      }
    }
  }

  /* Without sequences, raw literals plus headers cannot beat a raw block.
     Leave the only copy to compress_one_block. */
  if (ctx->store.seq_len == 0) return 0;
  if (raw_hdr + lit_len > dst_cap) return 0;
  if (raw_hdr == 1) dst[0] = (uint8_t)(ZSTD_ENC_BASIC | (lit_len << 3));
  else if (raw_hdr == 2) zstd_write_le16(dst, (uint16_t)(ZSTD_ENC_BASIC | (1U << 2) | (lit_len << 4)));
  else {
    uint32_t v = (uint32_t)(ZSTD_ENC_BASIC | (3U << 2) | (lit_len << 4));
    dst[0] = (uint8_t)v; dst[1] = (uint8_t)(v >> 8); dst[2] = (uint8_t)(v >> 16);
  }
  if (lit_len > 0) memcpy(dst + raw_hdr, src, lit_len);
  return raw_hdr + lit_len;
}

/* ========================================================================= */
/* Sequence Encoding & Bitstream Writer                                      */
/* ========================================================================= */

static size_t seq_cross_cost(const int16_t *norm, uint32_t log, const uint32_t *cnt, uint32_t max_sym) {
  uint32_t shift = 8U - log;
  size_t cost = 0;
  for (uint32_t s = 0; s <= max_sym; s++) {
    uint32_t c = cnt[s];
    if (c == 0) continue;
    uint32_t na = (norm[s] == -1) ? 1U : (uint32_t)norm[s];
    cost += (size_t)c * INV_PROB_LOG256[(na << shift) & 255U];
  }
  return cost >> 8;
}

static size_t seq_entropy_cost(const uint32_t *cnt, uint32_t max_sym, size_t total) {
  size_t cost = 0;
  for (uint32_t s = 0; s <= max_sym; s++) {
    uint32_t c = cnt[s];
    if (c == 0) continue;
    uint32_t norm = (uint32_t)((256ULL * c) / total);
    if (norm == 0) norm = 1;
    cost += (size_t)c * INV_PROB_LOG256[norm & 255U];
  }
  return cost >> 8;
}

static size_t seq_fse_cost(const ZstdFseCTable *ct, const uint32_t *cnt, uint32_t max_sym) {
  if (ct->max_symbol < max_sym) return (size_t)-1;
  uint32_t bad = (ct->table_log + 1U) << 8;
  size_t cost = 0;
  for (uint32_t s = 0; s <= max_sym; s++) {
    uint32_t c = cnt[s];
    if (c == 0) continue;
    uint32_t delta = ct->sym_tt[s].delta_nb_bits;
    uint32_t min_bits = (delta + (1U << 16) - 1U) >> 16;
    if (min_bits > ct->table_log) return (size_t)-1;
    uint32_t max_bits = delta >> 16;
    uint32_t approx = (((max_bits + min_bits) << 7) + 128U);
    if (approx >= bad) return (size_t)-1;
    cost += (size_t)c * approx;
  }
  return cost >> 8;
}

static const ZstdFseCTable *predef_ctable(int kind) {
  static ZstdFseCTable tbl[3];
  static ZstdAtomic init_state = 0;
  if (ZSTD_UNLIKELY(zstd_begin_once(&init_state))) {
    fse_build_ctable(&tbl[0], LL_DEFAULT_NORM, ZSTD_MAX_LL, LL_DEFAULT_NORM_LOG);
    fse_build_ctable(&tbl[1], OF_DEFAULT_NORM, ZSTD_DEFAULT_MAX_OFF, OF_DEFAULT_NORM_LOG);
    fse_build_ctable(&tbl[2], ML_DEFAULT_NORM, ZSTD_MAX_ML, ML_DEFAULT_NORM_LOG);
    zstd_publish(&init_state, 2);
  }
  return &tbl[kind];
}

static uint32_t build_seq_ctable_kind(
    uint8_t *dst, size_t dst_cap, size_t *written,
    ZstdFseCTable *next_ct, int *next_valid,
    const ZstdFseCTable *prev_ct, int prev_valid,
    const uint32_t *cnt, uint32_t max_sym, uint32_t most_freq, size_t nb_seq,
    const ZstdFseCTable *predef_ct, const int16_t *def_norm,
    uint32_t def_max, uint32_t def_log, uint32_t max_fse_log,
    uint8_t last_code, ZstdStrategy strat) {
  if (most_freq == nb_seq) {
    *next_valid = 0;
    if (max_sym <= def_max && nb_seq <= 2) {
      *next_ct = *predef_ct;
      *written = 0;
      return ZSTD_ENC_BASIC;
    }
    if (dst_cap < 1) { *written = (size_t)-1; return 0; }
    fse_build_ctable_rle(next_ct, last_code);
    dst[0] = last_code;
    *written = 1;
    return ZSTD_ENC_RLE;
  }

  int def_ok = (max_sym <= def_max);
  int16_t norm[64];
  uint32_t tlog = fse_optimal_table_log(max_fse_log, nb_seq, max_sym, 2);
  if (strat < ZSTD_STRAT_ROW_LAZY) {
    if (def_ok) {
      size_t min_dyn = ((1ULL << def_log) * (strat == ZSTD_STRAT_FAST ? 9U : 8U)) >> 3;
      if (prev_valid && prev_ct->max_symbol >= max_sym && nb_seq < 1000) {
        int ok = 1;
        for (uint32_t s = 0; s <= max_sym; s++) {
          if (cnt[s] && (((prev_ct->sym_tt[s].delta_nb_bits + ((1U << 16) - 1U)) >> 16) > prev_ct->table_log)) { ok = 0; break; }
        }
        if (ok) {
          *next_ct = *prev_ct;
          *next_valid = 1;
          *written = 0;
          return ZSTD_ENC_REPEAT;
        }
      }
      if (nb_seq < min_dyn || most_freq < (nb_seq >> (def_log - 1U))) {
        *next_ct = *predef_ct;
        *next_valid = 0;
        *written = 0;
        return ZSTD_ENC_BASIC;
      }
    }
    if (fse_normalize_count(norm, tlog, cnt, nb_seq, max_sym, nb_seq >= 2048) <= 0) {
      if (def_ok) {
        *next_ct = *predef_ct;
        *next_valid = 0;
        *written = 0;
        return ZSTD_ENC_BASIC;
      }
      *written = (size_t)-1;
      return 0;
    }
    size_t hdr_sz = fse_write_ncount(dst, dst_cap, norm, max_sym, tlog);
    if (hdr_sz == 0) { *written = (size_t)-1; return 0; }
    fse_build_ctable(next_ct, norm, max_sym, tlog);
    *next_valid = 1;
    *written = hdr_sz;
    return ZSTD_ENC_COMPRESSED;
  }

  size_t basic_cost = def_ok ? seq_cross_cost(def_norm, def_log, cnt, max_sym) : (size_t)-1;
  size_t rep_cost = (size_t)-1;
  if (prev_valid && prev_ct->max_symbol >= max_sym) {
    rep_cost = seq_fse_cost(prev_ct, cnt, max_sym);
  }
  uint8_t wksp[256];
  size_t h_cached = 0;
  size_t hdr_cost = 64;
  int norm_ok = fse_normalize_count(norm, tlog, cnt, nb_seq, max_sym, nb_seq >= 2048) > 0;
  if (norm_ok) {
    h_cached = fse_write_ncount(wksp, sizeof(wksp), norm, max_sym, tlog);
    if (h_cached > 0) hdr_cost = h_cached;
  }
  size_t comp_cost = (hdr_cost << 3) + seq_entropy_cost(cnt, max_sym, nb_seq);
  if (basic_cost <= rep_cost && basic_cost <= comp_cost) {
    *next_ct = *predef_ct;
    *next_valid = 0;
    *written = 0;
    return ZSTD_ENC_BASIC;
  }
  if (rep_cost <= comp_cost) {
    *next_ct = *prev_ct;
    *next_valid = 1;
    *written = 0;
    return ZSTD_ENC_REPEAT;
  }
  if (!norm_ok) {
    if (def_ok) {
      *next_ct = *predef_ct;
      *next_valid = 0;
      *written = 0;
      return ZSTD_ENC_BASIC;
    }
    *written = (size_t)-1;
    return 0;
  }
  size_t hdr_sz = 0;
  if (h_cached > 0 && h_cached <= dst_cap) {
    memcpy(dst, wksp, h_cached);
    hdr_sz = h_cached;
  } else {
    hdr_sz = fse_write_ncount(dst, dst_cap, norm, max_sym, tlog);
  }
  if (hdr_sz == 0) { *written = (size_t)-1; return 0; }
  fse_build_ctable(next_ct, norm, max_sym, tlog);
  *next_valid = 1;
  *written = hdr_sz;
  return ZSTD_ENC_COMPRESSED;
}

static size_t zstd_encode_seq_bitstream(
    uint8_t *dst, size_t dst_cap, const ZstdCompressState *st, const ZstdSeqStore *store) {
  ZstdBitWriter bw;
  if (!zstd_bw_init(&bw, dst, dst_cap)) return 0;
  size_t n = store->seq_len;
  const ZstdSeq *seqs = store->seqs;
  const uint8_t *llc = store->lit_codes;
  const uint8_t *ofc = store->of_codes;
  const uint8_t *mlc = store->ml_codes;

  size_t i = n - 1;
  ZstdFseCState sm, so, sl;
  fse_cstate_init(&sm, &st->ml_ctable, mlc[i]);
  fse_cstate_init(&so, &st->of_ctable, ofc[i]);
  fse_cstate_init(&sl, &st->ll_ctable, llc[i]);

  {
    uint32_t ll_b = LL_BITS[llc[i]];
    uint32_t ml_b = ML_BITS[mlc[i]];
    uint32_t of_b = ofc[i];
    if (ll_b + ml_b + of_b <= 31U) {
      uint64_t extra = (seqs[i].lit_length & ((1ULL << ll_b) - 1ULL))
          | ((seqs[i].ml_base & ((1ULL << ml_b) - 1ULL)) << ll_b)
          | ((seqs[i].off_base & ((1ULL << of_b) - 1ULL)) << (ll_b + ml_b));
      zstd_bw_add_fast(&bw, extra, ll_b + ml_b + of_b);
      zstd_bw_flush(&bw);
    } else {
      zstd_bw_add(&bw, seqs[i].lit_length, ll_b);
      zstd_bw_add(&bw, seqs[i].ml_base, ml_b);
      zstd_bw_flush(&bw);
      zstd_bw_add(&bw, seqs[i].off_base, of_b);
      zstd_bw_flush(&bw);
    }
  }

  /* Fast 64-bit reverse loop with direct 8-byte store when room suffices */
  while (i > 0) {
    i--;
    uint8_t lc = llc[i];
    uint8_t mc = mlc[i];
    uint8_t oc = ofc[i];
    uint32_t ll_b = LL_BITS[lc];
    uint32_t ml_b = ML_BITS[mc];
    uint32_t of_b = oc;
    uint32_t extra_bits = ll_b + ml_b + of_b;

    if (ZSTD_LIKELY(extra_bits <= 30U)) {
      uint64_t b_of, b_ml, b_ll;
      uint32_t n_of, n_ml, n_ll;
      fse_cstate_advance(&so, &st->of_ctable.sym_tt[oc & 63U], &b_of, &n_of);
      fse_cstate_advance(&sm, &st->ml_ctable.sym_tt[mc & 63U], &b_ml, &n_ml);
      fse_cstate_advance(&sl, &st->ll_ctable.sym_tt[lc & 63U], &b_ll, &n_ll);
      uint64_t st_bits = b_of | (b_ml << n_of) | (b_ll << (n_of + n_ml));
      uint32_t st_n = n_of + n_ml + n_ll;
      uint64_t extra = (seqs[i].lit_length & ((1ULL << ll_b) - 1ULL))
          | ((seqs[i].ml_base & ((1ULL << ml_b) - 1ULL)) << ll_b)
          | ((seqs[i].off_base & ((1ULL << of_b) - 1ULL)) << (ll_b + ml_b));
      bw.container |= (st_bits | (extra << st_n)) << bw.bit_pos;
      bw.bit_pos += st_n + extra_bits;
      zstd_bw_flush(&bw);
    } else {
      fse_cstate_encode(&so, &bw, oc);
      fse_cstate_encode(&sm, &bw, mc);
      fse_cstate_encode(&sl, &bw, lc);
      zstd_bw_flush(&bw);
      zstd_bw_add(&bw, seqs[i].lit_length, ll_b);
      zstd_bw_add(&bw, seqs[i].ml_base, ml_b);
      zstd_bw_flush(&bw);
      zstd_bw_add(&bw, seqs[i].off_base, of_b);
      zstd_bw_flush(&bw);
    }
  }
  fse_cstate_flush(&sm, &bw);
  fse_cstate_flush(&so, &bw);
  fse_cstate_flush(&sl, &bw);
  return zstd_bw_close(&bw);
}

size_t zstd_entropy_compress_block(
    ZstdCctxNative *ctx, const uint8_t *src, size_t block_size,
    uint8_t *dst, size_t dst_cap, ZstdStrategy strat) {
  ZstdSeqStore *ss = &ctx->store;
  size_t nb_seq = ss->seq_len;
  size_t lit_size = nb_seq ? ss->lit_len : block_size;
  size_t min_gain = (block_size >> 6) + 2;
  int suspect = (nb_seq == 0) || (lit_size / nb_seq >= 20);

  size_t op = zstd_compress_literals_section(ctx, nb_seq ? ss->lits : src,
                                            lit_size, dst, dst_cap, suspect);
  if (op == 0 || op >= block_size - min_gain) return 0;

  if (dst_cap - op < 4) return 0;
  if (nb_seq < 128) {
    dst[op++] = (uint8_t)nb_seq;
  } else if (nb_seq < 0x7F00) {
    dst[op++] = (uint8_t)((nb_seq >> 8) + 0x80U);
    dst[op++] = (uint8_t)nb_seq;
  } else {
    dst[op++] = 0xFF;
    zstd_write_le16(dst + op, (uint16_t)(nb_seq - 0x7F00U));
    op += 2;
  }

  if (nb_seq == 0) {
    ctx->next.ll_ctable = ctx->prev.ll_ctable;
    ctx->next.of_ctable = ctx->prev.of_ctable;
    ctx->next.ml_ctable = ctx->prev.ml_ctable;
    ctx->next.ll_repeat_valid = ctx->prev.ll_repeat_valid;
    ctx->next.of_repeat_valid = ctx->prev.of_repeat_valid;
    ctx->next.ml_repeat_valid = ctx->prev.ml_repeat_valid;
    return (op < block_size - min_gain) ? op : 0;
  }

  memset(ss->ll_count, 0, sizeof(ss->ll_count));
  memset(ss->of_count, 0, sizeof(ss->of_count));
  memset(ss->ml_count, 0, sizeof(ss->ml_count));
  for (size_t i = 0; i < nb_seq; i++) {
    uint8_t lc = zstd_ll_code(ss->seqs[i].lit_length);
    uint8_t oc = (uint8_t)zstd_highbit32(ss->seqs[i].off_base);
    uint8_t mc = zstd_ml_code(ss->seqs[i].ml_base);
    ss->lit_codes[i] = lc;
    ss->of_codes[i] = oc;
    ss->ml_codes[i] = mc;
    ss->ll_count[lc]++;
    ss->of_count[oc]++;
    ss->ml_count[mc]++;
  }

  uint32_t ll_max = ZSTD_MAX_LL, ll_most = 0;
  while (ll_max > 0 && ss->ll_count[ll_max] == 0) ll_max--;
  for (uint32_t s = 0; s <= ll_max; s++) if (ss->ll_count[s] > ll_most) ll_most = ss->ll_count[s];

  uint32_t of_max = ZSTD_MAX_OFF, of_most = 0;
  while (of_max > 0 && ss->of_count[of_max] == 0) of_max--;
  for (uint32_t s = 0; s <= of_max; s++) if (ss->of_count[s] > of_most) of_most = ss->of_count[s];

  uint32_t ml_max = ZSTD_MAX_ML, ml_most = 0;
  while (ml_max > 0 && ss->ml_count[ml_max] == 0) ml_max--;
  for (uint32_t s = 0; s <= ml_max; s++) if (ss->ml_count[s] > ml_most) ml_most = ss->ml_count[s];

  size_t seq_hdr_pos = op++;
  size_t w_ll = 0, w_of = 0, w_ml = 0;
  uint32_t ll_type = build_seq_ctable_kind(
      dst + op, dst_cap - op, &w_ll, &ctx->next.ll_ctable, &ctx->next.ll_repeat_valid,
      &ctx->prev.ll_ctable, ctx->prev.ll_repeat_valid,
      ss->ll_count, ll_max, ll_most, nb_seq, predef_ctable(0), LL_DEFAULT_NORM, ZSTD_MAX_LL, LL_DEFAULT_NORM_LOG, ZSTD_LL_FSE_LOG,
      ss->lit_codes[nb_seq - 1], strat);
  if (w_ll == (size_t)-1) return 0;
  op += w_ll;

  uint32_t of_type = build_seq_ctable_kind(
      dst + op, dst_cap - op, &w_of, &ctx->next.of_ctable, &ctx->next.of_repeat_valid,
      &ctx->prev.of_ctable, ctx->prev.of_repeat_valid,
      ss->of_count, of_max, of_most, nb_seq, predef_ctable(1), OF_DEFAULT_NORM, ZSTD_DEFAULT_MAX_OFF, OF_DEFAULT_NORM_LOG, ZSTD_OFF_FSE_LOG,
      ss->of_codes[nb_seq - 1], strat);
  if (w_of == (size_t)-1) return 0;
  op += w_of;

  uint32_t ml_type = build_seq_ctable_kind(
      dst + op, dst_cap - op, &w_ml, &ctx->next.ml_ctable, &ctx->next.ml_repeat_valid,
      &ctx->prev.ml_ctable, ctx->prev.ml_repeat_valid,
      ss->ml_count, ml_max, ml_most, nb_seq, predef_ctable(2), ML_DEFAULT_NORM, ZSTD_MAX_ML, ML_DEFAULT_NORM_LOG, ZSTD_ML_FSE_LOG,
      ss->ml_codes[nb_seq - 1], strat);
  if (w_ml == (size_t)-1) return 0;
  op += w_ml;

  dst[seq_hdr_pos] = (uint8_t)((ll_type << 6) | (of_type << 4) | (ml_type << 2));
  size_t bs_sz = zstd_encode_seq_bitstream(dst + op, dst_cap - op, &ctx->next, ss);
  if (bs_sz == 0) return 0;
  op += bs_sz;

  if (op >= block_size - min_gain) return 0;
  return op;
}

/* ========================================================================= */
/* FSE & Huffman Decompression                                               */
/* ========================================================================= */

int zstd_fse_read_ncount(
    const uint8_t *src, size_t src_len, int16_t *norm, uint32_t *max_sym, uint32_t *table_log) {
  if (src_len == 0) return ZSTD_ERR_CORRUPT_DATA;
  const uint8_t *ip = src;
  const uint8_t *iend = src + src_len;
  uint32_t bs = (uint32_t)ip[0];
  if (src_len >= 4) bs = zstd_read_le32(ip);
  else {
    bs = 0;
    for (size_t k = 0; k < src_len; k++) bs |= ((uint32_t)ip[k]) << (k * 8U);
  }
  uint32_t tlog = (bs & 0x0FU) + 5U;
  if (tlog > 9U) return ZSTD_ERR_CORRUPT_DATA;
  *table_log = tlog;
  int32_t remaining = (1 << tlog) + 1;
  int32_t threshold = 1 << tlog;
  int32_t nb_bits = (int32_t)tlog + 1;
  int bit_count = 4;
  bs >>= 4;

  uint32_t charnum = 0;
  int prev0 = 0;
  uint32_t max_sv = *max_sym;

  while (remaining > 1 && charnum <= max_sv) {
    if (prev0) {
      uint32_t n0 = charnum;
      while ((bs & 0xFFFFU) == 0xFFFFU) {
        n0 += 24;
        if (n0 > max_sv) return ZSTD_ERR_CORRUPT_DATA;
        if (ip + 5 < iend) {
          ip += 2;
          bs = zstd_read_le32(ip) >> bit_count;
        } else {
          bs >>= 16;
          bit_count += 16;
          break;
        }
      }
      while ((bs & 3U) == 3U) {
        n0 += 3;
        if (n0 > max_sv) return ZSTD_ERR_CORRUPT_DATA;
        bs >>= 2;
        bit_count += 2;
      }
      n0 += bs & 3U;
      bit_count += 2;
      if (n0 > max_sv) return ZSTD_ERR_CORRUPT_DATA;
      if ((size_t)bit_count > (size_t)(iend - ip) * 8U) return ZSTD_ERR_CORRUPT_DATA;
      while (charnum < n0) norm[charnum++] = 0;
      ip += bit_count >> 3;
      bit_count &= 7;
      if (ip + 4 <= iend) {
        bs = zstd_read_le32(ip) >> bit_count;
      } else {
        bs = 0;
        for (size_t k = 0; ip + k < iend; k++) bs |= ((uint32_t)ip[k]) << (k * 8U);
        bs >>= bit_count;
      }
    }
    int32_t max_v = (2 * threshold - 1) - remaining;
    int32_t count;
    if (((int32_t)bs & (threshold - 1)) < max_v) {
      count = (int32_t)bs & (threshold - 1);
      bit_count += nb_bits - 1;
    } else {
      count = (int32_t)bs & (2 * threshold - 1);
      if (count >= threshold) count -= max_v;
      bit_count += nb_bits;
    }
    count--;
    remaining -= (count < 0 ? -count : count);
    norm[charnum++] = (int16_t)count;
    prev0 = (count == 0);
    while (remaining < threshold) {
      nb_bits--;
      threshold >>= 1;
    }
    if (ip + (bit_count >> 3) > iend) return ZSTD_ERR_CORRUPT_DATA;
    ip += bit_count >> 3;
    bit_count &= 7;
    if (ip + 4 <= iend) {
      bs = zstd_read_le32(ip) >> bit_count;
    } else {
      bs = 0;
      for (size_t k = 0; ip + k < iend; k++) bs |= ((uint32_t)ip[k]) << (k * 8U);
      bs >>= bit_count;
    }
  }
  if (remaining != 1) return ZSTD_ERR_CORRUPT_DATA;
  *max_sym = charnum - 1U;
  for (uint32_t c = charnum; c <= max_sv; c++) norm[c] = 0;
  int consumed = (int)((ip - src) + ((bit_count + 7) >> 3));
  return (consumed <= (int)src_len) ? consumed : ZSTD_ERR_CORRUPT_DATA;
}

int zstd_fse_build_seq_dtable(
    ZstdFseSeqDTable *dt, const int16_t *norm, uint32_t max_sym, uint32_t tlog,
    int is_ll, int is_ml, int is_of) {
  uint32_t table_size = 1U << tlog;
  if (table_size > 512U) return ZSTD_ERR_CORRUPT_DATA;
  dt->table_log = tlog;
  uint32_t high = table_size - 1U;
  uint32_t sym_next[64];

  for (uint32_t s = 0; s <= max_sym; s++) {
    if (norm[s] == -1) {
      dt->entries[high].base_val = s;
      high--;
      sym_next[s] = 1U;
    } else {
      sym_next[s] = (uint32_t)norm[s];
    }
  }

  uint32_t pos = 0;
  uint32_t step = (table_size >> 1) + (table_size >> 3) + 3U;
  uint32_t mask = table_size - 1U;
  for (uint32_t s = 0; s <= max_sym; s++) {
    int16_t n = norm[s];
    for (int32_t i = 0; i < n; i++) {
      dt->entries[pos].base_val = s;
      pos = (pos + step) & mask;
      while (pos > high) pos = (pos + step) & mask;
    }
  }
  if (pos != 0) return ZSTD_ERR_CORRUPT_DATA;

  for (uint32_t u = 0; u < table_size; u++) {
    uint32_t sym = dt->entries[u].base_val;
    uint32_t next_s = sym_next[sym]++;
    uint32_t nbits = tlog - zstd_highbit32(next_s);
    dt->entries[u].nb_bits = (uint8_t)nbits;
    dt->entries[u].next_state = (uint16_t)((next_s << nbits) - table_size);
    if (is_ll) {
      if (sym > ZSTD_MAX_LL) return ZSTD_ERR_CORRUPT_DATA;
      dt->entries[u].nb_add_bits = LL_BITS[sym];
      dt->entries[u].base_val = LL_BASE[sym];
    } else if (is_ml) {
      if (sym > ZSTD_MAX_ML) return ZSTD_ERR_CORRUPT_DATA;
      dt->entries[u].nb_add_bits = ML_BITS[sym];
      dt->entries[u].base_val = ML_BASE[sym];
    } else if (is_of) {
      if (sym > ZSTD_MAX_OFF) return ZSTD_ERR_CORRUPT_DATA;
      dt->entries[u].nb_add_bits = (uint8_t)sym;
      dt->entries[u].base_val = 1U << sym;
    }
  }
  return 0;
}

int zstd_fse_build_rle_seq_dtable(ZstdFseSeqDTable *dt, uint8_t sym, int is_ll, int is_ml, int is_of) {
  dt->table_log = 0;
  dt->entries[0].next_state = 0;
  dt->entries[0].nb_bits = 0;
  if (is_ll) {
    if (sym > ZSTD_MAX_LL) return ZSTD_ERR_CORRUPT_DATA;
    dt->entries[0].nb_add_bits = LL_BITS[sym];
    dt->entries[0].base_val = LL_BASE[sym];
  } else if (is_ml) {
    if (sym > ZSTD_MAX_ML) return ZSTD_ERR_CORRUPT_DATA;
    dt->entries[0].nb_add_bits = ML_BITS[sym];
    dt->entries[0].base_val = ML_BASE[sym];
  } else if (is_of) {
    if (sym > ZSTD_MAX_OFF) return ZSTD_ERR_CORRUPT_DATA;
    dt->entries[0].nb_add_bits = sym;
    dt->entries[0].base_val = 1U << sym;
  }
  return 0;
}

static const ZstdFseSeqDTable *predef_seq_dtable(int kind) {
  static ZstdFseSeqDTable tbl[3];
  static ZstdAtomic init_state = 0;
  if (ZSTD_UNLIKELY(zstd_begin_once(&init_state))) {
    zstd_fse_build_seq_dtable(&tbl[0], LL_DEFAULT_NORM, ZSTD_MAX_LL, LL_DEFAULT_NORM_LOG, 1, 0, 0);
    zstd_fse_build_seq_dtable(&tbl[1], OF_DEFAULT_NORM, ZSTD_DEFAULT_MAX_OFF, OF_DEFAULT_NORM_LOG, 0, 0, 1);
    zstd_fse_build_seq_dtable(&tbl[2], ML_DEFAULT_NORM, ZSTD_MAX_ML, ML_DEFAULT_NORM_LOG, 0, 1, 0);
    zstd_publish(&init_state, 2);
  }
  return &tbl[kind];
}

/* FSE decode weights for Huffman table header */
typedef struct {
  uint16_t new_state;
  uint8_t symbol;
  uint8_t nb_bits;
} ZstdFseWEntry;

static int fse_decode_weights(const uint8_t *src, size_t src_len, uint8_t weights[256], size_t *count_out) {
  int16_t norm[16];
  uint32_t max_sym = 15;
  uint32_t tlog = 0;
  int hdr = zstd_fse_read_ncount(src, src_len, norm, &max_sym, &tlog);
  if (hdr < 0 || tlog > 6U || max_sym > 12U) return ZSTD_ERR_CORRUPT_DATA;

  uint32_t table_size = 1U << tlog;
  ZstdFseWEntry dt[64];
  uint32_t high = table_size - 1U;
  uint32_t sym_next[16];
  for (uint32_t s = 0; s <= max_sym; s++) {
    if (norm[s] == -1) {
      dt[high--].symbol = (uint8_t)s;
      sym_next[s] = 1;
    } else {
      sym_next[s] = (uint32_t)norm[s];
    }
  }
  uint32_t pos = 0;
  uint32_t step = (table_size >> 1) + (table_size >> 3) + 3U;
  uint32_t mask = table_size - 1U;
  for (uint32_t s = 0; s <= max_sym; s++) {
    for (int16_t i = 0; i < norm[s]; i++) {
      dt[pos].symbol = (uint8_t)s;
      pos = (pos + step) & mask;
      while (pos > high) pos = (pos + step) & mask;
    }
  }
  if (pos != 0) return ZSTD_ERR_CORRUPT_DATA;
  for (uint32_t u = 0; u < table_size; u++) {
    uint8_t sym = dt[u].symbol;
    uint32_t next_s = sym_next[sym]++;
    uint32_t nb = tlog - zstd_highbit32(next_s);
    dt[u].nb_bits = (uint8_t)nb;
    dt[u].new_state = (uint16_t)((next_s << nb) - table_size);
  }

  ZstdBitReader br;
  if (!zstd_br_init(&br, src + hdr, src_len - (size_t)hdr)) return ZSTD_ERR_CORRUPT_DATA;
  uint32_t st1 = (uint32_t)zstd_br_read_bits(&br, tlog);
  uint32_t st2 = (uint32_t)zstd_br_read_bits(&br, tlog);
  if (zstd_br_reload(&br) == BR_OVERFLOW) return ZSTD_ERR_CORRUPT_DATA;

  size_t op = 0;
  for (;;) {
    ZstdFseWEntry e1 = dt[st1 & 63U];
    if (op < 255) weights[op++] = e1.symbol;
    else return ZSTD_ERR_CORRUPT_DATA;
    st1 = e1.new_state + (uint32_t)zstd_br_read_bits(&br, e1.nb_bits);
    if (zstd_br_reload(&br) == BR_OVERFLOW) {
      if (op < 255) weights[op++] = dt[st2 & 63U].symbol;
      break;
    }
    ZstdFseWEntry e2 = dt[st2 & 63U];
    if (op < 255) weights[op++] = e2.symbol;
    else return ZSTD_ERR_CORRUPT_DATA;
    st2 = e2.new_state + (uint32_t)zstd_br_read_bits(&br, e2.nb_bits);
    if (zstd_br_reload(&br) == BR_OVERFLOW) {
      if (op < 255) weights[op++] = dt[st1 & 63U].symbol;
      break;
    }
  }
  *count_out = op;
  return 0;
}

static int huf_build_dtable(ZstdHufDTable *hdt, const uint8_t *src, size_t src_len, size_t *hdr_used) {
  if (src_len == 0) return ZSTD_ERR_CORRUPT_DATA;
  uint8_t h_byte = src[0];
  uint8_t weights[256];
  memset(weights, 0, sizeof(weights));
  size_t count = 0;
  if (h_byte >= 128U) {
    count = (size_t)(h_byte - 127U);
    size_t packed = (count + 1U) / 2U;
    if (1 + packed > src_len) return ZSTD_ERR_CORRUPT_DATA;
    for (size_t i = 0; i < packed; i++) {
      weights[2 * i] = src[1 + i] >> 4;
      weights[2 * i + 1] = src[1 + i] & 0x0FU;
    }
    *hdr_used = 1 + packed;
  } else {
    size_t fse_sz = h_byte;
    if (1 + fse_sz > src_len) return ZSTD_ERR_CORRUPT_DATA;
    if (fse_decode_weights(src + 1, fse_sz, weights, &count) < 0) return ZSTD_ERR_CORRUPT_DATA;
    *hdr_used = 1 + fse_sz;
  }

  uint32_t rank_cnt[13] = {0};
  uint32_t total = 0;
  for (size_t i = 0; i < count; i++) {
    if (weights[i] > 11U) return ZSTD_ERR_CORRUPT_DATA;
    rank_cnt[weights[i]]++;
    total += (1U << weights[i]) >> 1;
  }
  if (total == 0) return ZSTD_ERR_CORRUPT_DATA;
  uint32_t tlog = zstd_highbit32(total) + 1U;
  if (tlog > 11U) return ZSTD_ERR_CORRUPT_DATA;
  uint32_t rest = (1U << tlog) - total;
  if (rest == 0 || (rest & (rest - 1U)) != 0) return ZSTD_ERR_CORRUPT_DATA;
  uint8_t last_w = (uint8_t)(zstd_highbit32(rest) + 1U);
  weights[count] = last_w;
  rank_cnt[last_w]++;
  if (rank_cnt[1] < 2U || (rank_cnt[1] & 1U) != 0) return ZSTD_ERR_CORRUPT_DATA;

  uint32_t next_pos[13];
  uint32_t pos = 0;
  for (int i = 0; i <= 12; i++) {
    next_pos[i] = pos;
    pos += rank_cnt[i];
  }
  uint8_t sorted[256];
  for (size_t s = 0; s <= count; s++) {
    sorted[next_pos[weights[s]]++] = (uint8_t)s;
  }

  uint32_t spread = 11U - tlog;
  uint32_t start = 0;
  uint32_t first = rank_cnt[0];
  for (uint32_t w = 1; w <= tlog; w++) {
    uint32_t cnt = rank_cnt[w];
    uint8_t nbits = (uint8_t)(tlog + 1U - w);
    uint32_t run_len = 1U << ((w - 1U) + spread);
    for (uint32_t k = 0; k < cnt; k++) {
      uint8_t sym = sorted[first + k];
      for (uint32_t r = 0; r < run_len; r++) {
        hdt->entries[start + r].symbol = sym;
        hdt->entries[start + r].nb_bits = nbits;
      }
      start += run_len;
    }
    first += cnt;
  }
  hdt->table_log = tlog;
  hdt->valid = 1;
  return 0;
}

static int huf_decompress_1x_stream(
    uint8_t *dst, size_t dst_len, const uint8_t *src, size_t src_len,
    const ZstdHufDTable *hdt) {
  if (dst_len == 0) return src_len == 0 ? 0 : ZSTD_ERR_CORRUPT_DATA;
  ZstdBitReader br;
  if (!zstd_br_init(&br, src, src_len)) return ZSTD_ERR_CORRUPT_DATA;
  const ZstdHufDEntry *entries = hdt->entries;
  const uint32_t shift = 64U - 11U;
  uint8_t *op = dst;
  uint8_t *oend = dst + dst_len;

  while (op + 4 <= oend && zstd_br_reload(&br) == BR_UNFINISHED) {
    for (int k = 0; k < 4; k++) {
      uint32_t idx = (uint32_t)((br.container << (br.bits_consumed & 63U)) >> shift);
      ZstdHufDEntry e = entries[idx];
      *op++ = e.symbol;
      br.bits_consumed += e.nb_bits;
    }
  }
  while (op < oend) {
    ZstdBrStatus st = zstd_br_reload(&br);
    if (st == BR_OVERFLOW || st == BR_COMPLETED || br.bits_consumed >= 64U) return ZSTD_ERR_CORRUPT_DATA;
    uint32_t idx = (uint32_t)((br.container << br.bits_consumed) >> shift);
    ZstdHufDEntry e = entries[idx];
    *op++ = e.symbol;
    br.bits_consumed += e.nb_bits;
    if (br.bits_consumed > 64U) return ZSTD_ERR_CORRUPT_DATA;
  }
  if (zstd_br_reload(&br) != BR_COMPLETED && !(br.ptr == br.start && br.bits_consumed == 64U)) {
    if (zstd_br_reload(&br) != BR_COMPLETED) return ZSTD_ERR_CORRUPT_DATA;
  }
  return 0;
}

static int huf_decompress_4x_stream(
    uint8_t *dst, size_t dst_len, const uint8_t *src, size_t src_len,
    const ZstdHufDTable *hdt) {
  if (src_len < 10) return ZSTD_ERR_CORRUPT_DATA;
  uint16_t s1 = zstd_read_le16(src);
  uint16_t s2 = zstd_read_le16(src + 2);
  uint16_t s3 = zstd_read_le16(src + 4);
  if ((size_t)s1 + s2 + s3 + 6 >= src_len) return ZSTD_ERR_CORRUPT_DATA;
  size_t s4 = src_len - 6 - s1 - s2 - s3;

  size_t seg = (dst_len + 3U) / 4U;
  if (seg * 3U > dst_len) return ZSTD_ERR_CORRUPT_DATA;
  size_t l1 = seg, l2 = seg, l3 = seg, l4 = dst_len - 3U * seg;

  ZstdBitReader b1, b2, b3, b4;
  const uint8_t *p1 = src + 6;
  const uint8_t *p2 = p1 + s1;
  const uint8_t *p3 = p2 + s2;
  const uint8_t *p4 = p3 + s3;
  if (!zstd_br_init(&b1, p1, s1) || !zstd_br_init(&b2, p2, s2) ||
      !zstd_br_init(&b3, p3, s3) || !zstd_br_init(&b4, p4, s4)) {
    return ZSTD_ERR_CORRUPT_DATA;
  }

  const ZstdHufDEntry *entries = hdt->entries;
  const uint32_t shift = 64U - 11U;
  uint8_t *o1 = dst;
  uint8_t *o2 = dst + l1;
  uint8_t *o3 = dst + l1 + l2;
  uint8_t *o4 = dst + l1 + l2 + l3;
  uint8_t *o4_end = dst + dst_len;

  /* Decode 4 streams in lockstep in local CPU registers while >= 8 bytes remain ahead of start */
  uint64_t c1 = b1.container, c2 = b2.container, c3 = b3.container, c4 = b4.container;
  uint32_t bc1 = b1.bits_consumed, bc2 = b2.bits_consumed, bc3 = b3.bits_consumed, bc4 = b4.bits_consumed;
  const uint8_t *bp1 = b1.ptr, *bp2 = b2.ptr, *bp3 = b3.ptr, *bp4 = b4.ptr;
  while (o4 + 4 <= o4_end &&
         bp1 >= p1 + 8 && bp2 >= p2 + 8 && bp3 >= p3 + 8 && bp4 >= p4 + 8) {
    ZstdHufDEntry e1, e2, e3, e4;
    for (int k = 0; k < 4; k++) {
      e1 = entries[(uint32_t)((c1 << (bc1 & 63U)) >> shift)];
      e2 = entries[(uint32_t)((c2 << (bc2 & 63U)) >> shift)];
      e3 = entries[(uint32_t)((c3 << (bc3 & 63U)) >> shift)];
      e4 = entries[(uint32_t)((c4 << (bc4 & 63U)) >> shift)];
      *o1++ = e1.symbol; bc1 += e1.nb_bits;
      *o2++ = e2.symbol; bc2 += e2.nb_bits;
      *o3++ = e3.symbol; bc3 += e3.nb_bits;
      *o4++ = e4.symbol; bc4 += e4.nb_bits;
    }
    bp1 -= bc1 >> 3; c1 = zstd_read_le64(bp1); bc1 &= 7U;
    bp2 -= bc2 >> 3; c2 = zstd_read_le64(bp2); bc2 &= 7U;
    bp3 -= bc3 >> 3; c3 = zstd_read_le64(bp3); bc3 &= 7U;
    bp4 -= bc4 >> 3; c4 = zstd_read_le64(bp4); bc4 &= 7U;
  }
  b1.container = c1; b1.bits_consumed = bc1; b1.ptr = bp1;
  b2.container = c2; b2.bits_consumed = bc2; b2.ptr = bp2;
  b3.container = c3; b3.bits_consumed = bc3; b3.ptr = bp3;
  b4.container = c4; b4.bits_consumed = bc4; b4.ptr = bp4;
  /* Finish remaining tails per stream */
  uint8_t *ptrs[4] = { o1, o2, o3, o4 };
  uint8_t *ends[4] = { dst + l1, dst + l1 + l2, dst + l1 + l2 + l3, o4_end };
  ZstdBitReader *brs[4] = { &b1, &b2, &b3, &b4 };
  for (int i = 0; i < 4; i++) {
    while (ptrs[i] < ends[i]) {
      ZstdBrStatus st = zstd_br_reload(brs[i]);
      if (st == BR_OVERFLOW || st == BR_COMPLETED || brs[i]->bits_consumed >= 64U) return ZSTD_ERR_CORRUPT_DATA;
      uint32_t idx = (uint32_t)((brs[i]->container << brs[i]->bits_consumed) >> shift);
      ZstdHufDEntry e = entries[idx];
      *ptrs[i]++ = e.symbol;
      brs[i]->bits_consumed += e.nb_bits;
      if (brs[i]->bits_consumed > 64U) return ZSTD_ERR_CORRUPT_DATA;
    }
    if (zstd_br_reload(brs[i]) != BR_COMPLETED) return ZSTD_ERR_CORRUPT_DATA;
  }
  return 0;
}

int zstd_huf_decompress_section(
    const uint8_t *src, size_t src_len, ZstdHufDTable *huf_dt,
    uint8_t *lit_buf, size_t lit_cap, const uint8_t **lit_ptr_out,
    size_t *lit_len_out) {
  if (src_len == 0) return ZSTD_ERR_CORRUPT_DATA;
  uint8_t lhb = src[0];
  uint32_t type = lhb & 3U;
  uint32_t size_fmt = (lhb >> 2) & 3U;

  if (type == ZSTD_ENC_BASIC || type == ZSTD_ENC_RLE) {
    size_t hdr_sz = 1;
    size_t lit_sz = 0;
    if (size_fmt == 0 || size_fmt == 2) {
      lit_sz = lhb >> 3;
    } else if (size_fmt == 1) {
      if (src_len < 2) return ZSTD_ERR_CORRUPT_DATA;
      hdr_sz = 2;
      lit_sz = zstd_read_le16(src) >> 4;
    } else {
      if (src_len < 3) return ZSTD_ERR_CORRUPT_DATA;
      hdr_sz = 3;
      lit_sz = zstd_read_le24(src) >> 4;
    }
    if (lit_sz > lit_cap) return ZSTD_ERR_CORRUPT_DATA;
    if (type == ZSTD_ENC_BASIC) {
      if (hdr_sz + lit_sz > src_len) return ZSTD_ERR_CORRUPT_DATA;
      *lit_ptr_out = src + hdr_sz;
      *lit_len_out = lit_sz;
      return (int)(hdr_sz + lit_sz);
    } else {
      if (hdr_sz + 1 > src_len) return ZSTD_ERR_CORRUPT_DATA;
      memset(lit_buf, src[hdr_sz], lit_sz);
      *lit_ptr_out = lit_buf;
      *lit_len_out = lit_sz;
      return (int)(hdr_sz + 1);
    }
  }

  /* Compressed or Repeat literals */
  size_t hdr_sz, regen_sz, comp_sz;
  int streams_4 = (size_fmt != 0);
  if (size_fmt == 0 || size_fmt == 1) {
    if (src_len < 3) return ZSTD_ERR_CORRUPT_DATA;
    hdr_sz = 3;
    uint32_t v = zstd_read_le24(src);
    regen_sz = (v >> 4) & 0x3FFU;
    comp_sz = (v >> 14) & 0x3FFU;
  } else if (size_fmt == 2) {
    if (src_len < 4) return ZSTD_ERR_CORRUPT_DATA;
    hdr_sz = 4;
    uint32_t v = zstd_read_le32(src);
    regen_sz = (v >> 4) & 0x3FFFU;
    comp_sz = v >> 18;
  } else {
    if (src_len < 5) return ZSTD_ERR_CORRUPT_DATA;
    hdr_sz = 5;
    uint32_t v = zstd_read_le32(src);
    regen_sz = (v >> 4) & 0x3FFFFU;
    comp_sz = (v >> 22) | ((size_t)src[4] << 10);
  }
  if (regen_sz > lit_cap || hdr_sz + comp_sz > src_len) return ZSTD_ERR_CORRUPT_DATA;

  const uint8_t *payload = src + hdr_sz;
  size_t payload_len = comp_sz;
  if (type == ZSTD_ENC_COMPRESSED) {
    size_t huf_hdr_sz = 0;
    int err = huf_build_dtable(huf_dt, payload, payload_len, &huf_hdr_sz);
    if (err < 0) return err;
    payload += huf_hdr_sz;
    payload_len -= huf_hdr_sz;
  } else {
    if (!huf_dt->valid) return ZSTD_ERR_CORRUPT_DATA;
  }

  int r = streams_4
      ? huf_decompress_4x_stream(lit_buf, regen_sz, payload, payload_len, huf_dt)
      : huf_decompress_1x_stream(lit_buf, regen_sz, payload, payload_len, huf_dt);
  if (r < 0) return r;
  *lit_ptr_out = lit_buf;
  *lit_len_out = regen_sz;
  return (int)(hdr_sz + comp_sz);
}

static inline void zstd_wild_copy16(uint8_t *dst, const uint8_t *src, size_t len) {
  size_t i = 0;
  for (; i + 16 <= len; i += 16) {
#if defined(__aarch64__)
    vst1q_u8(dst + i, vld1q_u8(src + i));
#elif defined(ZSTD_X64)
    _mm_storeu_si128((__m128i *)(dst + i), _mm_loadu_si128((const __m128i *)(src + i)));
#else
    memcpy(dst + i, src + i, 16);
#endif
  }
  for (; i < len; i++) dst[i] = src[i];
}

static inline void zstd_copy_overlap(uint8_t *dst_op, size_t offset, size_t ml) {
  if (offset == 1U) {
    memset(dst_op, dst_op[-1], ml);
    return;
  }
  size_t unit = offset;
  while (unit < 16U) unit <<= 1;
  size_t first = unit < ml ? unit : ml;
  for (size_t k = 0; k < first; k++) {
    dst_op[k] = dst_op[k - offset];
  }
  size_t done = first;
  while (done < ml) {
    size_t step = done < (ml - done) ? done : (ml - done);
    zstd_wild_copy16(dst_op + done, dst_op, step);
    done += step;
  }
}

int32_t zstd_decompress_sequences(
    const uint8_t *src, size_t src_len,
    const uint8_t *lits, size_t lits_len,
    ZstdDctxNative *dctx,
    uint8_t *dst, size_t dst_cap, size_t out_pos, size_t window_limit,
    const uint8_t *history_base, size_t *out_written) {
  if (src_len == 0) return ZSTD_ERR_CORRUPT_DATA;
  size_t pos = 0;
  size_t nb_seq = src[pos++];
  if (nb_seq > 127) {
    if (nb_seq < 255) {
      if (pos >= src_len) return ZSTD_ERR_CORRUPT_DATA;
      nb_seq = ((nb_seq - 128U) << 8) + src[pos++];
    } else {
      if (pos + 2 > src_len) return ZSTD_ERR_CORRUPT_DATA;
      nb_seq = (size_t)zstd_read_le16(src + pos) + 0x7F00U;
      pos += 2;
    }
  }

  size_t lit_pos = 0;
  size_t op = out_pos;
  if (nb_seq == 0) {
    if (pos != src_len) return ZSTD_ERR_CORRUPT_DATA;
    if (op + lits_len > dst_cap) return ZSTD_ERR_DST_TOO_SMALL;
    if (lits_len > 0) memcpy(dst + op, lits, lits_len);
    *out_written = (op - out_pos) + lits_len;
    return 0;
  }

  if (pos >= src_len) return ZSTD_ERR_CORRUPT_DATA;
  uint8_t mode = src[pos++];
  if ((mode & 3U) != 0U) return ZSTD_ERR_CORRUPT_DATA;
  uint32_t ll_mode = (mode >> 6) & 3U;
  uint32_t of_mode = (mode >> 4) & 3U;
  uint32_t ml_mode = (mode >> 2) & 3U;

  /* Decode table headers for LL, OF, ML */
  if (ll_mode == ZSTD_ENC_BASIC) {
    dctx->ll_dtable = *predef_seq_dtable(0);
  } else if (ll_mode == ZSTD_ENC_RLE) {
    if (pos >= src_len) return ZSTD_ERR_CORRUPT_DATA;
    if (zstd_fse_build_rle_seq_dtable(&dctx->ll_dtable, src[pos++], 1, 0, 0) < 0) return ZSTD_ERR_CORRUPT_DATA;
  } else if (ll_mode == ZSTD_ENC_COMPRESSED) {
    int16_t norm[64]; uint32_t mx = ZSTD_MAX_LL, tl = 0;
    int r = zstd_fse_read_ncount(src + pos, src_len - pos, norm, &mx, &tl);
    if (r < 0) return r;
    pos += (size_t)r;
    if (zstd_fse_build_seq_dtable(&dctx->ll_dtable, norm, mx, tl, 1, 0, 0) < 0) return ZSTD_ERR_CORRUPT_DATA;
  } else if (!dctx->fse_ready) return ZSTD_ERR_CORRUPT_DATA;

  if (of_mode == ZSTD_ENC_BASIC) {
    dctx->of_dtable = *predef_seq_dtable(1);
  } else if (of_mode == ZSTD_ENC_RLE) {
    if (pos >= src_len) return ZSTD_ERR_CORRUPT_DATA;
    if (zstd_fse_build_rle_seq_dtable(&dctx->of_dtable, src[pos++], 0, 0, 1) < 0) return ZSTD_ERR_CORRUPT_DATA;
  } else if (of_mode == ZSTD_ENC_COMPRESSED) {
    int16_t norm[64]; uint32_t mx = ZSTD_MAX_OFF, tl = 0;
    int r = zstd_fse_read_ncount(src + pos, src_len - pos, norm, &mx, &tl);
    if (r < 0) return r;
    if (tl > ZSTD_OFF_FSE_LOG) return ZSTD_ERR_CORRUPT_DATA;
    pos += (size_t)r;
    if (zstd_fse_build_seq_dtable(&dctx->of_dtable, norm, mx, tl, 0, 0, 1) < 0) return ZSTD_ERR_CORRUPT_DATA;
  } else if (!dctx->fse_ready) return ZSTD_ERR_CORRUPT_DATA;

  if (ml_mode == ZSTD_ENC_BASIC) {
    dctx->ml_dtable = *predef_seq_dtable(2);
  } else if (ml_mode == ZSTD_ENC_RLE) {
    if (pos >= src_len) return ZSTD_ERR_CORRUPT_DATA;
    if (zstd_fse_build_rle_seq_dtable(&dctx->ml_dtable, src[pos++], 0, 1, 0) < 0) return ZSTD_ERR_CORRUPT_DATA;
  } else if (ml_mode == ZSTD_ENC_COMPRESSED) {
    int16_t norm[64]; uint32_t mx = ZSTD_MAX_ML, tl = 0;
    int r = zstd_fse_read_ncount(src + pos, src_len - pos, norm, &mx, &tl);
    if (r < 0) return r;
    pos += (size_t)r;
    if (zstd_fse_build_seq_dtable(&dctx->ml_dtable, norm, mx, tl, 0, 1, 0) < 0) return ZSTD_ERR_CORRUPT_DATA;
  } else if (!dctx->fse_ready) return ZSTD_ERR_CORRUPT_DATA;
  dctx->fse_ready = 1;

  ZstdBitReader br;
  if (!zstd_br_init(&br, src + pos, src_len - pos)) return ZSTD_ERR_CORRUPT_DATA;
  uint32_t st_ll = (uint32_t)zstd_br_read_bits(&br, dctx->ll_dtable.table_log);
  uint32_t st_of = (uint32_t)zstd_br_read_bits(&br, dctx->of_dtable.table_log);
  uint32_t st_ml = (uint32_t)zstd_br_read_bits(&br, dctx->ml_dtable.table_log);
  if (zstd_br_reload(&br) == BR_OVERFLOW) return ZSTD_ERR_CORRUPT_DATA;

  uint32_t rep0 = dctx->rep[0], rep1 = dctx->rep[1], rep2 = dctx->rep[2];
  const ZstdFseDEntry *of_tbl = dctx->of_dtable.entries;
  const ZstdFseDEntry *ml_tbl = dctx->ml_dtable.entries;
  const ZstdFseDEntry *ll_tbl = dctx->ll_dtable.entries;

  size_t s = 0;
  /* Register-resident fast path while bit-reader stays safely ahead of stream start */
  while (s + 1 < nb_seq && br.ptr >= br.start + 16U && lit_pos <= lits_len) {
    ZstdFseDEntry e_of = of_tbl[st_of & 511U];
    ZstdFseDEntry e_ml = ml_tbl[st_ml & 511U];
    ZstdFseDEntry e_ll = ll_tbl[st_ll & 511U];

    uint32_t of_b = e_of.nb_add_bits;
    uint32_t ml_b = e_ml.nb_add_bits;
    uint32_t ll_b = e_ll.nb_add_bits;
    uint64_t cont = br.container;
    uint32_t bc = br.bits_consumed;
    uint32_t raw_off, ml, ll;

    if (ZSTD_LIKELY(of_b + ml_b + ll_b <= 32U)) {
      uint64_t bits32 = cont << bc;
      raw_off = e_of.base_val + (of_b ? (uint32_t)(bits32 >> (64U - of_b)) : 0U);
      bits32 <<= of_b;
      ml = e_ml.base_val + (ml_b ? (uint32_t)(bits32 >> (64U - ml_b)) : 0U);
      bits32 <<= ml_b;
      ll = e_ll.base_val + (ll_b ? (uint32_t)(bits32 >> (64U - ll_b)) : 0U);
      bc += of_b + ml_b + ll_b;
      br.ptr -= bc >> 3;
      cont = zstd_read_le64(br.ptr);
      bc &= 7U;
      st_ll = e_ll.next_state + (e_ll.nb_bits ? (uint32_t)((cont << bc) >> (64U - e_ll.nb_bits)) : 0U);
      bc += e_ll.nb_bits;
      st_ml = e_ml.next_state + (e_ml.nb_bits ? (uint32_t)((cont << bc) >> (64U - e_ml.nb_bits)) : 0U);
      bc += e_ml.nb_bits;
      st_of = e_of.next_state + (e_of.nb_bits ? (uint32_t)((cont << bc) >> (64U - e_of.nb_bits)) : 0U);
      bc += e_of.nb_bits;
      br.ptr -= bc >> 3;
      br.container = zstd_read_le64(br.ptr);
      br.bits_consumed = bc & 7U;
    } else {
      br.bits_consumed = bc;
      raw_off = e_of.base_val + (uint32_t)zstd_br_read_bits(&br, of_b);
      if (zstd_br_reload(&br) == BR_OVERFLOW) return ZSTD_ERR_CORRUPT_DATA;
      ml = e_ml.base_val + (uint32_t)zstd_br_read_bits(&br, ml_b);
      if (zstd_br_reload(&br) == BR_OVERFLOW) return ZSTD_ERR_CORRUPT_DATA;
      ll = e_ll.base_val + (uint32_t)zstd_br_read_bits(&br, ll_b);
      if (zstd_br_reload(&br) == BR_OVERFLOW) return ZSTD_ERR_CORRUPT_DATA;
      st_ll = e_ll.next_state + (uint32_t)zstd_br_read_bits(&br, e_ll.nb_bits);
      st_ml = e_ml.next_state + (uint32_t)zstd_br_read_bits(&br, e_ml.nb_bits);
      if (zstd_br_reload(&br) == BR_OVERFLOW) return ZSTD_ERR_CORRUPT_DATA;
      st_of = e_of.next_state + (uint32_t)zstd_br_read_bits(&br, e_of.nb_bits);
      if (zstd_br_reload(&br) == BR_OVERFLOW) return ZSTD_ERR_CORRUPT_DATA;
    }

    uint32_t offset;
    if (ZSTD_LIKELY(raw_off > 3U)) {
      offset = raw_off - 3U;
      rep2 = rep1; rep1 = rep0; rep0 = offset;
    } else {
      uint32_t rep_idx = raw_off - 1U + (ll == 0U ? 1U : 0U);
      offset = (rep_idx == 3U) ? (rep0 - 1U) : (rep_idx == 0U ? rep0 : (rep_idx == 1U ? rep1 : rep2));
      if (ZSTD_UNLIKELY(offset == 0U)) return ZSTD_ERR_CORRUPT_DATA;
      if (rep_idx > 0U) {
        if (rep_idx >= 2U) rep2 = rep1;
        rep1 = rep0; rep0 = offset;
      }
    }

    if (ZSTD_UNLIKELY(lit_pos + ll > lits_len)) return ZSTD_ERR_CORRUPT_DATA;
    if (ZSTD_UNLIKELY((uint64_t)op + (uint64_t)ll + (uint64_t)ml > (uint64_t)dst_cap)) return ZSTD_ERR_DST_TOO_SMALL;
    if (ll > 0) {
      if (ll <= 16 && op + 16U <= dst_cap && lit_pos + 16 <= lits_len) {
#if defined(__aarch64__)
        vst1q_u8(dst + op, vld1q_u8(lits + lit_pos));
#elif defined(ZSTD_X64)
        _mm_storeu_si128((__m128i *)(dst + op), _mm_loadu_si128((const __m128i *)(lits + lit_pos)));
#else
        memcpy(dst + op, lits + lit_pos, ll);
#endif
      } else {
        zstd_wild_copy16(dst + op, lits + lit_pos, ll);
      }
      lit_pos += ll;
      op += ll;
    }

    size_t avail_hist = (size_t)((dst + op) - history_base);
    if (ZSTD_UNLIKELY(offset > avail_hist || offset > window_limit)) return ZSTD_ERR_CORRUPT_DATA;
    const uint8_t *match = (dst + op) - offset;
    if (ZSTD_LIKELY(offset >= 16)) {
      if (ml <= 16 && op + 16U <= dst_cap) {
#if defined(__aarch64__)
        vst1q_u8(dst + op, vld1q_u8(match));
#elif defined(ZSTD_X64)
        _mm_storeu_si128((__m128i *)(dst + op), _mm_loadu_si128((const __m128i *)match));
#else
        memcpy(dst + op, match, ml);
#endif
      } else if (offset >= ml) {
        zstd_wild_copy16(dst + op, match, ml);
      } else {
        size_t step = offset < ml ? offset : ml;
        zstd_wild_copy16(dst + op, match, step);
        size_t done = step;
        while (done < ml) {
          size_t dstep = done < (ml - done) ? done : (ml - done);
          zstd_wild_copy16(dst + op + done, dst + op, dstep);
          done += dstep;
        }
      }
    } else {
      zstd_copy_overlap(dst + op, offset, ml);
    }
    op += ml;
    s++;
  }

  for (; s < nb_seq; s++) {
    ZstdFseDEntry e_of = of_tbl[st_of & 511U];
    ZstdFseDEntry e_ml = ml_tbl[st_ml & 511U];
    ZstdFseDEntry e_ll = ll_tbl[st_ll & 511U];

    uint32_t of_bits = e_of.nb_add_bits;
    uint32_t ml_bits = e_ml.nb_add_bits;
    uint32_t ll_bits = e_ll.nb_add_bits;

    uint32_t raw_off = e_of.base_val + (uint32_t)zstd_br_read_bits(&br, of_bits);
    if (of_bits + ml_bits + ll_bits >= 24U) {
      if (zstd_br_reload(&br) == BR_OVERFLOW) return ZSTD_ERR_CORRUPT_DATA;
    }
    uint32_t ml = e_ml.base_val + (uint32_t)zstd_br_read_bits(&br, ml_bits);
    if (ml_bits + ll_bits >= 24U) {
      if (zstd_br_reload(&br) == BR_OVERFLOW) return ZSTD_ERR_CORRUPT_DATA;
    }
    uint32_t ll = e_ll.base_val + (uint32_t)zstd_br_read_bits(&br, ll_bits);

    /* Update FSE states for next sequence */
    if (s + 1 < nb_seq) {
      if (zstd_br_reload(&br) == BR_OVERFLOW) return ZSTD_ERR_CORRUPT_DATA;
      st_ll = e_ll.next_state + (uint32_t)zstd_br_read_bits(&br, e_ll.nb_bits);
      st_ml = e_ml.next_state + (uint32_t)zstd_br_read_bits(&br, e_ml.nb_bits);
      if (e_ll.nb_bits + e_ml.nb_bits + e_of.nb_bits > 24U) {
        if (zstd_br_reload(&br) == BR_OVERFLOW) return ZSTD_ERR_CORRUPT_DATA;
      }
      st_of = e_of.next_state + (uint32_t)zstd_br_read_bits(&br, e_of.nb_bits);
      if (zstd_br_reload(&br) == BR_OVERFLOW) return ZSTD_ERR_CORRUPT_DATA;
    } else {
      if (zstd_br_reload(&br) != BR_COMPLETED) return ZSTD_ERR_CORRUPT_DATA;
    }

    /* Resolve repeat offset per RFC 8878 §3.1.1.5 */
    uint32_t offset;
    if (raw_off > 3U) {
      offset = raw_off - 3U;
      rep2 = rep1; rep1 = rep0; rep0 = offset;
    } else {
      uint32_t rep_idx = raw_off - 1U + (ll == 0U ? 1U : 0U);
      offset = (rep_idx == 3U) ? (rep0 - 1U) : (rep_idx == 0U ? rep0 : (rep_idx == 1U ? rep1 : rep2));
      if (offset == 0U) return ZSTD_ERR_CORRUPT_DATA;
      if (rep_idx > 0U) {
        if (rep_idx >= 2U) rep2 = rep1;
        rep1 = rep0; rep0 = offset;
      }
    }

    /* Copy literals */
    if (lit_pos + ll > lits_len) return ZSTD_ERR_CORRUPT_DATA;
    if ((uint64_t)op + (uint64_t)ll + (uint64_t)ml > (uint64_t)dst_cap) return ZSTD_ERR_DST_TOO_SMALL;
    if (ll > 0) {
      if (ll >= 16) zstd_wild_copy16(dst + op, lits + lit_pos, ll);
      else memcpy(dst + op, lits + lit_pos, ll);
      lit_pos += ll;
      op += ll;
    }

    /* Validate offset against history */
    size_t avail_hist = (size_t)((dst + op) - history_base);
    if (offset > avail_hist || offset > window_limit) return ZSTD_ERR_CORRUPT_DATA;
    const uint8_t *match = (dst + op) - offset;
    if (offset >= 16 && offset >= ml) {
      zstd_wild_copy16(dst + op, match, ml);
      op += ml;
    } else if (offset >= 16) {
      size_t step = offset < ml ? offset : ml;
      zstd_wild_copy16(dst + op, match, step);
      size_t done = step;
      while (done < ml) {
        size_t dstep = done < (ml - done) ? done : (ml - done);
        zstd_wild_copy16(dst + op + done, dst + op, dstep);
        done += dstep;
      }
      op += ml;
    } else {
      zstd_copy_overlap(dst + op, offset, ml);
      op += ml;
    }
  }
  dctx->rep[0] = rep0; dctx->rep[1] = rep1; dctx->rep[2] = rep2;

  /* Remaining literals */
  size_t rem_lits = lits_len - lit_pos;
  if (op + rem_lits > dst_cap) return ZSTD_ERR_DST_TOO_SMALL;
  if (rem_lits > 0) {
    memcpy(dst + op, lits + lit_pos, rem_lits);
    op += rem_lits;
  }
  *out_written = op - out_pos;
  return 0;
}
