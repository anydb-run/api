#include "zstd_internal.h"

static void dctx_finalize(void *ptr) {
  ZstdDctxNative *d = (ZstdDctxNative *)ptr;
  free(d->lit_buf);
  free(d->in_buf);
  free(d->win_buf);
}

static void dctx_reset_frame_tables(ZstdDctxNative *d) {
  d->huf_dtable.valid = 0;
  d->fse_ready = 0;
  d->rep[0] = 1U;
  d->rep[1] = 4U;
  d->rep[2] = 8U;
}

MOONBIT_FFI_EXPORT
int32_t zstd_cpu_features_c(void) {
  return zstd_cpu_features();
}

MOONBIT_FFI_EXPORT
ZstdDctxNative *zstd_dctx_new_c(int32_t max_window_log, int32_t max_output_bytes) {
  ZstdDctxNative *d = (ZstdDctxNative *)moonbit_make_external_object(
      dctx_finalize, sizeof(ZstdDctxNative));
  memset(d, 0, sizeof(ZstdDctxNative));
  d->max_window_log = max_window_log;
  d->max_output_bytes = max_output_bytes >= 0 ? (size_t)max_output_bytes : 0U;
  d->lit_cap = ZSTD_BLOCK_SIZE_MAX;
  d->lit_buf = (uint8_t *)malloc(d->lit_cap);
  if (!d->lit_buf) d->lit_cap = 0;
  dctx_reset_frame_tables(d);
  return d;
}

MOONBIT_FFI_EXPORT
void zstd_dctx_set_limits_c(ZstdDctxNative *d, int32_t max_window_log, int32_t max_output_bytes) {
  d->max_window_log = max_window_log;
  d->max_output_bytes = max_output_bytes >= 0 ? (size_t)max_output_bytes : 0U;
}

static int parse_header_c(
    const uint8_t *src, size_t len, size_t max_win_bytes, size_t max_out_bytes,
    size_t *hdr_len_out, size_t *win_sz_out, int64_t *fcs_out, int *csum_out) {
  if (len < 5) return ZSTD_ERR_CORRUPT_DATA;
  uint32_t magic = zstd_read_le32(src);
  if (magic != ZSTD_MAGIC_NUM) return ZSTD_ERR_CORRUPT_DATA;
  uint8_t fhd = src[4];
  if (fhd & 0x08U) return ZSTD_ERR_CORRUPT_DATA;
  uint32_t fcs_flag = (fhd >> 6) & 3U;
  int single_seg = (fhd & 0x20U) != 0;
  int has_csum = (fhd & 0x04U) != 0;
  uint32_t did_flag = fhd & 3U;

  size_t pos = 5;
  size_t raw_win = 0;
  if (!single_seg) {
    if (pos >= len) return ZSTD_ERR_CORRUPT_DATA;
    uint8_t wd = src[pos++];
    uint32_t exp = wd >> 3;
    uint32_t mant = wd & 7U;
    if (10U + exp > 31U) return ZSTD_ERR_WINDOW_TOO_LARGE;
    size_t base = (size_t)1ULL << (10U + exp);
    raw_win = base + (base >> 3) * mant;
  }

  static const size_t did_sizes[4] = { 0, 1, 2, 4 };
  size_t did_len = did_sizes[did_flag];
  if (pos + did_len > len) return ZSTD_ERR_CORRUPT_DATA;
  uint32_t dict_id = 0U;
  if (did_len == 1U) dict_id = src[pos];
  else if (did_len == 2U) dict_id = zstd_read_le16(src + pos);
  else if (did_len == 4U) dict_id = zstd_read_le32(src + pos);
  if (dict_id != 0U) return ZSTD_ERR_UNSUPPORTED;
  pos += did_len;

  size_t fcs_len = (fcs_flag == 0) ? (single_seg ? 1 : 0)
                   : (fcs_flag == 1 ? 2 : (fcs_flag == 2 ? 4 : 8));
  if (pos + fcs_len > len) return ZSTD_ERR_CORRUPT_DATA;

  int64_t fcs = -1;
  if (fcs_len == 1) fcs = src[pos];
  else if (fcs_len == 2) fcs = (int64_t)zstd_read_le16(src + pos) + 256LL;
  else if (fcs_len == 4) fcs = (int64_t)zstd_read_le32(src + pos);
  else if (fcs_len == 8) {
    uint64_t u = zstd_read_le64(src + pos);
    if (u > (uint64_t)max_out_bytes || u > (uint64_t)INT64_MAX) return ZSTD_ERR_OUTPUT_TOO_LARGE;
    fcs = (int64_t)u;
  }
  pos += fcs_len;

  size_t win_sz = single_seg ? (fcs >= 0 ? (size_t)fcs : 0U) : raw_win;
  if (win_sz > max_win_bytes) return ZSTD_ERR_WINDOW_TOO_LARGE;
  if (fcs >= 0 && (size_t)fcs > max_out_bytes) return ZSTD_ERR_OUTPUT_TOO_LARGE;

  *hdr_len_out = pos;
  *win_sz_out = win_sz;
  *fcs_out = fcs;
  *csum_out = has_csum;
  return 0;
}

MOONBIT_FFI_EXPORT
int32_t zstd_decompress_probe_c(
    ZstdDctxNative *d, const uint8_t *src, int32_t src_off, int32_t src_len) {
  if (src_len < 0) return ZSTD_ERR_CORRUPT_DATA;
  const uint8_t *in = src + src_off;
  size_t rem = (size_t)src_len;
  size_t max_win = (size_t)1ULL << d->max_window_log;
  int64_t total_fcs = 0;

  while (rem > 0) {
    if (rem < 4) return ZSTD_ERR_CORRUPT_DATA;
    uint32_t magic = zstd_read_le32(in);
    if ((magic & ZSTD_SKIPPABLE_MASK) == ZSTD_SKIPPABLE_START) {
      if (rem < 8) return ZSTD_ERR_CORRUPT_DATA;
      uint32_t skip_len = zstd_read_le32(in + 4);
      size_t total_skip = (size_t)8U + (size_t)skip_len;
      if ((uint64_t)8U + (uint64_t)skip_len > (uint64_t)rem) return ZSTD_ERR_CORRUPT_DATA;
      in += total_skip;
      rem -= total_skip;
      continue;
    }
    size_t hlen = 0, wsz = 0;
    int64_t fcs = -1;
    int csum = 0;
    int r = parse_header_c(in, rem, max_win, d->max_output_bytes, &hlen, &wsz, &fcs, &csum);
    if (r < 0) return r;
    if (fcs < 0) return -1000; /* unknown content size, stream into buffer */
    total_fcs += fcs;
    if ((size_t)total_fcs > d->max_output_bytes) return ZSTD_ERR_OUTPUT_TOO_LARGE;
    break; /* single frame common probe */
  }
  return (int32_t)total_fcs;
}

MOONBIT_FFI_EXPORT
int32_t zstd_decompress_into_c(
    ZstdDctxNative *d,
    const uint8_t *src, int32_t src_off, int32_t src_len,
    uint8_t *dst, int32_t dst_off, int32_t dst_cap) {
  if (src_len < 0 || dst_cap < 0) return ZSTD_ERR_INVALID_CONFIG;
  if (!d->lit_buf) return ZSTD_ERR_GENERIC;
  const uint8_t *in = src + src_off;
  size_t rem = (size_t)src_len;
  uint8_t *out = dst + dst_off;
  size_t cap = (size_t)dst_cap;
  if (cap > d->max_output_bytes) cap = d->max_output_bytes;
  size_t max_win = (size_t)1ULL << d->max_window_log;
  size_t total_op = 0;

  while (rem > 0) {
    if (rem < 4) return ZSTD_ERR_CORRUPT_DATA;
    uint32_t magic = zstd_read_le32(in);
    if ((magic & ZSTD_SKIPPABLE_MASK) == ZSTD_SKIPPABLE_START) {
      if (rem < 8) return ZSTD_ERR_CORRUPT_DATA;
      uint32_t skip_len = zstd_read_le32(in + 4);
      size_t total_skip = (size_t)8U + (size_t)skip_len;
      if ((uint64_t)8U + (uint64_t)skip_len > (uint64_t)rem) return ZSTD_ERR_CORRUPT_DATA;
      in += total_skip;
      rem -= total_skip;
      continue;
    }

    size_t hlen = 0, win_sz = 0;
    int64_t fcs = -1;
    int has_csum = 0;
    int err = parse_header_c(in, rem, max_win, d->max_output_bytes - total_op,
                             &hlen, &win_sz, &fcs, &has_csum);
    if (err < 0) return err;
    in += hlen;
    rem -= hlen;

    dctx_reset_frame_tables(d);
    size_t frame_start = total_op;
    size_t block_max = (win_sz > 0 && win_sz < ZSTD_BLOCK_SIZE_MAX) ? win_sz : ZSTD_BLOCK_SIZE_MAX;
    size_t eff_win = win_sz > 0 ? win_sz : 1U;
    int last_block = 0;

    while (!last_block) {
      if (rem < 3) return ZSTD_ERR_CORRUPT_DATA;
      uint32_t bh = zstd_read_le24(in);
      in += 3; rem -= 3;
      last_block = (int)(bh & 1U);
      uint32_t btype = (bh >> 1) & 3U;
      size_t bsize = bh >> 3;

      if (btype == ZSTD_BLOCK_RAW) {
        if (bsize > block_max || bsize > rem) return ZSTD_ERR_CORRUPT_DATA;
        if (bsize > d->max_output_bytes - total_op) return ZSTD_ERR_OUTPUT_TOO_LARGE;
        if (bsize > (size_t)dst_cap - total_op) return ZSTD_ERR_DST_TOO_SMALL;
        if (bsize > 0) memcpy(out + total_op, in, bsize);
        total_op += bsize;
        in += bsize; rem -= bsize;
      } else if (btype == ZSTD_BLOCK_RLE) {
        if (bsize > block_max || rem < 1) return ZSTD_ERR_CORRUPT_DATA;
        if (bsize > d->max_output_bytes - total_op) return ZSTD_ERR_OUTPUT_TOO_LARGE;
        if (bsize > (size_t)dst_cap - total_op) return ZSTD_ERR_DST_TOO_SMALL;
        memset(out + total_op, in[0], bsize);
        total_op += bsize;
        in += 1; rem -= 1;
      } else if (btype == ZSTD_BLOCK_COMPRESSED) {
        if (bsize > block_max || bsize > rem) return ZSTD_ERR_CORRUPT_DATA;
        const uint8_t *lits = NULL;
        size_t lits_len = 0;
        int lused = zstd_huf_decompress_section(
            in, bsize, &d->huf_dtable, d->lit_buf, d->lit_cap, &lits, &lits_len);
        if (lused < 0) return lused;
        size_t written = 0;
        int sr = zstd_decompress_sequences(
            in + lused, bsize - (size_t)lused, lits, lits_len, d,
            out, cap, total_op, eff_win, out + frame_start, &written);
        if (sr == ZSTD_ERR_DST_TOO_SMALL) {
          return ((size_t)dst_cap >= d->max_output_bytes)
              ? ZSTD_ERR_OUTPUT_TOO_LARGE
              : ZSTD_ERR_DST_TOO_SMALL;
        }
        if (sr < 0) return sr;
        if (written > block_max) return ZSTD_ERR_CORRUPT_DATA;
        total_op += written;
        in += bsize; rem -= bsize;
      } else {
        return ZSTD_ERR_CORRUPT_DATA;
      }
    }

    size_t frame_out_len = total_op - frame_start;
    if (fcs >= 0 && (size_t)fcs != frame_out_len) return ZSTD_ERR_CORRUPT_DATA;
    if (has_csum) {
      if (rem < 4) return ZSTD_ERR_CORRUPT_DATA;
      uint32_t expected = zstd_read_le32(in);
      uint32_t actual = (uint32_t)zstd_xxh64_oneshot(out + frame_start, frame_out_len, 0ULL);
      if (expected != actual) return ZSTD_ERR_CHECKSUM;
      in += 4; rem -= 4;
    }
  }
  return (int32_t)total_op;
}

/* ========================================================================= */
/* Streaming Decompressor (Incremental Input Push + Ring History Buffer)     */
/* ========================================================================= */

MOONBIT_FFI_EXPORT
void zstd_dstream_reset_c(ZstdDctxNative *d, int32_t max_window_log, int32_t max_output_bytes) {
  d->max_window_log = max_window_log;
  d->max_output_bytes = max_output_bytes >= 0 ? (size_t)max_output_bytes : 0U;
  d->in_len = 0;
  d->win_len = 0;
  d->frame_win_start = 0;
  d->window_size = 0;
  d->frame_content_size = -1;
  d->decoded_in_frame = 0;
  d->total_decoded = 0;
  d->skip_remaining = 0;
  d->frame_started = 0;
  d->frame_has_checksum = 0;
  d->frame_done = 0;
  d->err_code = 0;
  dctx_reset_frame_tables(d);
  zstd_xxh64_init(&d->xxh, 0ULL);
}

static int dstream_append_in(ZstdDctxNative *d, const uint8_t *src, size_t len) {
  if (len == 0) return 1;
  if (d->in_len + len > d->in_cap) {
    size_t ncap = d->in_cap ? d->in_cap * 2U : 16384U;
    while (ncap < d->in_len + len) ncap *= 2U;
    uint8_t *nb = (uint8_t *)realloc(d->in_buf, ncap);
    if (!nb) return 0;
    d->in_buf = nb;
    d->in_cap = ncap;
  }
  memcpy(d->in_buf + d->in_len, src, len);
  d->in_len += len;
  return 1;
}

static int dstream_ensure_win(ZstdDctxNative *d, size_t extra) {
  size_t need = d->win_len + extra;
  if (need <= d->win_cap) return 1;
  size_t ncap = d->win_cap ? d->win_cap * 2U : (extra + 65536U);
  while (ncap < need) ncap *= 2U;
  uint8_t *nb = (uint8_t *)realloc(d->win_buf, ncap);
  if (!nb) return 0;
  d->win_buf = nb;
  d->win_cap = ncap;
  return 1;
}

MOONBIT_FFI_EXPORT
int32_t zstd_dstream_push_c(
    ZstdDctxNative *d, const uint8_t *src, int32_t src_off, int32_t src_len) {
  if (d->err_code < 0) return d->err_code;
  if (src_len < 0) return (d->err_code = ZSTD_ERR_INVALID_CONFIG);
  if (!d->lit_buf) return (d->err_code = ZSTD_ERR_GENERIC);

  const uint8_t *in_ptr = src + src_off;
  size_t in_rem = (size_t)src_len;
  if (d->in_len == 0 && d->skip_remaining > 0ULL) {
    if (d->skip_remaining <= (uint64_t)in_rem) {
      size_t adv = (size_t)d->skip_remaining;
      in_ptr += adv;
      in_rem -= adv;
      d->skip_remaining = 0ULL;
    } else {
      d->skip_remaining -= (uint64_t)in_rem;
      return 0;
    }
  }
  if (!dstream_append_in(d, in_ptr, in_rem)) return (d->err_code = ZSTD_ERR_GENERIC);

  size_t consumed = 0;
  size_t out_ready_start = d->win_len;
  size_t max_win = (size_t)1ULL << d->max_window_log;

  while (consumed < d->in_len) {
    const uint8_t *p = d->in_buf + consumed;
    size_t rem = d->in_len - consumed;

    if (!d->frame_started) {
      if (rem < 4) break;
      uint32_t magic = zstd_read_le32(p);
      if ((magic & ZSTD_SKIPPABLE_MASK) == ZSTD_SKIPPABLE_START) {
        if (rem < 8) break;
        uint32_t skip = zstd_read_le32(p + 4);
        consumed += 8;
        size_t avail = rem - 8;
        if ((uint64_t)skip <= (uint64_t)avail) {
          consumed += (size_t)skip;
        } else {
          d->skip_remaining = (uint64_t)skip - (uint64_t)avail;
          consumed += avail;
        }
        continue;
      }
      if (rem < 5) break;
      size_t hlen = 0, wsz = 0;
      int64_t fcs = -1;
      int csum = 0;
      size_t rem_out = (d->total_decoded <= d->max_output_bytes)
          ? (size_t)(d->max_output_bytes - d->total_decoded)
          : 0U;
      int r = parse_header_c(p, rem, max_win, rem_out, &hlen, &wsz, &fcs, &csum);
      if (r == ZSTD_ERR_CORRUPT_DATA && rem < 18U) {
        if (magic == ZSTD_MAGIC_NUM && !(p[4] & 0x08U)) break;
      }
      if (r < 0) return (d->err_code = r);
      consumed += hlen;
      d->window_size = wsz > 0 ? wsz : 1U;
      d->frame_content_size = fcs;
      d->frame_has_checksum = csum;
      d->decoded_in_frame = 0;
      d->frame_win_start = d->win_len;
      d->frame_started = 1;
      d->frame_done = 0;
      dctx_reset_frame_tables(d);
      zstd_xxh64_init(&d->xxh, 0ULL);
      continue;
    }

    if (d->frame_done) {
      if (d->frame_has_checksum) {
        if (rem < 4) break;
        uint32_t exp = zstd_read_le32(p);
        uint32_t act = (uint32_t)zstd_xxh64_digest(&d->xxh);
        if (exp != act) return (d->err_code = ZSTD_ERR_CHECKSUM);
        consumed += 4;
      }
      if (d->frame_content_size >= 0 && (uint64_t)d->frame_content_size != d->decoded_in_frame) {
        return (d->err_code = ZSTD_ERR_CORRUPT_DATA);
      }
      d->frame_started = 0;
      d->frame_done = 0;
      continue;
    }

    if (rem < 3) break;
    uint32_t bh = zstd_read_le24(p);
    int last_block = (int)(bh & 1U);
    uint32_t btype = (bh >> 1) & 3U;
    size_t bsize = bh >> 3;
    size_t block_max = (d->window_size < ZSTD_BLOCK_SIZE_MAX) ? d->window_size : ZSTD_BLOCK_SIZE_MAX;

    size_t need_in = (btype == ZSTD_BLOCK_RLE) ? 4U : (3U + bsize);
    if (btype != ZSTD_BLOCK_RAW && btype != ZSTD_BLOCK_RLE && btype != ZSTD_BLOCK_COMPRESSED) {
      return (d->err_code = ZSTD_ERR_CORRUPT_DATA);
    }
    if (bsize > block_max) {
      return (d->err_code = ZSTD_ERR_CORRUPT_DATA);
    }
    if (rem < need_in) break;

    if (!dstream_ensure_win(d, block_max)) return (d->err_code = ZSTD_ERR_GENERIC);
    size_t rem_limit = (d->total_decoded <= d->max_output_bytes)
        ? (size_t)(d->max_output_bytes - d->total_decoded)
        : 0U;
    size_t block_written = 0;
    if (btype == ZSTD_BLOCK_RAW) {
      if (bsize > rem_limit) return (d->err_code = ZSTD_ERR_OUTPUT_TOO_LARGE);
      if (bsize > 0) memcpy(d->win_buf + d->win_len, p + 3, bsize);
      block_written = bsize;
    } else if (btype == ZSTD_BLOCK_RLE) {
      if (bsize > rem_limit) return (d->err_code = ZSTD_ERR_OUTPUT_TOO_LARGE);
      memset(d->win_buf + d->win_len, p[3], bsize);
      block_written = bsize;
    } else {
      const uint8_t *lits = NULL;
      size_t lits_len = 0;
      int lused = zstd_huf_decompress_section(
          p + 3, bsize, &d->huf_dtable, d->lit_buf, d->lit_cap, &lits, &lits_len);
      if (lused < 0) return (d->err_code = lused);
      size_t block_cap = block_max < rem_limit ? block_max : rem_limit;
      size_t max_bcap = d->win_len + block_cap;
      int sr = zstd_decompress_sequences(
          p + 3 + lused, bsize - (size_t)lused, lits, lits_len, d,
          d->win_buf, max_bcap, d->win_len, d->window_size,
          d->win_buf + d->frame_win_start, &block_written);
      if (sr == ZSTD_ERR_DST_TOO_SMALL) {
        return (d->err_code = (rem_limit < block_max) ? ZSTD_ERR_OUTPUT_TOO_LARGE : ZSTD_ERR_CORRUPT_DATA);
      }
      if (sr < 0) return (d->err_code = sr);
      if (block_written > block_max) return (d->err_code = ZSTD_ERR_CORRUPT_DATA);
    }

    if (d->frame_has_checksum && block_written > 0) {
      zstd_xxh64_update(&d->xxh, d->win_buf + d->win_len, block_written);
    }
    d->win_len += block_written;
    d->decoded_in_frame += block_written;
    d->total_decoded += block_written;
    consumed += need_in;
    if (last_block) d->frame_done = 1;
  }

  if (consumed > 0) {
    size_t keep = d->in_len - consumed;
    if (keep > 0) memmove(d->in_buf, d->in_buf + consumed, keep);
    d->in_len = keep;
  }

  /* Note trailing 4-byte checksum if frame_done happened at end of buffer */
  if (d->frame_started && d->frame_done && !d->frame_has_checksum) {
    if (d->frame_content_size >= 0 && (uint64_t)d->frame_content_size != d->decoded_in_frame) {
      return (d->err_code = ZSTD_ERR_CORRUPT_DATA);
    }
    d->frame_started = 0;
    d->frame_done = 0;
  }

  return (int32_t)(d->win_len - out_ready_start);
}

MOONBIT_FFI_EXPORT
int32_t zstd_dstream_take_out_c(
    ZstdDctxNative *d, int32_t ready_len, uint8_t *dst, int32_t dst_off, int32_t dst_cap) {
  if (ready_len < 0 || ready_len > dst_cap || (size_t)ready_len > d->win_len) {
    return ZSTD_ERR_DST_TOO_SMALL;
  }
  size_t ready = (size_t)ready_len;
  size_t start = d->win_len - ready;
  if (ready > 0) memcpy(dst + dst_off, d->win_buf + start, ready);

  /* Compact win_buf keeping at most d->window_size trailing bytes */
  size_t keep_win = d->window_size > 0 ? d->window_size : 1U;
  if (d->win_len > keep_win) {
    size_t drop = d->win_len - keep_win;
    memmove(d->win_buf, d->win_buf + drop, keep_win);
    d->win_len = keep_win;
    d->frame_win_start = (d->frame_win_start > drop) ? (d->frame_win_start - drop) : 0U;
  }
  return (int32_t)ready;
}

MOONBIT_FFI_EXPORT
int32_t zstd_dstream_finish_c(ZstdDctxNative *d) {
  if (d->err_code < 0) return d->err_code;
  if (d->frame_started && d->frame_done && d->frame_has_checksum) {
    if (d->in_len < 4) return ZSTD_ERR_CORRUPT_DATA;
    uint32_t exp = zstd_read_le32(d->in_buf);
    uint32_t act = (uint32_t)zstd_xxh64_digest(&d->xxh);
    if (exp != act) return ZSTD_ERR_CHECKSUM;
    size_t keep = d->in_len - 4;
    if (keep > 0) memmove(d->in_buf, d->in_buf + 4, keep);
    d->in_len = keep;
    if (d->frame_content_size >= 0 && (uint64_t)d->frame_content_size != d->decoded_in_frame) {
      return ZSTD_ERR_CORRUPT_DATA;
    }
    d->frame_started = 0;
    d->frame_done = 0;
  }
  if (d->frame_started || d->in_len > 0 || d->skip_remaining > 0ULL) return ZSTD_ERR_CORRUPT_DATA;
  return 0;
}
