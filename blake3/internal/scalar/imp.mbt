///|
/// Scalar batch scratch context placeholder.
pub struct SimdBatchCtx {
  priv _unit : Int32
}

///|
/// Creates a scalar `SimdBatchCtx`.
pub fn SimdBatchCtx::new() -> SimdBatchCtx {
  { _unit: 0, }
}

///|
fn compress_4_chunks_cv(
  data : Bytes,
  off : Int32,
  start_counter : UInt64,
  key_cv : FixedArray[UInt32],
  flags_extra : UInt32,
  out : FixedArray[UInt32],
  out_off : Int32,
  _ctx : SimdBatchCtx,
  scratch_m : FixedArray[UInt32],
) -> Unit {
  for lane = 0; lane < 4; lane = lane + 1 {
    @portable.chunk_cv_scalar(
      data,
      off + lane * @core.CHUNK_LEN,
      @core.CHUNK_LEN,
      start_counter + lane.to_uint64(),
      key_cv,
      flags_extra,
      out,
      out_off + lane * 8,
      false,
      scratch_m,
    )
  }
}

///|
/// Compresses `pair_cnt` parent CV pairs sequentially using scalar compression.
pub fn compress_parent_pairs(
  src : FixedArray[UInt32],
  pair_cnt : Int32,
  key_cv : FixedArray[UInt32],
  flags_extra : UInt32,
  dst : FixedArray[UInt32],
  _ctx : SimdBatchCtx,
  _scratch_m : FixedArray[UInt32],
) -> Unit {
  let fl = @core.PARENT | flags_extra
  for p = 0; p < pair_cnt; p = p + 1 {
    @core.compress_words(
      key_cv,
      0,
      src,
      p * 16,
      0UL,
      64U,
      fl,
      dst,
      p * 8,
      false,
    )
  }
}

///|
/// Computes a BLAKE3 subtree hash or XOF output via the portable scalar backend.
pub fn subtree_hash_impl(
  data : Bytes,
  start : Int32,
  len : Int32,
  start_chunk : UInt64,
  key_cv : FixedArray[UInt32],
  flags_extra : UInt32,
  is_root : Bool,
  xof_len : Int32,
) -> Bytes {
  @portable.subtree_hash_common(
    data,
    start,
    len,
    start_chunk,
    key_cv,
    flags_extra,
    is_root,
    xof_len,
    SimdBatchCtx::new(),
    compress_4_chunks_cv,
    compress_parent_pairs,
  )
}
