// Standalone streaming & one-shot merger rebuilding the final BLAKE3 root hash from per-block sub-hashes (`b3_tree::merge`)

///|
/// Streaming merger reconstructing the canonical BLAKE3 root hash from ordered `part_hash` / `hash_with` block digests.
#unsafe_cycle_free
pub struct Merger {
  priv batch_cvs : FixedArray[UInt32]
  priv tmp_cvs : FixedArray[UInt32]
  priv scratch_m : FixedArray[UInt32]
  priv stack : FixedArray[UInt32]
  priv iv : FixedArray[UInt32]
  priv ctx : @imp.SimdBatchCtx
  priv pair_tmp : FixedArray[UInt32]
  priv cur_tmp : FixedArray[UInt32]
  priv mut batch_len : Int32
  priv mut sp : Int32
  priv mut unit_idx : UInt64
}

///|
/// Constructs an empty streaming root merger.
pub fn Merger::Merger() -> Merger {
  {
    batch_cvs: FixedArray::make(@core.BATCH_CHUNK * 8, 0U),
    tmp_cvs: FixedArray::make((@core.BATCH_CHUNK / 2 + 1) * 8, 0U),
    scratch_m: FixedArray::make(16, 0U),
    stack: FixedArray::make(@core.STACK_MAX * 8, 0U),
    iv: @core.make_iv_cv(),
    ctx: @imp.SimdBatchCtx::new(),
    pair_tmp: FixedArray::make(16, 0U),
    cur_tmp: FixedArray::make(8, 0U),
    batch_len: 0,
    sp: 0,
    unit_idx: 0UL,
  }
}

///|
/// Returns the number of block digests pushed so far.
pub fn Merger::count(self : Merger) -> Int64 {
  (self.unit_idx * @core.BATCH_CHUNK.to_uint64() + self.batch_len.to_uint64()).reinterpret_as_int64()
}

///|
/// Returns `true` if no block digests have been pushed yet.
pub fn Merger::is_empty(self : Merger) -> Bool {
  self.unit_idx == 0UL && self.batch_len == 0
}

///|
/// Resets the merger for reuse.
pub fn Merger::reset(self : Merger) -> Unit {
  self.batch_len = 0
  self.sp = 0
  self.unit_idx = 0UL
}

///|
fn Merger::flush_full_batch(self : Merger) -> Unit {
  let one_cv = FixedArray::make(8, 0U)
  @core.reduce_batch_cvs(
    self.batch_cvs,
    @core.BATCH_CHUNK,
    self.iv,
    0U,
    one_cv,
    0,
    self.ctx,
    self.scratch_m,
    self.tmp_cvs,
    @imp.compress_parent_pairs,
  )
  self.unit_idx += 1UL
  // Defer collapsing down to 1 item; since more data may follow, `more = true`
  self.sp = @core.stack_push_cv(
    self.stack,
    self.sp,
    one_cv,
    0,
    self.unit_idx,
    true,
    self.iv,
    0U,
    self.pair_tmp,
    self.cur_tmp,
  )
  self.batch_len = 0
}

///|
/// Appends the next ordered 32-byte block sub-hash produced by `hash_with` or `part_hash`.
pub fn Merger::push(self : Merger, digest : Bytes) -> Unit raise Blake3Error {
  if digest.length() != OUT_LEN {
    raise InvalidLength
  }
  if self.batch_len == @core.BATCH_CHUNK {
    self.flush_full_batch()
  }
  bytes_to_cv_words(digest, self.batch_cvs, self.batch_len * 8)
  self.batch_len += 1
}

///|
fn Merger::clone_for_peek(self : Merger) -> Merger {
  {
    batch_cvs: FixedArray::makei(@core.BATCH_CHUNK * 8, i => {
      self.batch_cvs.unsafe_get(i)
    }),
    tmp_cvs: FixedArray::make((@core.BATCH_CHUNK / 2 + 1) * 8, 0U),
    scratch_m: FixedArray::make(16, 0U),
    stack: FixedArray::makei(@core.STACK_MAX * 8, i => self.stack.unsafe_get(i)),
    iv: self.iv,
    ctx: @imp.SimdBatchCtx::new(),
    pair_tmp: FixedArray::make(16, 0U),
    cur_tmp: FixedArray::make(8, 0U),
    batch_len: self.batch_len,
    sp: self.sp,
    unit_idx: self.unit_idx,
  }
}

///|
fn Merger::reduce_range_to_two(
  self : Merger,
  start_item : Int32,
  count : Int32,
  dst : FixedArray[UInt32],
) -> Unit {
  let work = FixedArray::make(count * 8, 0U)
  work.unsafe_blit(0, self.batch_cvs, start_item * 8, count * 8)
  let mut n = count
  while n > 2 {
    @imp.compress_parent_pairs(
      work,
      n >> 1,
      self.iv,
      0U,
      self.tmp_cvs,
      self.ctx,
      self.scratch_m,
    )
    n = n >> 1
    work.unsafe_blit(0, self.tmp_cvs, 0, n * 8)
  }
  dst.unsafe_blit(0, work, 0, 16)
}

///|
/// Finalizes all pushed sub-hashes and returns the canonical 32-byte BLAKE3 root hash.
pub fn Merger::finalize(self : Merger) -> Bytes {
  self.finalize_xof(-1)
}

///|
fn Merger::finalize_xof(self : Merger, xof_len : Int32) -> Bytes {
  if self.unit_idx == 0UL && self.batch_len == 0 {
    return if xof_len >= 0 {
      @core.fill_xof_node(
        self.iv,
        0,
        self.scratch_m,
        0,
        0U,
        @core.CHUNK_START | @core.CHUNK_END,
        xof_len,
      )
    } else {
      empty_digest
    }
  }
  if self.unit_idx == 0UL && self.batch_len == 1 && xof_len < 0 {
    return @core.cv_words_to_bytes(self.batch_cvs, 0)
  }
  let stk = FixedArray::makei(@core.STACK_MAX * 8, i => self.stack.unsafe_get(i))
  let mut sp = self.sp
  let base_items = self.unit_idx * @core.BATCH_CHUNK.to_uint64()
  let mut bpos = 0
  if self.unit_idx == 0UL &&
    self.batch_len >= 8 &&
    (self.batch_len & (self.batch_len - 1)) == 0 {
    self.reduce_range_to_two(0, self.batch_len, stk)
    return @core.finalize_cv_stack(stk, 2, self.iv, 0U, true, xof_len)
  }
  while bpos + 8 <= self.batch_len {
    let p = if (bpos & 31) == 0 && bpos + 32 <= self.batch_len {
      32
    } else if (bpos & 15) == 0 && bpos + 16 <= self.batch_len {
      16
    } else if (bpos & 7) == 0 && bpos + 8 <= self.batch_len {
      8
    } else {
      0
    }
    if p == 0 {
      break
    }
    let work = FixedArray::make(p * 8, 0U)
    work.unsafe_blit(0, self.batch_cvs, bpos * 8, p * 8)
    @core.reduce_batch_cvs(
      work,
      p,
      self.iv,
      0U,
      self.cur_tmp,
      0,
      self.ctx,
      self.scratch_m,
      self.tmp_cvs,
      @imp.compress_parent_pairs,
    )
    bpos += p
    let has_more = bpos < self.batch_len
    let t = (base_items + bpos.to_uint64()) / p.to_uint64()
    sp = @core.stack_push_cv(
      stk,
      sp,
      self.cur_tmp,
      0,
      t,
      has_more,
      self.iv,
      0U,
      self.pair_tmp,
      self.cur_tmp,
    )
  }
  let mut items = base_items + bpos.to_uint64()
  for i = bpos; i < self.batch_len; i = i + 1 {
    items += 1UL
    let has_more = i + 1 < self.batch_len
    sp = @core.stack_push_cv(
      stk,
      sp,
      self.batch_cvs,
      i * 8,
      items,
      has_more,
      self.iv,
      0U,
      self.pair_tmp,
      self.cur_tmp,
    )
  }
  @core.finalize_cv_stack(stk, sp, self.iv, 0U, true, xof_len)
}

///|
/// Rebuilds the canonical 32-byte BLAKE3 root hash solely from ordered per-block sub-hashes.
pub fn merge_root(hashes : ArrayView[Bytes]) -> Bytes raise Blake3Error {
  if hashes.length() == 0 {
    return empty_digest
  }
  if hashes.length() == 1 {
    if hashes[0].length() != OUT_LEN {
      raise InvalidLength
    }
    return hashes[0]
  }
  let m = Merger()
  for h in hashes {
    m.push(h)
  }
  m.finalize()
}
