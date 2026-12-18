#include "zstd_internal.h"

#define ZSTD_HASH4_PRIME 2654435761U
#define ZSTD_HASH5_PRIME 889523592379ULL
#define ZSTD_HASH6_PRIME 227718039650203ULL
#define ZSTD_HASH8_PRIME 0xCF1BBCDCB7A56463ULL

static inline uint32_t hash_ptr(const uint8_t *p, uint32_t hbits, uint32_t mls) {
  if (mls <= 4U) {
    return (uint32_t)((zstd_read_le32(p) * ZSTD_HASH4_PRIME) >> (32U - hbits));
  } else if (mls == 5U) {
    return (uint32_t)(((zstd_read_le64(p) << 24) * ZSTD_HASH5_PRIME) >> (64U - hbits));
  } else if (mls == 6U) {
    return (uint32_t)(((zstd_read_le64(p) << 16) * ZSTD_HASH6_PRIME) >> (64U - hbits));
  } else {
    return (uint32_t)((zstd_read_le64(p) * ZSTD_HASH8_PRIME) >> (64U - hbits));
  }
}

static inline uint32_t hash_tag_row(const uint8_t *p, uint32_t hbits, uint32_t mls, uint8_t *tag_out) {
  uint64_t h;
  if (mls <= 4U) {
    h = (uint64_t)(zstd_read_le32(p) * ZSTD_HASH4_PRIME) << 32;
  } else if (mls == 5U) {
    h = (zstd_read_le64(p) << 24) * ZSTD_HASH5_PRIME;
  } else {
    h = (zstd_read_le64(p) << 16) * ZSTD_HASH6_PRIME;
  }
  uint32_t shifted = (uint32_t)(h >> (64U - (hbits + 8U)));
  *tag_out = (uint8_t)(shifted & 0xFFU);
  return shifted >> 8;
}

/* ========================================================================= */
/* SIMD Match-Length Extension                                               */
/* ========================================================================= */

static inline size_t count_tail(const uint8_t *p, const uint8_t *q,
                                const uint8_t *start, const uint8_t *end) {
  while ((size_t)(end - p) >= 8) {
    uint64_t diff = zstd_read_le64(p) ^ zstd_read_le64(q);
    if (diff) return (size_t)(p - start) + (zstd_ctz64(diff) >> 3);
    p += 8;
    q += 8;
  }
  while (p < end && *p == *q) { p++; q++; }
  return (size_t)(p - start);
}

#if defined(ZSTD_X64)
ZSTD_TARGET("avx512f,avx512bw,avx512vl")
static size_t count_match_avx512(const uint8_t *p, const uint8_t *q, const uint8_t *p_start, const uint8_t *end) {
  while ((size_t)(end - p) >= 64) {
    __m512i vp = _mm512_loadu_si512((const void *)p);
    __m512i vq = _mm512_loadu_si512((const void *)q);
    uint64_t eq = (uint64_t)_mm512_cmpeq_epi8_mask(vp, vq);
    uint64_t neq = ~eq;
    if (neq != 0ULL) {
      return (size_t)(p - p_start) + zstd_ctz64(neq);
    }
    p += 64;
    q += 64;
  }
  return count_tail(p, q, p_start, end);
}

ZSTD_TARGET("avx2")
static size_t count_match_avx2(const uint8_t *p, const uint8_t *q, const uint8_t *p_start, const uint8_t *end) {
  while ((size_t)(end - p) >= 32) {
    __m256i vp = _mm256_loadu_si256((const __m256i *)p);
    __m256i vq = _mm256_loadu_si256((const __m256i *)q);
    uint32_t eq = (uint32_t)_mm256_movemask_epi8(_mm256_cmpeq_epi8(vp, vq));
    uint32_t neq = ~eq;
    if (neq != 0U) {
      return (size_t)(p - p_start) + zstd_ctz32(neq);
    }
    p += 32;
    q += 32;
  }
  return count_tail(p, q, p_start, end);
}
#endif

static inline size_t zstd_count_match(const uint8_t *p, const uint8_t *q, const uint8_t *end) {
  const uint8_t *p_start = p;
  if (ZSTD_LIKELY(end - p >= 16)) {
    uint64_t diff0 = zstd_read_le64(p) ^ zstd_read_le64(q);
    if (diff0 != 0ULL) return zstd_ctz64(diff0) >> 3;
    p += 8; q += 8;
    uint64_t diff1 = zstd_read_le64(p) ^ zstd_read_le64(q);
    if (diff1 != 0ULL) return 8U + (zstd_ctz64(diff1) >> 3);
    p += 8; q += 8;
#if defined(__aarch64__)
    while (end - p >= 16) {
      uint8x16_t vp = vld1q_u8(p);
      uint8x16_t vq = vld1q_u8(q);
      uint8x16_t cmp = vceqq_u8(vp, vq);
      uint64_t mask = vget_lane_u64(vreinterpret_u64_u8(vshrn_n_u16(vreinterpretq_u16_u8(cmp), 4)), 0);
      uint64_t neq = ~mask;
      if (neq != 0ULL) {
        return (size_t)(p - p_start) + (zstd_ctz64(neq) >> 2);
      }
      p += 16; q += 16;
    }
#elif defined(ZSTD_X64)
    /* Short HTTP matches usually end within the next SSE2 vector. */
    if (end - p >= 16) {
      __m128i a = _mm_loadu_si128((const __m128i *)p);
      __m128i b = _mm_loadu_si128((const __m128i *)q);
      uint32_t neq = (uint32_t)_mm_movemask_epi8(_mm_cmpeq_epi8(a, b)) ^ 0xffffU;
      if (neq) return 16U + zstd_ctz32(neq);
      p += 16; q += 16;
      if (end - p >= 32) {
        int feats = zstd_cpu_features();
        if (end - p >= 64 && (feats & ZSTD_CPU_AVX512_BMI2))
          return count_match_avx512(p, q, p_start, end);
        if (feats & ZSTD_CPU_AVX2_BMI2)
          return count_match_avx2(p, q, p_start, end);
      }
    }
#endif
  }
  return count_tail(p, q, p_start, end);
}

static inline uint32_t row_match_tags_16(const uint8_t *tags, uint8_t tag, uint64_t *mask64_out) {
#if defined(__aarch64__)
  uint8x16_t hay = vld1q_u8(tags);
  uint8x16_t needle = vdupq_n_u8(tag);
  uint8x16_t cmp = vceqq_u8(hay, needle);
  /* 4 bits per lane in low 64-bit word (0xF for match, 0x0 for mismatch) */
  uint64_t m64 = vget_lane_u64(vreinterpret_u64_u8(vshrn_n_u16(vreinterpretq_u16_u8(cmp), 4)), 0);
  *mask64_out = m64 & 0x1111111111111111ULL;
  return *mask64_out != 0ULL;
#elif defined(ZSTD_X64)
  __m128i needle = _mm_set1_epi8((char)tag);
  __m128i hay = _mm_loadu_si128((const __m128i *)tags);
  uint32_t m16 = (uint32_t)_mm_movemask_epi8(_mm_cmpeq_epi8(hay, needle));
  *mask64_out = (uint64_t)m16;
  return m16 != 0U;
#else
  uint64_t m = 0;
  for (uint32_t k = 0; k < 16; k++) {
    if (tags[k] == tag) m |= (1ULL << k);
  }
  *mask64_out = m;
  return m != 0ULL;
#endif
}

/* ========================================================================= */
/* Strategy 1: Fast (levels -5..2)                                           */
/* ========================================================================= */

size_t zstd_match_fast(
    ZstdCctxNative *ctx, const uint8_t *base, size_t block_start,
    size_t block_end, size_t prefix_low, uint32_t hash_log, uint32_t min_match,
    uint32_t search_step, uint32_t virt_bias) {
  uint32_t *ht = ctx->hash_tbl;
  const uint8_t *iend = base + (block_end >= 8 ? block_end - 8 : 0);
  if (block_end < 8 || block_start + 8 > block_end) return block_end - block_start;

  uint32_t rep1 = ctx->prev.rep[0];
  uint32_t rep2 = ctx->prev.rep[1];
  uint32_t rep3 = ctx->prev.rep[2];
  size_t ip = block_start;
  size_t anchor = block_start;
  size_t win_max = (size_t)1U << ctx->window_log;
  if (ip == prefix_low) ip++;

  uint32_t h_mask = (1U << hash_log) - 1U;
  uint32_t step_shift = 7;

  while (ip < (size_t)(iend - base)) {
    uint32_t step = search_step + (uint32_t)((ip - anchor) >> step_shift);
    uint32_t h = hash_ptr(base + ip, hash_log, min_match) & h_mask;
    uint32_t virt = ht[h];
    uint32_t cur_virt = (uint32_t)ip + virt_bias;
    ht[h] = cur_virt;

    /* Check repeat offset 1 at ip + 1 */
    if (rep1 > 0 && ip + 1 >= prefix_low + rep1 && rep1 <= win_max) {
      size_t rpos = ip + 1 - rep1;
      if (zstd_read_le32(base + ip + 1) == zstd_read_le32(base + rpos)) {
        size_t mlen = 4 + zstd_count_match(base + ip + 5, base + rpos + 4, base + block_end);
        ip++;
        size_t lit_len = ip - anchor;
        zstd_store_seq(&ctx->store, base + anchor, lit_len, 1U, (uint32_t)(mlen - ZSTD_MIN_MATCH));
        ip += mlen;
        anchor = ip;
        if (ip <= (size_t)(iend - base)) {
          ht[hash_ptr(base + ip - 2, hash_log, min_match) & h_mask] = (uint32_t)(ip - 2) + virt_bias;
        }
        continue;
      }
    }

    /* Check hash match */
    if (virt >= virt_bias + (uint32_t)prefix_low) {
      size_t match_idx = (size_t)(virt - virt_bias);
      if (ip > match_idx && ip - match_idx <= win_max &&
          zstd_read_le32(base + ip) == zstd_read_le32(base + match_idx)) {
        size_t mlen = 4 + zstd_count_match(base + ip + 4, base + match_idx + 4, base + block_end);
        while (ip > anchor && match_idx > prefix_low && base[ip - 1] == base[match_idx - 1]) {
          ip--; match_idx--; mlen++;
        }
        uint32_t offset = (uint32_t)(ip - match_idx);
        rep3 = rep2;
        rep2 = rep1;
        rep1 = offset;
        size_t lit_len = ip - anchor;
        zstd_store_seq(&ctx->store, base + anchor, lit_len, offset + 3U, (uint32_t)(mlen - ZSTD_MIN_MATCH));
        ip += mlen;
        anchor = ip;
        if (ip <= (size_t)(iend - base)) {
          ht[hash_ptr(base + ip - 2, hash_log, min_match) & h_mask] = (uint32_t)(ip - 2) + virt_bias;
        }
        continue;
      }
    }

    ip += step;
  }

  ctx->next.rep[0] = rep1;
  ctx->next.rep[1] = rep2;
  ctx->next.rep[2] = rep3;
  return block_end - anchor;
}

/* ========================================================================= */
/* Strategy 2: Double Fast (levels 3..4, HTTP Default)                       */
/* ========================================================================= */

static inline uint32_t *dfast_slot(ZstdCctxNative *ctx, ZstdHashSlot *small, uint32_t index, unsigned short_table) {
  if (!small)
    return (short_table ? ctx->chain_tbl : ctx->hash_tbl) + index;
  uint32_t key = ((index + 1) << 1) | short_table;
  uint32_t i = (key * ZSTD_HASH4_PRIME) >> (32 - ZSTD_SMALL_LOG);
  while (small[i].key && small[i].key != key)
    i = (i + 1) & (ZSTD_SMALL_SLOTS - 1);
  ZstdHashSlot *slot = &small[i];
  if (!slot->key) {
    slot->key = key;
    ctx->small_used++;
  }
  return &slot->pos;
}

#if defined(_MSC_VER)
static __forceinline
#else
static inline __attribute__((always_inline))
#endif
size_t match_double(ZstdCctxNative *ctx, ZstdHashSlot *small, const uint8_t *base, size_t block_start,
    size_t block_end, size_t prefix_low, uint32_t hash_log, uint32_t chain_log,
    uint32_t min_match, uint32_t virt_bias) {
  if (block_end < 8 || block_start + 8 > block_end) return block_end - block_start;
  uint32_t hl_mask = (1U << hash_log) - 1U;
  uint32_t hs_mask = (1U << chain_log) - 1U;
  const size_t iend = block_end - 8;
  size_t win_max = (size_t)1U << ctx->window_log;

  uint32_t rep1 = ctx->prev.rep[0];
  uint32_t rep2 = ctx->prev.rep[1];
  uint32_t rep3 = ctx->prev.rep[2];
  size_t ip = block_start;
  size_t anchor = block_start;
  if (ip == prefix_low) ip++;

  while (ip < iend) {
    uint32_t hl = hash_ptr(base + ip, hash_log, 8) & hl_mask;
    uint32_t hs = hash_ptr(base + ip, chain_log, min_match) & hs_mask;
    uint32_t cur_virt = (uint32_t)ip + virt_bias;
    uint32_t *long_slot = dfast_slot(ctx, small, hl, 0);
    uint32_t vl = *long_slot;
    *long_slot = cur_virt;
    uint32_t *short_slot = dfast_slot(ctx, small, hs, 1);
    uint32_t vs = *short_slot;
    *short_slot = cur_virt;

    size_t step = 1U + ((ip - anchor) >> 7);

    size_t match_idx = 0;
    size_t mlen = 0;
    uint32_t off_base = 0;

    /* 1. Repeat offset 1 at ip + 1 */
    if (rep1 > 0 && ip + 1 >= prefix_low + rep1 && rep1 <= win_max) {
      size_t rpos = ip + 1 - rep1;
      if (zstd_read_le32(base + ip + 1) == zstd_read_le32(base + rpos)) {
        mlen = 4 + zstd_count_match(base + ip + 5, base + rpos + 4, base + block_end);
        ip++;
        off_base = 1U;
        goto emit_seq;
      }
    }

    /* 2. Long match (8-byte hash) */
    if (vl >= virt_bias + (uint32_t)prefix_low) {
      size_t cand = (size_t)(vl - virt_bias);
      if (ip > cand && ip - cand <= win_max &&
          zstd_read_le64(base + ip) == zstd_read_le64(base + cand)) {
        mlen = 8 + zstd_count_match(base + ip + 8, base + cand + 8, base + block_end);
        match_idx = cand;
        while (ip > anchor && match_idx > prefix_low && base[ip - 1] == base[match_idx - 1]) {
          ip--; match_idx--; mlen++;
        }
        uint32_t off = (uint32_t)(ip - match_idx);
        rep3 = rep2; rep2 = rep1; rep1 = off;
        off_base = off + 3U;
        goto emit_seq;
      }
    }

    /* 3. Short match (4/5-byte hash), plus lookahead long match check at ip+1 */
    if (vs >= virt_bias + (uint32_t)prefix_low) {
      size_t cand_s = (size_t)(vs - virt_bias);
      if (ip > cand_s && ip - cand_s <= win_max &&
          zstd_read_le32(base + ip) == zstd_read_le32(base + cand_s)) {
        /* Check if ip + 1 has an 8-byte long match */
        uint32_t hl_next = hash_ptr(base + ip + 1, hash_log, 8) & hl_mask;
        uint32_t *next_slot = dfast_slot(ctx, small, hl_next, 0);
        uint32_t vl_next = *next_slot;
        if (vl_next >= virt_bias + (uint32_t)prefix_low) {
          size_t cand_l = (size_t)(vl_next - virt_bias);
          if (ip + 1 > cand_l && (ip + 1) - cand_l <= win_max &&
              zstd_read_le64(base + ip + 1) == zstd_read_le64(base + cand_l)) {
            *next_slot = (uint32_t)(ip + 1) + virt_bias;
            ip++;
            match_idx = cand_l;
            mlen = 8 + zstd_count_match(base + ip + 8, base + match_idx + 8, base + block_end);
            while (ip > anchor && match_idx > prefix_low && base[ip - 1] == base[match_idx - 1]) {
              ip--; match_idx--; mlen++;
            }
            uint32_t off = (uint32_t)(ip - match_idx);
            rep3 = rep2; rep2 = rep1; rep1 = off;
            off_base = off + 3U;
            goto emit_seq;
          }
        }
        match_idx = cand_s;
        mlen = 4 + zstd_count_match(base + ip + 4, base + match_idx + 4, base + block_end);
        while (ip > anchor && match_idx > prefix_low && base[ip - 1] == base[match_idx - 1]) {
          ip--; match_idx--; mlen++;
        }
        uint32_t off = (uint32_t)(ip - match_idx);
        rep3 = rep2; rep2 = rep1; rep1 = off;
        off_base = off + 3U;
        goto emit_seq;
      }
    }

    ip += step;
    continue;

  emit_seq:
    zstd_store_seq(&ctx->store, base + anchor, ip - anchor, off_base, (uint32_t)(mlen - ZSTD_MIN_MATCH));
    size_t match_end = ip + mlen;
    anchor = match_end;
    if (match_end <= iend) {
      size_t fill = match_end - 2;
      *dfast_slot(ctx, small, hash_ptr(base + fill, hash_log, 8) & hl_mask, 0) = (uint32_t)fill + virt_bias;
      *dfast_slot(ctx, small, hash_ptr(base + fill, chain_log, min_match) & hs_mask, 1) = (uint32_t)fill + virt_bias;
      if (mlen > 8 && ip + 2 < iend) {
        size_t m2 = ip + 2;
        *dfast_slot(ctx, small, hash_ptr(base + m2, hash_log, 8) & hl_mask, 0) = (uint32_t)m2 + virt_bias;
      }
    }
    ip = match_end;
  }

  ctx->next.rep[0] = rep1;
  ctx->next.rep[1] = rep2;
  ctx->next.rep[2] = rep3;
  return block_end - anchor;
}

size_t zstd_match_dfast(
    ZstdCctxNative *ctx, const uint8_t *base, size_t block_start,
    size_t block_end, size_t prefix_low, uint32_t hash_log, uint32_t chain_log,
    uint32_t min_match, uint32_t virt_bias) {
  /* Specialize the loop once per block. Dense tables keep direct access. */
  if (ctx->small)
    return match_double(ctx, ctx->small, base, block_start, block_end, prefix_low,
                        hash_log, chain_log, min_match, virt_bias);
  return match_double(ctx, NULL, base, block_start, block_end, prefix_low,
                      hash_log, chain_log, min_match, virt_bias);
}

/* ========================================================================= */
/* Strategy 3: SIMD 16-Way Row-Based Hash Lazy (levels 5..19)                */
/* ========================================================================= */

#define ROW_WIDTH 16U

static inline void row_probe_best(
    const uint8_t *base, size_t ip, size_t block_end, size_t prefix_low,
    size_t win_max, uint32_t virt_bias, uint32_t max_probes,
    const uint8_t *row_tags, const uint32_t *row_pos, uint8_t tag, uint32_t h,
    size_t *best_len_io, uint32_t *best_offbase_io, int tie_prefer_closer) {
  uint64_t m64 = 0;
  if (!row_match_tags_16(row_tags, tag, &m64)) return;
  uint32_t probed = 0;
#if defined(__aarch64__)
  uint64_t rot = (h == 0U) ? m64 : ((m64 >> (h * 4U)) | (m64 << (64U - h * 4U)));
  while (rot != 0ULL && probed < max_probes) {
    uint32_t nib = 15U - (uint32_t)(__builtin_clzll(rot) >> 2);
    rot &= ~(0xFULL << (nib * 4U));
    uint32_t slot = (nib + h) & 15U;
#else
  uint32_t m16 = (uint32_t)m64;
  uint32_t rot16 = (h == 0U) ? m16 : (((m16 >> h) | (m16 << (16U - h))) & 0xFFFFU);
  while (rot16 != 0U && probed < max_probes) {
    uint32_t b = zstd_highbit32(rot16);
    rot16 &= ~(1U << b);
    uint32_t slot = (b + h) & 15U;
#endif
    uint32_t virt = row_pos[slot];
    if (virt >= virt_bias + (uint32_t)prefix_low) {
      size_t cand = (size_t)(virt - virt_bias);
      if (ip > cand && ip - cand <= win_max) {
        probed++;
        if (zstd_read_le32(base + ip) == zstd_read_le32(base + cand)) {
          size_t ml = 4 + zstd_count_match(base + ip + 4, base + cand + 4, base + block_end);
          uint32_t ob = (uint32_t)(ip - cand) + 3U;
          if (ml > *best_len_io || (tie_prefer_closer && ml == *best_len_io && ob < *best_offbase_io)) {
            *best_len_io = ml;
            *best_offbase_io = ob;
          }
        }
      }
    }
  }
}

size_t zstd_match_row_lazy(
    ZstdCctxNative *ctx, const uint8_t *base, size_t block_start,
    size_t block_end, size_t prefix_low, uint32_t hash_log, uint32_t search_log,
    uint32_t min_match, int lazy2, uint32_t virt_bias) {
  uint32_t max_probes = search_log > 0 ? search_log : 6U;
  if (block_end < 8 || block_start + 8 > block_end) return block_end - block_start;
  /* hash_log is row bucket count log (<= chain_log - 4) */
  uint32_t row_bits = hash_log > 4U ? hash_log - 4U : 6U;
  uint32_t num_rows = 1U << row_bits;
  uint32_t row_mask = num_rows - 1U;
  uint32_t *rows = ctx->chain_tbl;
  uint8_t *tags = ctx->tag_tbl;
  /* hash_tbl[0..num_rows-1] holds circular write head byte (stored in low 4 bits) */
  uint32_t *heads = ctx->hash_tbl;
  size_t win_max = (size_t)1U << ctx->window_log;
  const size_t iend = block_end - 8;

  uint32_t rep[3] = { ctx->prev.rep[0], ctx->prev.rep[1], ctx->prev.rep[2] };
  size_t ip = block_start;
  size_t anchor = block_start;
  if (ip == prefix_low) ip++;

  while (ip < iend) {
    uint8_t tag = 0;
    uint32_t ridx = hash_tag_row(base + ip, row_bits, min_match, &tag) & row_mask;
    const uint8_t *row_tags = tags + ((size_t)ridx * ROW_WIDTH);
    const uint32_t *row_pos = rows + ((size_t)ridx * ROW_WIDTH);

    size_t best_len = 0;
    uint32_t best_offbase = 0;

    /* Check repeat offsets */
    uint32_t ll0 = (ip == anchor) ? 1U : 0U;
    for (uint32_t rc = ll0; rc < 3U; rc++) {
      uint32_t r = rep[rc];
      if (r > 0 && ip >= prefix_low + r && r <= win_max) {
        size_t rpos = ip - r;
        if (zstd_read_le32(base + ip) == zstd_read_le32(base + rpos)) {
          size_t ml = 4 + zstd_count_match(base + ip + 4, base + rpos + 4, base + block_end);
          if (ml > best_len) {
            best_len = ml;
            best_offbase = (rc + 1U) - ll0;
            if (best_offbase == 0) best_offbase = 1U;
          }
        }
      }
    }

    /* Parallel 16-tag SIMD match, rotated so newest inserted entries probe first */
    uint32_t h = heads[ridx] & 15U;
    row_probe_best(base, ip, block_end, prefix_low, win_max, virt_bias,
                   max_probes, row_tags, row_pos, tag, h,
                   &best_len, &best_offbase, 1);

    /* Insert current position into circular row */
    tags[(size_t)ridx * ROW_WIDTH + h] = tag;
    rows[(size_t)ridx * ROW_WIDTH + h] = (uint32_t)ip + virt_bias;
    heads[ridx] = (h + 1U) & 15U;

    if (best_len < min_match) {
      ip += 1U + ((ip - anchor) >> 7);
      continue;
    }

    /* Lazy evaluation (+1 and optional +2) */
    if (ip + 1 < iend && best_len < 64) {
      for (int la = 1; la <= (lazy2 ? 2 : 1); la++) {
        if (ip + (size_t)la >= iend) break;
        size_t ip2 = ip + (size_t)la;
        uint8_t t2 = 0;
        uint32_t r2 = hash_tag_row(base + ip2, row_bits, min_match, &t2) & row_mask;
        uint32_t h2 = heads[r2] & 15U;
        size_t len2 = 0;
        uint32_t ob2 = 0;
        row_probe_best(base, ip2, block_end, prefix_low, win_max, virt_bias,
                       max_probes, tags + ((size_t)r2 * ROW_WIDTH),
                       rows + ((size_t)r2 * ROW_WIDTH), t2, h2,
                       &len2, &ob2, 0);
        tags[(size_t)r2 * ROW_WIDTH + h2] = t2;
        rows[(size_t)r2 * ROW_WIDTH + h2] = (uint32_t)ip2 + virt_bias;
        heads[r2] = (h2 + 1U) & 15U;
        if (len2 > best_len + 1) {
          ip = ip2;
          best_len = len2;
          best_offbase = ob2;
          break;
        }
      }
    }

    /* Backward extension when matching literal offset */
    if (best_offbase > 3U) {
      size_t cand = ip - (best_offbase - 3U);
      while (ip > anchor && cand > prefix_low && base[ip - 1] == base[cand - 1]) {
        ip--; cand--; best_len++;
      }
    }

    size_t lit_len = ip - anchor;
    zstd_update_rep(rep, best_offbase, lit_len == 0 ? 1 : 0);
    zstd_store_seq(&ctx->store, base + anchor, lit_len, best_offbase, (uint32_t)(best_len - ZSTD_MIN_MATCH));

    size_t match_end = ip + best_len;
    anchor = match_end;
    /* Sparse index matched positions for better future chains */
    size_t upd_end = (match_end < iend) ? match_end : iend;
    for (size_t u = ip + 1; u < upd_end; u += 2) {
      uint8_t tu = 0;
      uint32_t ru = hash_tag_row(base + u, row_bits, min_match, &tu) & row_mask;
      uint32_t hu = heads[ru] & 15U;
      tags[(size_t)ru * ROW_WIDTH + hu] = tu;
      rows[(size_t)ru * ROW_WIDTH + hu] = (uint32_t)u + virt_bias;
      heads[ru] = (hu + 1U) & 15U;
    }
    ip = match_end;
  }

  ctx->next.rep[0] = rep[0];
  ctx->next.rep[1] = rep[1];
  ctx->next.rep[2] = rep[2];
  return block_end - anchor;
}
