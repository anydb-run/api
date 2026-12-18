// Incremental streaming BLAKE3 Hasher with optional 1 MiB (or power-of-2 MiB) block callbacks & XOF support

///|
/// Incremental BLAKE3 hasher supporting streaming updates, key/derive-key modes, XOF, and per-block callbacks.
pub struct Hasher {
  priv block_size : Int32
  priv chunks_per_block : Int32
  priv key_cv : FixedArray[UInt32]
  priv flags_extra : UInt32
  priv chunk_buf : FixedArray[Byte]
  priv mut chunk_buf_len : Int32
  priv chunk_cv : FixedArray[UInt32]
  priv mut chunk_compressed_blocks : Int32
  priv mut total_chunks : UInt64
  priv stack : FixedArray[UInt32]
  priv mut sp : Int32
  priv mut block_sp : Int32
  priv mut block_items : UInt64
  priv mut cur_block_bytes : Int32
  priv mut total_bytes : Int64
  priv mut cur_block_start : Int64
  priv has_callback : Bool
  priv on_block : (Int64, Int32, Bytes) -> Unit
  priv merger : Merger
  priv scratch_m : FixedArray[UInt32]
  priv pair_tmp : FixedArray[UInt32]
  priv cur_tmp : FixedArray[UInt32]
}

///|
fn make_hasher_base(
  key_cv : FixedArray[UInt32],
  flags_extra : UInt32,
  block_size : Int32,
  has_callback : Bool,
  on_block : (Int64, Int32, Bytes) -> Unit,
) -> Hasher raise Blake3Error {
  check_block_size(block_size)
  let init_cv = FixedArray::makei(8, i => key_cv.unsafe_get(i))
  {
    block_size,
    chunks_per_block: block_size / CHUNK_LEN,
    key_cv,
    flags_extra,
    chunk_buf: FixedArray::make(CHUNK_LEN, b'\x00'),
    chunk_buf_len: 0,
    chunk_cv: init_cv,
    chunk_compressed_blocks: 0,
    total_chunks: 0UL,
    stack: FixedArray::make(@core.STACK_MAX * 8, 0U),
    sp: 0,
    block_sp: 0,
    block_items: 0UL,
    cur_block_bytes: 0,
    total_bytes: 0L,
    cur_block_start: 0L,
    has_callback,
    on_block,
    merger: Merger(),
    scratch_m: FixedArray::make(16, 0U),
    pair_tmp: FixedArray::make(16, 0U),
    cur_tmp: FixedArray::make(8, 0U),
  }
}

///|
/// Creates a standard incremental BLAKE3 hasher.
pub fn Hasher::Hasher(
  block_size~ : Int32 = MIN_SIZE,
) -> Hasher raise Blake3Error {
  make_hasher_base(@core.make_iv_cv(), 0U, block_size, false, (_o, _l, _h) => ())
}

///|
/// Creates a keyed incremental BLAKE3 hasher from a 32-byte secret key.
pub fn Hasher::keyed(
  key : BytesView,
  block_size~ : Int32 = MIN_SIZE,
) -> Hasher raise Blake3Error {
  if key.length() != KEY_LEN {
    raise InvalidLength
  }
  make_hasher_base(parse_key_cv(key), @core.KEYED_HASH, block_size, false, (
    _o,
    _l,
    _h,
  ) => ())
}

///|
/// Creates a key-derivation incremental BLAKE3 hasher from `context`.
pub fn Hasher::derive_key(
  context : StringView,
  block_size~ : Int32 = MIN_SIZE,
) -> Hasher raise Blake3Error {
  let ctx_bytes = encode_utf8(context)
  let ctx_hash = @imp.subtree_hash_impl(
    ctx_bytes,
    0,
    ctx_bytes.length(),
    0UL,
    @core.make_iv_cv(),
    @core.DERIVE_KEY_CONTEXT,
    true,
    -1,
  )
  make_hasher_base(
    parse_key_cv(ctx_hash),
    @core.DERIVE_KEY_MATERIAL,
    block_size,
    false,
    (_o, _l, _h) => (),
  )
}

///|
/// Creates an incremental BLAKE3 hasher invoking `on_block(offset, len, hash)` after every
/// completed block of size `block_size` (default `1 MiB`) and for any non-empty trailing block.
pub fn Hasher::with_callback(
  on_block : (Int64, Int32, Bytes) -> Unit,
  block_size~ : Int32 = MIN_SIZE,
) -> Hasher raise Blake3Error {
  make_hasher_base(@core.make_iv_cv(), 0U, block_size, true, on_block)
}

///|
/// Returns the cumulative number of input bytes hashed so far.
pub fn Hasher::count(self : Hasher) -> Int64 {
  self.total_bytes
}

///|
/// Returns `true` if no bytes have been pushed yet.
pub fn Hasher::is_empty(self : Hasher) -> Bool {
  self.total_bytes == 0L
}

///|
/// Resets the hasher state to process a new input stream.
pub fn Hasher::reset(self : Hasher) -> Unit {
  self.chunk_buf_len = 0
  self.chunk_cv.unsafe_blit(0, self.key_cv, 0, 8)
  self.chunk_compressed_blocks = 0
  self.total_chunks = 0UL
  self.sp = 0
  self.block_sp = 0
  self.block_items = 0UL
  self.cur_block_bytes = 0
  self.total_bytes = 0L
  self.cur_block_start = 0L
  self.merger.reset()
}

///|
fn Hasher::chunk_compress_block(
  self : Hasher,
  data : FixedArray[Byte],
  off : Int32,
  len : Int32,
  extra_flags : UInt32,
  out_cv : FixedArray[UInt32],
) -> Unit {
  let full_w = len >> 2
  for i = 0; i < 16; i = i + 1 {
    self.scratch_m.unsafe_set(i, 0U)
  }
  for i = 0; i < full_w; i = i + 1 {
    self.scratch_m.unsafe_set(
      i,
      @buf.fixedarray_read_uint32_le(data, off + i * 4),
    )
  }
  let rem = len & 3
  if rem > 0 {
    let mut lw = 0U
    for j = 0; j < rem; j = j + 1 {
      lw = lw | (data.unsafe_get(off + full_w * 4 + j).to_uint() << (j * 8))
    }
    self.scratch_m.unsafe_set(full_w, lw)
  }
  let fl = self.flags_extra |
    extra_flags |
    (if self.chunk_compressed_blocks == 0 { @core.CHUNK_START } else { 0U })
  @core.compress_words(
    self.chunk_cv,
    0,
    self.scratch_m,
    0,
    self.total_chunks,
    len.reinterpret_as_uint(),
    fl,
    out_cv,
    0,
    false,
  )
  self.chunk_compressed_blocks += 1
}

///|
fn Hasher::push_subtree_cv_words(
  self : Hasher,
  chunk_count : Int32,
  cv : FixedArray[UInt32],
) -> Unit {
  let c = chunk_count.to_uint64()
  self.total_chunks += c
  if self.has_callback {
    self.block_items += c
    self.block_sp = @core.stack_push_cv(
      self.stack,
      self.block_sp,
      cv,
      0,
      self.block_items / c,
      true,
      self.key_cv,
      self.flags_extra,
      self.pair_tmp,
      self.cur_tmp,
    )
    if self.block_items.to_int() == self.chunks_per_block {
      let cv_b = @core.cv_words_to_bytes(self.stack, 0)
      (self.on_block)(self.cur_block_start, self.block_size, cv_b)
      self.merger.push(cv_b) catch {
        _ => ()
      }
      self.block_sp = 0
      self.block_items = 0UL
      self.cur_block_start += self.block_size.to_int64()
      self.cur_block_bytes = 0
    }
  } else {
    self.sp = @core.stack_push_cv(
      self.stack,
      self.sp,
      cv,
      0,
      self.total_chunks / c,
      true,
      self.key_cv,
      self.flags_extra,
      self.pair_tmp,
      self.cur_tmp,
    )
  }
}

///|
fn Hasher::push_completed_chunk_cv(
  self : Hasher,
  cv : FixedArray[UInt32],
) -> Unit {
  self.push_subtree_cv_words(1, cv)
}

///|
/// Feeds `data` (`Bytes` or `BytesView`) into the incremental hasher.
pub fn Hasher::update(self : Hasher, data : BytesView) -> Unit {
  self.update_bytes(data.data(), data.start_offset(), data.length())
}

///|
fn Hasher::update_bytes(
  self : Hasher,
  data : Bytes,
  start : Int32,
  len : Int32,
) -> Unit {
  if len <= 0 {
    return
  }
  self.total_bytes += len.to_int64()
  let mut pos = start
  let end = start + len
  while pos < end {
    if self.chunk_buf_len == CHUNK_LEN {
      // Flush complete 1024-byte buffered chunk when more bytes follow
      for b = 0; b < 15; b = b + 1 {
        self.chunk_compress_block(
          self.chunk_buf,
          b * @core.BLOCK_LEN,
          @core.BLOCK_LEN,
          0U,
          self.chunk_cv,
        )
      }
      let out_cv = FixedArray::make(8, 0U)
      self.chunk_compress_block(
        self.chunk_buf,
        15 * @core.BLOCK_LEN,
        @core.BLOCK_LEN,
        @core.CHUNK_END,
        out_cv,
      )
      self.push_completed_chunk_cv(out_cv)
      self.chunk_buf_len = 0
      self.chunk_compressed_blocks = 0
      self.chunk_cv.unsafe_blit(0, self.key_cv, 0, 8)
    }
    if self.chunk_buf_len == 0 && end - pos > 8192 {
      let batch_64 = @core.BATCH_CHUNK * CHUNK_LEN
      let out_cv = FixedArray::make(8, 0U)
      while (self.total_chunks & 63UL) == 0UL && end - pos > batch_64 {
        let sub_b = @imp.subtree_hash_impl(
          data,
          pos,
          batch_64,
          self.total_chunks,
          self.key_cv,
          self.flags_extra,
          false,
          -1,
        )
        bytes_to_cv_words(sub_b, out_cv, 0)
        self.cur_block_bytes += batch_64
        self.push_subtree_cv_words(@core.BATCH_CHUNK, out_cv)
        pos += batch_64
      }
      while (self.total_chunks & 7UL) == 0UL && end - pos > 8192 {
        let sub_b = @imp.subtree_hash_impl(
          data,
          pos,
          8192,
          self.total_chunks,
          self.key_cv,
          self.flags_extra,
          false,
          -1,
        )
        bytes_to_cv_words(sub_b, out_cv, 0)
        self.cur_block_bytes += 8192
        self.push_subtree_cv_words(8, out_cv)
        pos += 8192
      }
    }
    let space = CHUNK_LEN - self.chunk_buf_len
    let take = if end - pos < space { end - pos } else { space }
    self.chunk_buf.blit_from_bytes(self.chunk_buf_len, data, pos, take)
    self.chunk_buf_len += take
    self.cur_block_bytes += take
    pos += take
  }
}

///|
fn Hasher::finalize_chunk_root_or_cv(
  self : Hasher,
  out_cv : FixedArray[UInt32],
  is_root : Bool,
  xof_len : Int32,
) -> Bytes? {
  let clen = self.chunk_buf_len
  let cur = FixedArray::makei(8, i => self.key_cv.unsafe_get(i))
  let mut blk = 0
  let n_blocks = if clen == 0 {
    1
  } else {
    (clen + @core.BLOCK_LEN - 1) / @core.BLOCK_LEN
  }
  for b = 0; b < n_blocks - 1; b = b + 1 {
    let off = b * @core.BLOCK_LEN
    for i = 0; i < 16; i = i + 1 {
      self.scratch_m.unsafe_set(
        i,
        @buf.fixedarray_read_uint32_le(self.chunk_buf, off + i * 4),
      )
    }
    let fl = self.flags_extra | (if blk == 0 { @core.CHUNK_START } else { 0U })
    @core.compress_words(
      cur,
      0,
      self.scratch_m,
      0,
      self.total_chunks,
      64U,
      fl,
      cur,
      0,
      false,
    )
    blk += 1
  }
  let last_off = (n_blocks - 1) * @core.BLOCK_LEN
  let last_len = if clen == 0 { 0 } else { clen - last_off }
  for i = 0; i < 16; i = i + 1 {
    self.scratch_m.unsafe_set(i, 0U)
  }
  let full_w = last_len >> 2
  for i = 0; i < full_w; i = i + 1 {
    self.scratch_m.unsafe_set(
      i,
      @buf.fixedarray_read_uint32_le(self.chunk_buf, last_off + i * 4),
    )
  }
  let rem = last_len & 3
  if rem > 0 {
    let mut lw = 0U
    for j = 0; j < rem; j = j + 1 {
      lw = lw |
        (
          self.chunk_buf.unsafe_get(last_off + full_w * 4 + j).to_uint() <<
          (j * 8)
        )
    }
    self.scratch_m.unsafe_set(full_w, lw)
  }
  let fl = self.flags_extra |
    @core.CHUNK_END |
    (if blk == 0 { @core.CHUNK_START } else { 0U })
  if is_root && xof_len >= 0 {
    return Some(
      @core.fill_xof_node(
        cur,
        0,
        self.scratch_m,
        0,
        last_len.reinterpret_as_uint(),
        fl,
        xof_len,
      ),
    )
  }
  @core.compress_words(
    cur,
    0,
    self.scratch_m,
    0,
    self.total_chunks,
    last_len.reinterpret_as_uint(),
    fl | (if is_root { @core.ROOT } else { 0U }),
    out_cv,
    0,
    false,
  )
  None
}

///|
/// Finalizes the stream and returns `out_len` XOF digest bytes without mutating internal state.
pub fn Hasher::finalize_xof(
  self : Hasher,
  out_len : Int32,
) -> Bytes raise Blake3Error {
  if out_len < 0 {
    raise InvalidLength
  }
  if out_len == 0 {
    return b""
  }
  self.finalize_impl(out_len)
}

///|
/// Finalizes the stream (invoking any remaining block callback for callback hashers)
/// and returns the 32-byte canonical BLAKE3 root hash.
pub fn Hasher::finalize(self : Hasher) -> Bytes {
  self.finalize_impl(-1)
}

///|
fn Hasher::finalize_impl(self : Hasher, xof_len : Int32) -> Bytes {
  let last_cv = FixedArray::make(8, 0U)
  if !self.has_callback {
    if self.total_chunks == 0UL {
      match self.finalize_chunk_root_or_cv(last_cv, true, xof_len) {
        Some(b) => return b
        None => return @core.cv_words_to_bytes(last_cv, 0)
      }
    }
    let _ = self.finalize_chunk_root_or_cv(last_cv, false, -1)
    let stk = FixedArray::makei(@core.STACK_MAX * 8, i => {
      self.stack.unsafe_get(i)
    })
    stk.unsafe_blit(self.sp * 8, last_cv, 0, 8)
    return @core.finalize_cv_stack(
      stk,
      self.sp + 1,
      self.key_cv,
      self.flags_extra,
      true,
      xof_len,
    )
  }

  // Callback mode (`has_callback == true`): finalize trailing sub-block if non-empty
  if self.total_bytes == 0L {
    if xof_len >= 0 {
      return self.finalize_chunk_root_or_cv(last_cv, true, xof_len).unwrap()
    }
    return empty_digest
  }
  if self.total_bytes <= self.block_size.to_int64() && self.merger.is_empty() {
    let is_single_chunk = self.total_chunks == 0UL
    let out = if is_single_chunk {
      match self.finalize_chunk_root_or_cv(last_cv, true, xof_len) {
        Some(b) => b
        None => @core.cv_words_to_bytes(last_cv, 0)
      }
    } else {
      let _ = self.finalize_chunk_root_or_cv(last_cv, false, -1)
      let stk = FixedArray::makei(@core.STACK_MAX * 8, i => {
        self.stack.unsafe_get(i)
      })
      stk.unsafe_blit(self.block_sp * 8, last_cv, 0, 8)
      @core.finalize_cv_stack(
        stk,
        self.block_sp + 1,
        self.key_cv,
        self.flags_extra,
        true,
        xof_len,
      )
    }
    if xof_len < 0 {
      (self.on_block)(0L, self.total_bytes.to_int(), out)
    }
    return out
  }

  // Multi-block stream: finalize current trailing block if non-empty
  if self.cur_block_bytes > 0 {
    let _ = self.finalize_chunk_root_or_cv(last_cv, false, -1)
    let stk = FixedArray::makei(@core.STACK_MAX * 8, i => {
      self.stack.unsafe_get(i)
    })
    stk.unsafe_blit(self.block_sp * 8, last_cv, 0, 8)
    let tail_cv_b = @core.finalize_cv_stack(
      stk,
      self.block_sp + 1,
      self.key_cv,
      self.flags_extra,
      false,
      -1,
    )
    if xof_len < 0 {
      (self.on_block)(self.cur_block_start, self.cur_block_bytes, tail_cv_b)
      self.merger.push(tail_cv_b) catch {
        _ => ()
      }
      self.block_sp = 0
      self.block_items = 0UL
      self.cur_block_bytes = 0
    } else {
      let cloned = self.merger.clone_for_peek()
      cloned.push(tail_cv_b) catch {
        _ => ()
      }
      return cloned.finalize_xof(xof_len)
    }
  }
  self.merger.finalize_xof(xof_len)
}
