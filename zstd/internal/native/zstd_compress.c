#include "zstd_internal.h"

#if defined(ZSTD_X64) && (defined(_WIN32) || defined(_MSC_VER))
#include <intrin.h>

static int zstd_detect_x86_features_win(void) {
  int v = 0;
  int regs0[4] = {0, 0, 0, 0};
  __cpuid(regs0, 0);
  int max_leaf = regs0[0];
  if (max_leaf < 1) return 0;

  int regs1[4] = {0, 0, 0, 0};
  __cpuid(regs1, 1);
  int has_osxsave = (regs1[2] & (1 << 27)) != 0;
  int has_avx = (regs1[2] & (1 << 28)) != 0;
  int xcr0_avx = 0;
  int xcr0_avx512 = 0;
  if (has_osxsave && has_avx) {
    unsigned long long xcr0 = _xgetbv(0);
    xcr0_avx = (xcr0 & 0x6ULL) == 0x6ULL;
    xcr0_avx512 = (xcr0 & 0xE6ULL) == 0xE6ULL;
  }
  if (max_leaf >= 7) {
    int regs7[4] = {0, 0, 0, 0};
    __cpuidex(regs7, 7, 0);
    uint32_t ebx7 = (uint32_t)regs7[1];
    int has_bmi2 = (ebx7 & (1U << 8)) != 0U;
    int has_avx2 = (ebx7 & (1U << 5)) != 0U && xcr0_avx;
    int has_avx512f = (ebx7 & (1U << 16)) != 0U;
    int has_avx512bw = (ebx7 & (1U << 30)) != 0U;
    int has_avx512vl = (ebx7 & (1U << 31)) != 0U;
    if (has_avx2 && has_bmi2) {
      v |= ZSTD_CPU_AVX2_BMI2;
    }
    if (has_avx512f && has_avx512bw && has_avx512vl && has_bmi2 && xcr0_avx512) {
      v |= ZSTD_CPU_AVX512_BMI2;
    }
  }
  return v;
}
#endif

int zstd_cpu_features(void) {
#if defined(__aarch64__)
  return ZSTD_CPU_NEON;
#elif defined(ZSTD_X64)
  static ZstdAtomic cached = -1;
  int v = zstd_load(&cached);
  if (ZSTD_UNLIKELY(v < 0)) {
    v = 0;
#if defined(_WIN32) || defined(_MSC_VER)
    v = zstd_detect_x86_features_win();
#elif defined(__GNUC__) || defined(__clang__)
    __builtin_cpu_init();
    if (__builtin_cpu_supports("avx2") && __builtin_cpu_supports("bmi2")) {
      v |= ZSTD_CPU_AVX2_BMI2;
    }
    if (__builtin_cpu_supports("avx512f") &&
        __builtin_cpu_supports("avx512bw") &&
        __builtin_cpu_supports("avx512vl") &&
        __builtin_cpu_supports("bmi2")) {
      v |= ZSTD_CPU_AVX512_BMI2;
    }
#endif
    zstd_publish(&cached, v);
  }
  return v;
#else
  return 0;
#endif
}

/* Level -> compression parameters */
typedef struct {
  uint32_t hash_log;
  uint32_t chain_log;
  uint32_t search_log;
  uint32_t min_match;
  uint32_t step;
  ZstdStrategy strat;
  int lazy2;
} ZstdCParamsNative;

static ZstdCParamsNative resolve_cparams(int32_t level, size_t size_hint) {
  ZstdCParamsNative p;
  int32_t lvl = level;
  if (lvl < -5) lvl = -5;
  if (lvl > 19) lvl = 19;

  if (lvl <= 0) {
    p.hash_log = 13; p.chain_log = 12; p.search_log = 1;
    p.min_match = 6; p.step = (uint32_t)(1 - lvl + 1); p.strat = ZSTD_STRAT_FAST; p.lazy2 = 0;
  } else if (lvl == 1) {
    p.hash_log = 14; p.chain_log = 13; p.search_log = 1;
    p.min_match = 6; p.step = 1; p.strat = ZSTD_STRAT_FAST; p.lazy2 = 0;
  } else if (lvl == 2) {
    p.hash_log = 16; p.chain_log = 15; p.search_log = 1;
    p.min_match = 5; p.step = 1; p.strat = ZSTD_STRAT_FAST; p.lazy2 = 0;
  } else if (lvl == 3) {
    p.hash_log = 17; p.chain_log = 16; p.search_log = 1;
    p.min_match = 5; p.step = 1; p.strat = ZSTD_STRAT_DFAST; p.lazy2 = 0;
  } else if (lvl == 4) {
    p.hash_log = 18; p.chain_log = 17; p.search_log = 1;
    p.min_match = 5; p.step = 1; p.strat = ZSTD_STRAT_DFAST; p.lazy2 = 0;
  } else if (lvl == 5) {
    p.hash_log = 18; p.chain_log = 18; p.search_log = 4;
    p.min_match = (size_hint > 0 && size_hint <= 16384) ? 4U : 5U;
    p.step = 1; p.strat = ZSTD_STRAT_ROW_LAZY; p.lazy2 = 0;
  } else if (lvl <= 7) {
    p.hash_log = 19; p.chain_log = 19; p.search_log = 6;
    p.min_match = (size_hint > 0 && size_hint <= 16384) ? 4U : 5U;
    p.step = 1; p.strat = ZSTD_STRAT_ROW_LAZY; p.lazy2 = (lvl >= 7);
  } else {
    p.hash_log = 20; p.chain_log = 20; p.search_log = 8;
    p.min_match = 4; p.step = 1; p.strat = ZSTD_STRAT_ROW_LAZY; p.lazy2 = 1;
  }

  /* Shrink hash tables cleanly on small known payloads to preserve L1/L2 cache */
  if (size_hint > 0 && size_hint <= 16384) {
    if (p.hash_log > 14) p.hash_log = 14;
    if (p.chain_log > 14) p.chain_log = 14;
  } else if (size_hint > 0 && size_hint <= 131072) {
    if (p.hash_log > 16) p.hash_log = 16;
    if (p.chain_log > 16) p.chain_log = 16;
  }
  return p;
}

static int ensure_cctx_tables(ZstdCctxNative *ctx, const ZstdCParamsNative *cp) {
  size_t need_hash = (size_t)1U << cp->hash_log;
  size_t need_chain = (cp->strat == ZSTD_STRAT_FAST) ? 0U : ((size_t)1U << cp->chain_log);
  size_t need_tags = 0;
  if (cp->strat == ZSTD_STRAT_ROW_LAZY) {
    uint32_t row_bits = cp->hash_log > 4U ? cp->hash_log - 4U : 6U;
    need_hash = (size_t)1U << row_bits;
    need_chain = ((size_t)1U << row_bits) * 16U;
    need_tags = need_chain;
  }

  if (need_hash > ctx->hash_cap) {
    free(ctx->hash_tbl);
    ctx->hash_tbl = (uint32_t *)calloc(need_hash, sizeof(uint32_t));
    if (!ctx->hash_tbl) return 0;
    ctx->hash_cap = need_hash;
    ctx->base_cursor = (1U << ZSTD_WINDOW_LOG_MAX) + 64U;
  }
  if (need_chain > ctx->chain_cap) {
    free(ctx->chain_tbl);
    ctx->chain_tbl = (uint32_t *)calloc(need_chain, sizeof(uint32_t));
    if (!ctx->chain_tbl) return 0;
    ctx->chain_cap = need_chain;
    ctx->base_cursor = (1U << ZSTD_WINDOW_LOG_MAX) + 64U;
  }
  if (need_tags > ctx->tag_cap) {
    free(ctx->tag_tbl);
    ctx->tag_tbl = (uint8_t *)calloc(need_tags, sizeof(uint8_t));
    if (!ctx->tag_tbl) return 0;
    ctx->tag_cap = need_tags;
  }
  return 1;
}

static int stream_tables(ZstdCctxNative *ctx, const ZstdCParamsNative *cp, size_t block) {
  /* At most two distinct hash indices per input position, including
     lookahead and backfill. Never grow or allocate inside a match loop. */
  if (cp->strat == ZSTD_STRAT_DFAST && !ctx->hash_tbl &&
      ctx->small_used + 2 * block <= ZSTD_SMALL_SLOTS / 2) {
    if (!ctx->small) {
      ctx->small = (ZstdHashSlot *)calloc(ZSTD_SMALL_SLOTS, sizeof(ZstdHashSlot));
      ctx->base_cursor = (1U << ZSTD_WINDOW_LOG_MAX) + 64U;
    }
    return ctx->small != NULL;
  }
  uint32_t bias = ctx->base_cursor;
  if (!ensure_cctx_tables(ctx, cp)) return 0;
  if (ctx->small) {
    /* Promote once, preserving all match positions and their virtual age. */
    for (size_t i = 0; i < ZSTD_SMALL_SLOTS; ++i) {
      ZstdHashSlot slot = ctx->small[i];
      if (slot.pos) {
        uint32_t *table = (slot.key & 1) ? ctx->chain_tbl : ctx->hash_tbl;
        table[(slot.key >> 1) - 1] = slot.pos;
      }
    }
    free(ctx->small);
    ctx->small = NULL;
    ctx->small_used = 0;
    ctx->base_cursor = bias;
  }
  return 1;
}

static void cctx_finalize(void *ptr) {
  ZstdCctxNative *ctx = (ZstdCctxNative *)ptr;
  free(ctx->hash_tbl);
  free(ctx->chain_tbl);
  free(ctx->tag_tbl);
  free(ctx->small);
  free(ctx->store.seqs);
  free(ctx->win_buf);
  free(ctx->out_buf);
}

/* No sequence or literal survives a block. Each sequence consumes at
   least ZSTD_MIN_MATCH bytes. Pack all five arrays in a single allocation. */
static int ensure_store(ZstdSeqStore *s, size_t block) {
  if (block <= s->lit_cap) return 1;
  size_t cap = s->lit_cap ? s->lit_cap : 128U;
  while (cap < block) cap *= 2;
  size_t count = cap / ZSTD_MIN_MATCH;
  ZstdSeq *seqs = (ZstdSeq *)malloc(count * (sizeof(ZstdSeq) + 3) + cap);
  if (!seqs) return 0;
  free(s->seqs);
  s->seqs = seqs;
  s->lit_cap = cap;
  s->lits = (uint8_t *)(seqs + count);
  s->lit_codes = s->lits + cap;
  s->of_codes = s->lit_codes + count;
  s->ml_codes = s->of_codes + count;
  return 1;
}

static void reset_entropy_state(ZstdCctxNative *ctx) {
  ctx->prev.ll_repeat_valid = 0;
  ctx->prev.of_repeat_valid = 0;
  ctx->prev.ml_repeat_valid = 0;
  ctx->prev.huf_repeat_valid = 0;
  ctx->prev.rep[0] = 1U;
  ctx->prev.rep[1] = 4U;
  ctx->prev.rep[2] = 8U;
}

MOONBIT_FFI_EXPORT
ZstdCctxNative *zstd_cctx_new_c(int32_t level, int32_t window_log, int32_t checksum, int32_t csf) {
  ZstdCctxNative *ctx = (ZstdCctxNative *)moonbit_make_external_object(
      cctx_finalize, sizeof(ZstdCctxNative));
  memset(ctx, 0, sizeof(ZstdCctxNative));
  ctx->level = level;
  ctx->window_log = window_log;
  ctx->checksum = checksum != 0;
  ctx->content_size_flag = csf != 0;
  ctx->base_cursor = (1U << ZSTD_WINDOW_LOG_MAX) + 64U;

  reset_entropy_state(ctx);
  return ctx;
}

static size_t write_frame_header(
    uint8_t *dst, size_t dst_cap, int32_t window_log, int checksum,
    int has_fcs, uint64_t fcs) {
  if (dst_cap < 18U) return 0;
  zstd_write_le32(dst, ZSTD_MAGIC_NUM);
  size_t pos = 4;

  uint64_t win_sz = 1ULL << window_log;
  int single_segment = (has_fcs && fcs <= win_sz) ? 1 : 0;
  uint32_t fcs_flag = 0;
  if (has_fcs) {
    if (fcs <= 255ULL && single_segment) fcs_flag = 0;
    else if (fcs >= 256ULL && fcs <= 65791ULL) fcs_flag = 1;
    else if (fcs <= 0xFFFFFFFFULL) fcs_flag = 2;
    else fcs_flag = 3;
  }

  uint8_t fhd = (uint8_t)((fcs_flag << 6) | ((uint32_t)single_segment << 5) | ((checksum ? 1U : 0U) << 2));
  dst[pos++] = fhd;
  if (!single_segment) {
    dst[pos++] = (uint8_t)((window_log - ZSTD_WINDOW_LOG_MIN) << 3);
  }
  if (has_fcs) {
    if (fcs_flag == 0 && single_segment) {
      dst[pos++] = (uint8_t)fcs;
    } else if (fcs_flag == 1) {
      zstd_write_le16(dst + pos, (uint16_t)(fcs - 256ULL));
      pos += 2;
    } else if (fcs_flag == 2) {
      zstd_write_le32(dst + pos, (uint32_t)fcs);
      pos += 4;
    } else if (fcs_flag == 3) {
      zstd_write_le64(dst + pos, fcs);
      pos += 8;
    }
  }
  return pos;
}

static size_t compress_one_block(
    ZstdCctxNative *ctx, const uint8_t *base, size_t block_start,
    size_t block_end, size_t prefix_low, uint32_t virt_bias,
    const ZstdCParamsNative *cp, uint8_t *dst, size_t dst_cap, int last_block) {
  size_t bsize = block_end - block_start;
  if (dst_cap < 3 + bsize) {
    /* Might still fit compressed, check header minimum */
    if (dst_cap < 4) return 0;
  }

  if (bsize == 0) {
    dst[0] = (uint8_t)(last_block ? 1U : 0U);
    dst[1] = 0; dst[2] = 0;
    return 3;
  }

  const uint8_t *src = base + block_start;
  /* Fast RLE detection using memcmp against shifted buffer */
  if (bsize > 3) {
    uint8_t first = src[0];
    if (src[1] == first && src[bsize - 1] == first &&
        memcmp(src, src + 1, bsize - 1) == 0) {
      uint32_t bh = (uint32_t)(last_block ? 1U : 0U) | (ZSTD_BLOCK_RLE << 1) | ((uint32_t)bsize << 3);
      zstd_write_le24(dst, bh);
      dst[3] = first;
      return 4;
    }
  }

  if (bsize < 8) {
    if (3 + bsize > dst_cap) return 0;
    uint32_t bh = (uint32_t)(last_block ? 1U : 0U) | (ZSTD_BLOCK_RAW << 1) | ((uint32_t)bsize << 3);
    zstd_write_le24(dst, bh);
    memcpy(dst + 3, src, bsize);
    return 3 + bsize;
  }

  if (!ensure_store(&ctx->store, bsize)) return SIZE_MAX;
  if (!virt_bias) {
    /* Streams defer establishing a nonzero bias and allocating match
       tables until a block actually needs the match finder. */
    if (!stream_tables(ctx, cp, bsize)) return SIZE_MAX;
    virt_bias = ctx->base_cursor;
  }
  zstd_seq_reset(&ctx->store);
  ctx->next.rep[0] = ctx->prev.rep[0];
  ctx->next.rep[1] = ctx->prev.rep[1];
  ctx->next.rep[2] = ctx->prev.rep[2];

  size_t last_lits = 0;
  if (cp->strat == ZSTD_STRAT_FAST) {
    last_lits = zstd_match_fast(ctx, base, block_start, block_end, prefix_low,
                                cp->hash_log, cp->min_match, cp->step, virt_bias);
  } else if (cp->strat == ZSTD_STRAT_DFAST) {
    last_lits = zstd_match_dfast(ctx, base, block_start, block_end, prefix_low,
                                 cp->hash_log, cp->chain_log, cp->min_match, virt_bias);
  } else {
    last_lits = zstd_match_row_lazy(ctx, base, block_start, block_end, prefix_low,
                                    cp->hash_log, cp->search_log, cp->min_match, cp->lazy2, virt_bias);
  }

  /* With no matches the entire source block is already contiguous. */
  if (last_lits > 0 && ctx->store.seq_len != 0) {
    memcpy(ctx->store.lits + ctx->store.lit_len, base + (block_end - last_lits), last_lits);
    ctx->store.lit_len += last_lits;
  }

  size_t c_sz = zstd_entropy_compress_block(ctx, src, bsize, dst + 3, dst_cap - 3, cp->strat);
  if (c_sz == 0) {
    if (3 + bsize > dst_cap) return 0;
    uint32_t bh = (uint32_t)(last_block ? 1U : 0U) | (ZSTD_BLOCK_RAW << 1) | ((uint32_t)bsize << 3);
    zstd_write_le24(dst, bh);
    memcpy(dst + 3, src, bsize);
    /* Raw block preserves prev entropy tables and rep offsets */
    return 3 + bsize;
  }

  uint32_t bh = (uint32_t)(last_block ? 1U : 0U) | (ZSTD_BLOCK_COMPRESSED << 1) | ((uint32_t)c_sz << 3);
  zstd_write_le24(dst, bh);
  ctx->prev = ctx->next;
  return 3 + c_sz;
}

MOONBIT_FFI_EXPORT
void zstd_cctx_set_params_c(
    ZstdCctxNative *ctx, int32_t level, int32_t window_log, int32_t checksum, int32_t csf) {
  ctx->level = level;
  ctx->window_log = window_log;
  ctx->checksum = checksum != 0;
  ctx->content_size_flag = csf != 0;
}

MOONBIT_FFI_EXPORT
int32_t zstd_compress_into_c(
    ZstdCctxNative *ctx,
    const uint8_t *src, int32_t src_off, int32_t src_len,
    uint8_t *dst, int32_t dst_off, int32_t dst_cap) {
  if (src_len < 0 || dst_cap < 0) return ZSTD_ERR_INVALID_CONFIG;
  const uint8_t *in = src + src_off;
  uint8_t *out = dst + dst_off;
  size_t cap = (size_t)dst_cap;
  size_t slen = (size_t)src_len;

  ZstdCParamsNative cp = resolve_cparams(ctx->level, slen);
  if (!ensure_cctx_tables(ctx, &cp)) return ZSTD_ERR_GENERIC;

  if (slen > 0x70000000U - 64U ||
      ctx->base_cursor > 0x70000000U - (uint32_t)slen - 64U) {
    if (ctx->hash_tbl) memset(ctx->hash_tbl, 0, ctx->hash_cap * sizeof(uint32_t));
    if (ctx->chain_tbl) memset(ctx->chain_tbl, 0, ctx->chain_cap * sizeof(uint32_t));
    ctx->base_cursor = (1U << ZSTD_WINDOW_LOG_MAX) + 64U;
  }
  uint32_t virt_bias = ctx->base_cursor;
  ctx->base_cursor += (uint32_t)slen + 64U;

  reset_entropy_state(ctx);

  size_t op = write_frame_header(out, cap, ctx->window_log, ctx->checksum, ctx->content_size_flag, slen);
  if (op == 0) return ZSTD_ERR_DST_TOO_SMALL;

  if (slen == 0) {
    if (op + 3 + (ctx->checksum ? 4U : 0U) > cap) return ZSTD_ERR_DST_TOO_SMALL;
    out[op++] = 1U; out[op++] = 0; out[op++] = 0;
    if (ctx->checksum) {
      uint32_t h = (uint32_t)zstd_xxh64_oneshot(in, 0, 0ULL);
      zstd_write_le32(out + op, h);
      op += 4;
    }
    return (int32_t)op;
  }

  size_t win_sz = (size_t)1U << ctx->window_log;
  size_t block_max = (win_sz < ZSTD_BLOCK_SIZE_MAX) ? win_sz : ZSTD_BLOCK_SIZE_MAX;
  size_t pos = 0;
  while (pos < slen) {
    size_t bsize = slen - pos;
    if (bsize > block_max) bsize = block_max;
    size_t block_end = pos + bsize;
    int is_last = (block_end == slen);
    size_t low = (pos > win_sz) ? (pos - win_sz) : 0;
    size_t written = compress_one_block(
        ctx, in, pos, block_end, low, virt_bias, &cp, out + op, cap - op, is_last);
    if (written == SIZE_MAX) return ZSTD_ERR_GENERIC;
    if (written == 0) return ZSTD_ERR_DST_TOO_SMALL;
    op += written;
    pos = block_end;
  }

  if (ctx->checksum) {
    if (op + 4 > cap) return ZSTD_ERR_DST_TOO_SMALL;
    uint32_t h = (uint32_t)zstd_xxh64_oneshot(in, slen, 0ULL);
    zstd_write_le32(out + op, h);
    op += 4;
  }
  return (int32_t)op;
}

/* ========================================================================= */
/* Streaming Compressor (True Sliding Window + Immediate Sync Flush)         */
/* ========================================================================= */

static int stream_reserve_out(ZstdCctxNative *ctx, size_t len) {
  if (ctx->out_len + len > ctx->out_cap) {
    size_t ncap = ctx->out_cap ? ctx->out_cap * 2U : 256U;
    if (ncap < ctx->out_len + len) ncap = ctx->out_len + len;
    uint8_t *nb = (uint8_t *)realloc(ctx->out_buf, ncap);
    if (!nb) return 0;
    ctx->out_buf = nb;
    ctx->out_cap = ncap;
  }
  return 1;
}

static int stream_append_out(ZstdCctxNative *ctx, const uint8_t *data, size_t len) {
  if (!stream_reserve_out(ctx, len)) return 0;
  memcpy(ctx->out_buf + ctx->out_len, data, len);
  ctx->out_len += len;
  return 1;
}

static void stream_compact_window(ZstdCctxNative *ctx) {
  if (ctx->block_start <= ctx->win_size) return;
  size_t drop = ctx->block_start - ctx->win_size;
  size_t keep = ctx->win_filled - drop;
  if (keep > 0) memmove(ctx->win_buf, ctx->win_buf + drop, keep);
  ctx->win_filled = keep;
  ctx->block_start -= drop;
  ctx->base_cursor += (uint32_t)drop;
  if (ctx->base_cursor > 0x70000000U - (uint32_t)ctx->win_cap - 64U) {
    if (ctx->small) {
      memset(ctx->small, 0, ZSTD_SMALL_SLOTS * sizeof(ZstdHashSlot));
      ctx->small_used = 0;
    }
    if (ctx->hash_tbl) memset(ctx->hash_tbl, 0, ctx->hash_cap * sizeof(uint32_t));
    if (ctx->chain_tbl) memset(ctx->chain_tbl, 0, ctx->chain_cap * sizeof(uint32_t));
    ctx->base_cursor = (1U << ZSTD_WINDOW_LOG_MAX) + 64U;
    ctx->stream_dict_limit = ctx->block_start;
  } else {
    ctx->stream_dict_limit = (ctx->stream_dict_limit > drop) ? (ctx->stream_dict_limit - drop) : 0;
  }
}

static int stream_emit_header_if_needed(ZstdCctxNative *ctx) {
  if (ctx->stream_header_written) return 1;
  uint8_t hdr[18];
  size_t hlen = write_frame_header(hdr, sizeof(hdr), ctx->window_log, ctx->checksum, 0, 0ULL);
  if (hlen == 0 || !stream_append_out(ctx, hdr, hlen)) return 0;
  ctx->stream_header_written = 1;
  return 1;
}

static int stream_emit_block(ZstdCctxNative *ctx, size_t block_end, int is_last) {
  if (!stream_emit_header_if_needed(ctx)) return 0;
  ZstdCParamsNative cp = resolve_cparams(ctx->level, 0);
  size_t bsize = block_end - ctx->block_start;
  if (!stream_reserve_out(ctx, bsize + 64U)) return 0;

  size_t low = ctx->stream_dict_limit;
  if (ctx->block_start > ctx->win_size && ctx->block_start - ctx->win_size > low) {
    low = ctx->block_start - ctx->win_size;
  }
  size_t written = compress_one_block(
      ctx, ctx->win_buf, ctx->block_start, block_end, low, 0,
      &cp, ctx->out_buf + ctx->out_len, ctx->out_cap - ctx->out_len, is_last);
  if (written == 0 || written == SIZE_MAX) return 0;
  ctx->out_len += written;
  ctx->block_start = block_end;
  /* Keep the extra block as slack for short sync flushes. The next push
     compacts only when full. 'low' above bounds usable history meanwhile. */
  return 1;
}

MOONBIT_FFI_EXPORT
void zstd_stream_reset_c(
    ZstdCctxNative *ctx, int32_t level, int32_t window_log, int32_t checksum) {
  ctx->level = level;
  ctx->window_log = window_log;
  ctx->checksum = checksum != 0;
  ctx->content_size_flag = 0;

  free(ctx->small);
  ctx->small = NULL;
  ctx->small_used = 0;
  size_t wsz = (size_t)1U << window_log;
  size_t block_max = (wsz < ZSTD_BLOCK_SIZE_MAX) ? wsz : ZSTD_BLOCK_SIZE_MAX;
  size_t need_win = wsz + block_max;
  if (need_win < ctx->win_cap) {
    free(ctx->win_buf);
    ctx->win_buf = NULL;
    ctx->win_cap = 0;
  }
  ctx->win_size = wsz;
  ctx->win_filled = 0;
  ctx->block_start = 0;
  ctx->stream_dict_limit = 0;
  ctx->stream_header_written = 0;
  ctx->stream_finished = 0;
  ctx->out_len = 0;
  ctx->base_cursor += (uint32_t)need_win + 64U;
  if (ctx->base_cursor > 0x70000000U - (uint32_t)need_win - 64U) {
    if (ctx->hash_tbl) memset(ctx->hash_tbl, 0, ctx->hash_cap * sizeof(uint32_t));
    if (ctx->chain_tbl) memset(ctx->chain_tbl, 0, ctx->chain_cap * sizeof(uint32_t));
    ctx->base_cursor = (1U << ZSTD_WINDOW_LOG_MAX) + 64U;
  }
  reset_entropy_state(ctx);
  zstd_xxh64_init(&ctx->xxh, 0ULL);
}

MOONBIT_FFI_EXPORT
int32_t zstd_stream_push_c(ZstdCctxNative *ctx, const uint8_t *src, int32_t src_off, int32_t src_len) {
  if (ctx->stream_finished || src_len < 0) return ZSTD_ERR_INVALID_CONFIG;
  if (src_len == 0) return (int32_t)ctx->out_len;
  const uint8_t *in = src + src_off;
  size_t rem = (size_t)src_len;
  size_t block_max = (ctx->win_size < ZSTD_BLOCK_SIZE_MAX) ? ctx->win_size : ZSTD_BLOCK_SIZE_MAX;
  size_t limit = ctx->win_size + block_max;
  if (ctx->win_cap < limit && rem > ctx->win_cap - ctx->win_filled) {
    size_t cap = ctx->win_cap ? ctx->win_cap : 256U;
    while (cap < ctx->win_filled + rem && cap < limit) cap *= 2;
    if (cap > limit) cap = limit;
    uint8_t *buf = (uint8_t *)realloc(ctx->win_buf, cap);
    if (!buf) return ZSTD_ERR_GENERIC;
    ctx->win_buf = buf;
    ctx->win_cap = cap;
  }
  if (ctx->checksum) zstd_xxh64_update(&ctx->xxh, in, rem);

  while (rem > 0) {
    size_t pending = ctx->win_filled - ctx->block_start;
    size_t room_in_block = block_max - pending;
    size_t space_in_buf = ctx->win_cap - ctx->win_filled;
    if (space_in_buf == 0) {
      stream_compact_window(ctx);
      space_in_buf = ctx->win_cap - ctx->win_filled;
    }
    size_t take = rem;
    if (take > room_in_block) take = room_in_block;
    if (take > space_in_buf) take = space_in_buf;
    memcpy(ctx->win_buf + ctx->win_filled, in, take);
    ctx->win_filled += take;
    in += take;
    rem -= take;
    if (ctx->win_filled - ctx->block_start == block_max) {
      if (!stream_emit_block(ctx, ctx->win_filled, 0)) return ZSTD_ERR_GENERIC;
    }
  }
  return (int32_t)ctx->out_len;
}

MOONBIT_FFI_EXPORT
int32_t zstd_stream_flush_c(ZstdCctxNative *ctx) {
  if (ctx->stream_finished) return ZSTD_ERR_INVALID_CONFIG;
  if (ctx->win_filled > ctx->block_start) {
    if (!stream_emit_block(ctx, ctx->win_filled, 0)) return ZSTD_ERR_GENERIC;
  } else if (!ctx->stream_header_written) {
    if (!stream_emit_header_if_needed(ctx)) return ZSTD_ERR_GENERIC;
  }
  return (int32_t)ctx->out_len;
}

MOONBIT_FFI_EXPORT
int32_t zstd_stream_finish_c(ZstdCctxNative *ctx) {
  if (ctx->stream_finished) return (int32_t)ctx->out_len;
  if (!stream_emit_block(ctx, ctx->win_filled, 1)) return ZSTD_ERR_GENERIC;
  if (ctx->checksum) {
    uint8_t csum[4];
    zstd_write_le32(csum, (uint32_t)zstd_xxh64_digest(&ctx->xxh));
    if (!stream_append_out(ctx, csum, 4)) return ZSTD_ERR_GENERIC;
  }
  ctx->stream_finished = 1;
  return (int32_t)ctx->out_len;
}

MOONBIT_FFI_EXPORT
int32_t zstd_stream_take_out_c(ZstdCctxNative *ctx, uint8_t *dst, int32_t dst_off, int32_t dst_cap) {
  size_t take = ctx->out_len;
  if ((int32_t)take > dst_cap) return ZSTD_ERR_DST_TOO_SMALL;
  if (take > 0) memcpy(dst + dst_off, ctx->out_buf, take);
  ctx->out_len = 0;
  return (int32_t)take;
}
