///|
fn compress_bytes_block(
  cv : FixedArray[UInt32],
  cv_off : Int32,
  data : Bytes,
  off : Int32,
  len : Int32,
  counter : UInt64,
  flags : UInt32,
  out : FixedArray[UInt32],
  out_off : Int32,
  full_16 : Bool,
  scratch_m : FixedArray[UInt32],
) -> Unit {
  if len == @core.BLOCK_LEN {
    for i = 0; i < 16; i = i + 1 {
      scratch_m.unsafe_set(i, @buf.read_uint32_le(data, off + i * 4))
    }
  } else {
    let full_words = len >> 2
    for i = 0; i < full_words; i = i + 1 {
      scratch_m.unsafe_set(i, @buf.read_uint32_le(data, off + i * 4))
    }
    let rem = len & 3
    if full_words < 16 {
      let mut last_w = 0U
      for j = 0; j < rem; j = j + 1 {
        last_w = last_w |
          (data.unsafe_get(off + full_words * 4 + j).to_uint() << (j * 8))
      }
      scratch_m.unsafe_set(full_words, last_w)
      for i = full_words + 1; i < 16; i = i + 1 {
        scratch_m.unsafe_set(i, 0U)
      }
    }
  }
  @core.compress_words(
    cv,
    cv_off,
    scratch_m,
    0,
    counter,
    len.reinterpret_as_uint(),
    flags,
    out,
    out_off,
    full_16,
  )
}

///|
/// Compresses a single chunk (`0 <= len <= 1024`) from `data[off..off+len]` into `out_cv[out_off..+8]`,
/// optionally applying `ROOT` on the final block (for single-chunk inputs).
pub fn chunk_cv_scalar(
  data : Bytes,
  off : Int32,
  len : Int32,
  chunk_counter : UInt64,
  key_cv : FixedArray[UInt32],
  flags_extra : UInt32,
  out_cv : FixedArray[UInt32],
  out_off : Int32,
  is_root : Bool,
  scratch_m : FixedArray[UInt32],
) -> Unit {
  if len == 0 {
    for i = 0; i < 16; i = i + 1 {
      scratch_m.unsafe_set(i, 0U)
    }
    let fl = @core.CHUNK_START |
      @core.CHUNK_END |
      flags_extra |
      (if is_root { @core.ROOT } else { 0U })
    @core.compress_words(
      key_cv, 0, scratch_m, 0, chunk_counter, 0U, fl, out_cv, out_off, false,
    )
    return
  }
  let n_blocks = (len + @core.BLOCK_LEN - 1) / @core.BLOCK_LEN
  let cur_cv = FixedArray::makei(8, i => key_cv.unsafe_get(i))
  for b = 0; b < n_blocks; b = b + 1 {
    let boff = off + b * @core.BLOCK_LEN
    let blen = if b + 1 < n_blocks {
      @core.BLOCK_LEN
    } else {
      len - b * @core.BLOCK_LEN
    }
    let mut fl = flags_extra
    if b == 0 {
      fl = fl | @core.CHUNK_START
    }
    if b + 1 == n_blocks {
      fl = fl | @core.CHUNK_END
      if is_root {
        fl = fl | @core.ROOT
      }
      compress_bytes_block(
        cur_cv, 0, data, boff, blen, chunk_counter, fl, out_cv, out_off, false, scratch_m,
      )
    } else {
      compress_bytes_block(
        cur_cv, 0, data, boff, blen, chunk_counter, fl, cur_cv, 0, false, scratch_m,
      )
    }
  }
}

///|
/// Generic subtree hashing driver parameterizable over target SIMD 4-chunk and parent-pair kernels.
pub fn[Ctx] subtree_hash_common(
  data : Bytes,
  start : Int32,
  len : Int32,
  start_chunk : UInt64,
  key_cv : FixedArray[UInt32],
  flags_extra : UInt32,
  is_root : Bool,
  xof_len : Int32,
  ctx : Ctx,
  compress_4_chunks : (
    Bytes,
    Int32,
    UInt64,
    FixedArray[UInt32],
    UInt32,
    FixedArray[UInt32],
    Int32,
    Ctx,
    FixedArray[UInt32],
  ) -> Unit,
  compress_parents : (
    FixedArray[UInt32],
    Int32,
    FixedArray[UInt32],
    UInt32,
    FixedArray[UInt32],
    Ctx,
    FixedArray[UInt32],
  ) -> Unit,
) -> Bytes {
  let scratch_m = FixedArray::make(16, 0U)
  if len <= @core.BLOCK_LEN {
    if is_root && xof_len >= 0 {
      if len == @core.BLOCK_LEN {
        for i = 0; i < 16; i = i + 1 {
          scratch_m.unsafe_set(i, @buf.read_uint32_le(data, start + i * 4))
        }
      } else {
        let full_w = len >> 2
        for i = 0; i < full_w; i = i + 1 {
          scratch_m.unsafe_set(i, @buf.read_uint32_le(data, start + i * 4))
        }
        let rem = len & 3
        let mut last_w = 0U
        for j = 0; j < rem; j = j + 1 {
          last_w = last_w |
            (data.unsafe_get(start + full_w * 4 + j).to_uint() << (j * 8))
        }
        if full_w < 16 {
          scratch_m.unsafe_set(full_w, last_w)
        }
      }
      return @core.fill_xof_node(
        key_cv,
        0,
        scratch_m,
        0,
        len.reinterpret_as_uint(),
        @core.CHUNK_START | @core.CHUNK_END | flags_extra,
        xof_len,
      )
    }
    let out_cv = FixedArray::make(8, 0U)
    chunk_cv_scalar(
      data, start, len, start_chunk, key_cv, flags_extra, out_cv, 0, is_root, scratch_m,
    )
    return @core.cv_words_to_bytes(out_cv, 0)
  }

  if len <= @core.CHUNK_LEN {
    if is_root && xof_len >= 0 {
      let cur_cv = FixedArray::makei(8, i => key_cv.unsafe_get(i))
      let n_blocks = (len + @core.BLOCK_LEN - 1) / @core.BLOCK_LEN
      for b = 0; b < n_blocks - 1; b = b + 1 {
        let fl = flags_extra | (if b == 0 { @core.CHUNK_START } else { 0U })
        compress_bytes_block(
          cur_cv,
          0,
          data,
          start + b * @core.BLOCK_LEN,
          @core.BLOCK_LEN,
          start_chunk,
          fl,
          cur_cv,
          0,
          false,
          scratch_m,
        )
      }
      let last_off = start + (n_blocks - 1) * @core.BLOCK_LEN
      let last_len = len - (n_blocks - 1) * @core.BLOCK_LEN
      for i = 0; i < 16; i = i + 1 {
        scratch_m.unsafe_set(i, 0U)
      }
      let full_w = last_len >> 2
      for i = 0; i < full_w; i = i + 1 {
        scratch_m.unsafe_set(i, @buf.read_uint32_le(data, last_off + i * 4))
      }
      let rem = last_len & 3
      if rem > 0 {
        let mut last_w = 0U
        for j = 0; j < rem; j = j + 1 {
          last_w = last_w |
            (data.unsafe_get(last_off + full_w * 4 + j).to_uint() << (j * 8))
        }
        scratch_m.unsafe_set(full_w, last_w)
      }
      return @core.fill_xof_node(
        cur_cv,
        0,
        scratch_m,
        0,
        last_len.reinterpret_as_uint(),
        @core.CHUNK_END | flags_extra,
        xof_len,
      )
    }
    let out_cv = FixedArray::make(8, 0U)
    chunk_cv_scalar(
      data, start, len, start_chunk, key_cv, flags_extra, out_cv, 0, is_root, scratch_m,
    )
    return @core.cv_words_to_bytes(out_cv, 0)
  }

  let n_chunks = (len + @core.CHUNK_LEN - 1) / @core.CHUNK_LEN
  let stack = FixedArray::make(@core.STACK_MAX * 8, 0U)
  let mut sp = 0
  let batch_cvs = FixedArray::make(@core.BATCH_CHUNK * 8, 0U)
  let tmp_cvs = FixedArray::make((@core.BATCH_CHUNK / 2 + 1) * 8, 0U)
  let one_cv = FixedArray::make(8, 0U)
  let pair_tmp = FixedArray::make(16, 0U)
  let cur_tmp = FixedArray::make(8, 0U)
  let mut chunk_idx = 0
  let mut batch_cnt = 0UL

  while chunk_idx + @core.BATCH_CHUNK < n_chunks ||
        (
          chunk_idx + @core.BATCH_CHUNK == n_chunks &&
          len - chunk_idx * @core.CHUNK_LEN ==
          @core.BATCH_CHUNK * @core.CHUNK_LEN
        ) {
    for g = 0; g < @core.BATCH_CHUNK; g = g + 4 {
      compress_4_chunks(
        data,
        start + (chunk_idx + g) * @core.CHUNK_LEN,
        start_chunk + (chunk_idx + g).to_uint64(),
        key_cv,
        flags_extra,
        batch_cvs,
        g * 8,
        ctx,
        scratch_m,
      )
    }
    if n_chunks == @core.BATCH_CHUNK {
      let mut m = @core.BATCH_CHUNK
      while m > 2 {
        compress_parents(
          batch_cvs,
          m >> 1,
          key_cv,
          flags_extra,
          tmp_cvs,
          ctx,
          scratch_m,
        )
        m = m >> 1
        batch_cvs.unsafe_blit(0, tmp_cvs, 0, m * 8)
      }
      if is_root {
        if xof_len >= 0 {
          return @core.fill_xof_node(
            key_cv,
            0,
            batch_cvs,
            0,
            64U,
            @core.PARENT | flags_extra,
            xof_len,
          )
        }
        @core.compress_words(
          key_cv,
          0,
          batch_cvs,
          0,
          0UL,
          64U,
          @core.PARENT | @core.ROOT | flags_extra,
          one_cv,
          0,
          false,
        )
      } else {
        @core.compress_words(
          key_cv,
          0,
          batch_cvs,
          0,
          0UL,
          64U,
          @core.PARENT | flags_extra,
          one_cv,
          0,
          false,
        )
      }
      return @core.cv_words_to_bytes(one_cv, 0)
    }
    let has_more_after_batch = chunk_idx + @core.BATCH_CHUNK < n_chunks
    @core.reduce_batch_cvs(
      batch_cvs,
      @core.BATCH_CHUNK,
      key_cv,
      flags_extra,
      one_cv,
      0,
      ctx,
      scratch_m,
      tmp_cvs,
      compress_parents,
    )
    batch_cnt += 1UL
    sp = @core.stack_push_cv(
      stack, sp, one_cv, 0, batch_cnt, has_more_after_batch, key_cv, flags_extra,
      pair_tmp, cur_tmp,
    )
    chunk_idx += @core.BATCH_CHUNK
  }

  let mut total_chunks_pushed = chunk_idx.to_uint64()
  while chunk_idx + 4 <= n_chunks {
    let end_bytes = (chunk_idx + 4) * @core.CHUNK_LEN
    if end_bytes > len {
      break
    }
    compress_4_chunks(
      data,
      start + chunk_idx * @core.CHUNK_LEN,
      start_chunk + chunk_idx.to_uint64(),
      key_cv,
      flags_extra,
      batch_cvs,
      0,
      ctx,
      scratch_m,
    )
    for g = 0; g < 4; g = g + 1 {
      total_chunks_pushed += 1UL
      let has_more = chunk_idx + g + 1 < n_chunks
      sp = @core.stack_push_cv(
        stack,
        sp,
        batch_cvs,
        g * 8,
        total_chunks_pushed,
        has_more,
        key_cv,
        flags_extra,
        pair_tmp,
        cur_tmp,
      )
    }
    chunk_idx += 4
  }
  while chunk_idx < n_chunks {
    let coff = start + chunk_idx * @core.CHUNK_LEN
    let rem = len - chunk_idx * @core.CHUNK_LEN
    let clen = if rem > @core.CHUNK_LEN { @core.CHUNK_LEN } else { rem }
    chunk_cv_scalar(
      data,
      coff,
      clen,
      start_chunk + chunk_idx.to_uint64(),
      key_cv,
      flags_extra,
      one_cv,
      0,
      false,
      scratch_m,
    )
    total_chunks_pushed += 1UL
    let has_more = chunk_idx + 1 < n_chunks
    sp = @core.stack_push_cv(
      stack, sp, one_cv, 0, total_chunks_pushed, has_more, key_cv, flags_extra, pair_tmp,
      cur_tmp,
    )
    chunk_idx += 1
  }
  @core.finalize_cv_stack(stack, sp, key_cv, flags_extra, is_root, xof_len)
}
