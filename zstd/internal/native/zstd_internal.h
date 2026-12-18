#ifndef ANYDB_ZSTD_INTERNAL_H
#define ANYDB_ZSTD_INTERNAL_H

#include <stdint.h>
#include <stddef.h>
#include <stdlib.h>
#include <string.h>
#include <moonbit.h>

#include "zstd_platform.h"

/* RFC 8878 wire constants */
#define ZSTD_MAGIC_NUM            0xFD2FB528U
#define ZSTD_SKIPPABLE_START      0x184D2A50U
#define ZSTD_SKIPPABLE_MASK       0xFFFFFFF0U
#define ZSTD_BLOCK_SIZE_MAX       131072U
#define ZSTD_WINDOW_LOG_MIN       10
#define ZSTD_WINDOW_LOG_MAX       27
#define ZSTD_MIN_MATCH            3

#define ZSTD_BLOCK_RAW            0U
#define ZSTD_BLOCK_RLE            1U
#define ZSTD_BLOCK_COMPRESSED     2U

#define ZSTD_ENC_BASIC            0U
#define ZSTD_ENC_RLE              1U
#define ZSTD_ENC_COMPRESSED       2U
#define ZSTD_ENC_REPEAT           3U

#define ZSTD_MAX_LL               35
#define ZSTD_MAX_ML               52
#define ZSTD_MAX_OFF              31
#define ZSTD_DEFAULT_MAX_OFF      28
#define ZSTD_MAX_SEQ              52
#define ZSTD_LL_FSE_LOG           9
#define ZSTD_ML_FSE_LOG           9
#define ZSTD_OFF_FSE_LOG          8
#define ZSTD_LIT_HUF_LOG          11

/* Error codes returned across FFI (<= 0, positive return = byte length) */
#define ZSTD_ERR_GENERIC          (-1)
#define ZSTD_ERR_INVALID_CONFIG   (-2)
#define ZSTD_ERR_DST_TOO_SMALL    (-3)
#define ZSTD_ERR_CORRUPT_DATA     (-4)
#define ZSTD_ERR_WINDOW_TOO_LARGE (-5)
#define ZSTD_ERR_OUTPUT_TOO_LARGE (-6)
#define ZSTD_ERR_CHECKSUM         (-7)
#define ZSTD_ERR_UNSUPPORTED      (-8)

/* CPU feature bitmask */
#define ZSTD_CPU_NEON             1
#define ZSTD_CPU_AVX2_BMI2        2
#define ZSTD_CPU_AVX512_BMI2      4

#if defined(__GNUC__) || defined(__clang__)
#define ZSTD_LIKELY(x)   __builtin_expect(!!(x), 1)
#define ZSTD_UNLIKELY(x) __builtin_expect(!!(x), 0)
#else
#define ZSTD_LIKELY(x)   (x)
#define ZSTD_UNLIKELY(x) (x)
#endif

int zstd_cpu_features(void);

static inline uint16_t zstd_read_le16(const void *p) {
  uint16_t v;
  memcpy(&v, p, 2);
  return v;
}

static inline uint32_t zstd_read_le24(const void *p) {
  const uint8_t *b = (const uint8_t *)p;
  return (uint32_t)b[0] | ((uint32_t)b[1] << 8) | ((uint32_t)b[2] << 16);
}

static inline uint32_t zstd_read_le32(const void *p) {
  uint32_t v;
  memcpy(&v, p, 4);
  return v;
}

static inline uint64_t zstd_read_le64(const void *p) {
  uint64_t v;
  memcpy(&v, p, 8);
  return v;
}

static inline void zstd_write_le16(void *p, uint16_t v) {
  memcpy(p, &v, 2);
}

static inline void zstd_write_le24(void *p, uint32_t v) {
  uint8_t *b = (uint8_t *)p;
  b[0] = (uint8_t)v;
  b[1] = (uint8_t)(v >> 8);
  b[2] = (uint8_t)(v >> 16);
}

static inline void zstd_write_le32(void *p, uint32_t v) {
  memcpy(p, &v, 4);
}

static inline void zstd_write_le64(void *p, uint64_t v) {
  memcpy(p, &v, 8);
}

static inline uint64_t zstd_rotl64(uint64_t x, int r) {
  return (x << r) | (x >> (64 - r));
}

/* ========================================================================= */
/* XXH64 streaming state                                                     */
/* ========================================================================= */
typedef struct {
  uint64_t lanes[4];
  uint8_t pending[32];
  size_t pending_len;
  uint64_t total;
  uint64_t seed;
} ZstdXxh64;

void zstd_xxh64_init(ZstdXxh64 *s, uint64_t seed);
void zstd_xxh64_update(ZstdXxh64 *s, const uint8_t *data, size_t len);
uint64_t zstd_xxh64_digest(const ZstdXxh64 *s);
uint64_t zstd_xxh64_oneshot(const uint8_t *data, size_t len, uint64_t seed);

/* ========================================================================= */
/* Sequence & Entropy structures                                             */
/* ========================================================================= */
typedef struct {
  uint32_t off_base;    /* 1..3 = repcode, >3 = offset + 3 */
  uint32_t lit_length;  /* full literal length */
  uint32_t ml_base;     /* match_len - 3 */
} ZstdSeq;

typedef struct {
  uint32_t ll_count[ZSTD_MAX_LL + 1];
  uint32_t of_count[ZSTD_MAX_OFF + 1];
  uint32_t ml_count[ZSTD_MAX_ML + 1];
  ZstdSeq *seqs;
  uint8_t *lits;
  size_t seq_len;
  size_t lit_len;
  size_t lit_cap;
  uint8_t *lit_codes;   /* scratch [seq_len] ll codes */
  uint8_t *of_codes;    /* scratch [seq_len] of codes */
  uint8_t *ml_codes;    /* scratch [seq_len] ml codes */
} ZstdSeqStore;

typedef struct {
  int32_t delta_find_state;
  uint32_t delta_nb_bits;
} ZstdFseSymTransform;

typedef struct {
  uint32_t table_log;
  uint32_t max_symbol;
  uint16_t state_table[1 << 9];
  ZstdFseSymTransform sym_tt[64];
} ZstdFseCTable;

typedef struct {
  uint32_t table_log;
  uint32_t max_symbol;
  uint16_t nb_bits[256];
  uint16_t code_val[256];
} ZstdHufCTable;

typedef struct {
  ZstdFseCTable ll_ctable;
  ZstdFseCTable of_ctable;
  ZstdFseCTable ml_ctable;
  int ll_repeat_valid;
  int of_repeat_valid;
  int ml_repeat_valid;
  ZstdHufCTable huf_ctable;
  int huf_repeat_valid;
  uint32_t rep[3];
} ZstdCompressState;

/* Strategy enum matching mzstd levels */
typedef enum {
  ZSTD_STRAT_FAST = 1,
  ZSTD_STRAT_DFAST = 2,
  ZSTD_STRAT_ROW_LAZY = 3
} ZstdStrategy;

/* Exact DFAST slots for short-frame streams. Bit 0 identifies the short
   table. The remaining bits store index + 1 so zero denotes an empty slot. */
enum { ZSTD_SMALL_LOG = 12, ZSTD_SMALL_SLOTS = 1 << ZSTD_SMALL_LOG };
typedef struct {
  uint32_t key, pos;
} ZstdHashSlot;

typedef struct {
  int32_t level;
  int32_t window_log;
  int checksum;
  int content_size_flag;

  /* Match state tables */
  uint32_t *hash_tbl;
  size_t hash_cap;      /* entries */
  uint32_t *chain_tbl;  /* dfast short hash OR row indices */
  size_t chain_cap;     /* entries */
  uint8_t *tag_tbl;     /* row-hash 1-byte tags */
  size_t tag_cap;
  ZstdHashSlot *small;
  size_t small_used;

  /* Virtual offset aging so we avoid zeroing hash tables on reuse */
  uint32_t base_cursor;

  /* Sequence store + entropy state */
  ZstdSeqStore store;
  ZstdCompressState prev;
  ZstdCompressState next;

  /* Streaming state */
  uint8_t *win_buf;
  size_t win_cap;       /* grows to window_size + block_max */
  size_t win_size;      /* active sliding window bytes retained */
  size_t win_filled;    /* valid bytes in win_buf [0..win_filled) */
  size_t block_start;   /* offset in win_buf of unflushed input */
  size_t stream_dict_limit; /* oldest valid history offset in win_buf */
  int stream_header_written;
  int stream_finished;
  ZstdXxh64 xxh;

  /* Output staging buffer for streaming */
  uint8_t *out_buf;
  size_t out_len;
  size_t out_cap;
} ZstdCctxNative;

/* Decompression tables */
typedef struct {
  uint16_t next_state;
  uint8_t nb_add_bits;
  uint8_t nb_bits;
  uint32_t base_val;
} ZstdFseDEntry;

typedef struct {
  uint32_t table_log;
  ZstdFseDEntry entries[1 << 9];
} ZstdFseSeqDTable;

typedef struct {
  uint8_t symbol;
  uint8_t nb_bits;
} ZstdHufDEntry;

typedef struct {
  uint32_t table_log;
  int valid;
  ZstdHufDEntry entries[1 << 11];
} ZstdHufDTable;

typedef struct {
  int32_t max_window_log;
  size_t max_output_bytes;

  ZstdHufDTable huf_dtable;
  ZstdFseSeqDTable ll_dtable;
  ZstdFseSeqDTable of_dtable;
  ZstdFseSeqDTable ml_dtable;
  int fse_ready;
  uint32_t rep[3];

  uint8_t *lit_buf;
  size_t lit_cap;

  /* Streaming decoder input/history buffers */
  uint8_t *in_buf;
  size_t in_len;
  size_t in_cap;
  uint8_t *win_buf;
  size_t win_cap;
  size_t win_len;
  size_t frame_win_start;
  size_t window_size;
  int64_t frame_content_size;
  uint64_t decoded_in_frame;
  uint64_t total_decoded;
  uint64_t skip_remaining;
  int frame_started;
  int frame_has_checksum;
  int frame_done;
  int err_code;
  ZstdXxh64 xxh;
} ZstdDctxNative;

/* Match finder entry points (zstd_match.c) */
size_t zstd_match_fast(
    ZstdCctxNative *ctx, const uint8_t *base, size_t block_start,
    size_t block_end, size_t prefix_low, uint32_t hash_log, uint32_t min_match,
    uint32_t search_step, uint32_t virt_bias);
size_t zstd_match_dfast(
    ZstdCctxNative *ctx, const uint8_t *base, size_t block_start,
    size_t block_end, size_t prefix_low, uint32_t hash_log, uint32_t chain_log,
    uint32_t min_match, uint32_t virt_bias);
size_t zstd_match_row_lazy(
    ZstdCctxNative *ctx, const uint8_t *base, size_t block_start,
    size_t block_end, size_t prefix_low, uint32_t hash_log, uint32_t search_log,
    uint32_t min_match, int lazy2, uint32_t virt_bias);

/* Entropy encode & decode (zstd_entropy.c) */
uint32_t zstd_hist_count(uint32_t counts[256], const uint8_t *src, size_t len, uint32_t *max_sym_out);
size_t zstd_entropy_compress_block(
    ZstdCctxNative *ctx, const uint8_t *src, size_t block_size,
    uint8_t *dst, size_t dst_cap, ZstdStrategy strat);

int zstd_fse_read_ncount(const uint8_t *src, size_t src_len, int16_t *norm, uint32_t *max_sym, uint32_t *table_log);
int zstd_fse_build_seq_dtable(ZstdFseSeqDTable *dt, const int16_t *norm, uint32_t max_sym, uint32_t table_log, int is_ll, int is_ml, int is_of);
int zstd_fse_build_rle_seq_dtable(ZstdFseSeqDTable *dt, uint8_t symbol, int is_ll, int is_ml, int is_of);

int zstd_huf_decompress_section(
    const uint8_t *src, size_t src_len, ZstdHufDTable *huf_dt,
    uint8_t *lit_buf, size_t lit_cap, const uint8_t **lit_ptr_out,
    size_t *lit_len_out);

int32_t zstd_decompress_sequences(
    const uint8_t *src, size_t src_len,
    const uint8_t *lits, size_t lits_len,
    ZstdDctxNative *dctx,
    uint8_t *dst, size_t dst_cap, size_t out_pos, size_t window_limit,
    const uint8_t *history_base, size_t *out_written);

/* Sequence store helpers */
static inline void zstd_seq_reset(ZstdSeqStore *s) {
  s->seq_len = 0;
  s->lit_len = 0;
}

static inline void zstd_store_seq(
    ZstdSeqStore *s, const uint8_t *lit_ptr, size_t lit_len,
    uint32_t off_base, uint32_t ml_base) {
  if (lit_len > 0) {
    memcpy(s->lits + s->lit_len, lit_ptr, lit_len);
    s->lit_len += lit_len;
  }
  ZstdSeq *q = &s->seqs[s->seq_len++];
  q->off_base = off_base;
  q->lit_length = (uint32_t)lit_len;
  q->ml_base = ml_base;
}

static inline void zstd_update_rep(uint32_t rep[3], uint32_t off_base, int ll0) {
  if (off_base > 3U) {
    rep[2] = rep[1];
    rep[1] = rep[0];
    rep[0] = off_base - 3U;
  } else {
    uint32_t rep_code = off_base - 1U + (uint32_t)ll0;
    if (rep_code > 0U) {
      uint32_t current = (rep_code == 3U) ? (rep[0] - 1U) : rep[rep_code];
      rep[2] = (rep_code >= 2U) ? rep[1] : rep[2];
      rep[1] = rep[0];
      rep[0] = current;
    }
  }
}

#endif /* ANYDB_ZSTD_INTERNAL_H */
