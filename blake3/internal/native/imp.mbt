///|
/// Native SIMD batch scratch context (stateless C FFI placeholder).
pub struct SimdBatchCtx {
  priv _unit : Int32
}

///|
/// Creates a native `SimdBatchCtx`.
pub fn SimdBatchCtx::new() -> SimdBatchCtx {
  { _unit: 0, }
}

///|
#borrow(src, key_cv, dst)
extern "c" fn c_compress_parent_pairs(
  src : FixedArray[UInt32],
  pair_cnt : Int32,
  key_cv : FixedArray[UInt32],
  flags_extra : UInt32,
  dst : FixedArray[UInt32],
) -> Unit = "blake3_compress_parent_pairs_c"

///|
#borrow(data, key_cv, out)
extern "c" fn c_subtree_hash(
  data : Bytes,
  start : Int32,
  len : Int32,
  start_chunk : UInt64,
  key_cv : FixedArray[UInt32],
  flags_extra : UInt32,
  is_root : Int32,
  out : FixedArray[Byte],
  xof_len : Int32,
) -> Unit = "blake3_subtree_hash_c"

///|
/// Compresses `pair_cnt` adjacent CV pairs into parent CVs via native SIMD kernels.
#inline
pub fn compress_parent_pairs(
  src : FixedArray[UInt32],
  pair_cnt : Int32,
  key_cv : FixedArray[UInt32],
  flags_extra : UInt32,
  dst : FixedArray[UInt32],
  _ctx : SimdBatchCtx,
  _scratch_m : FixedArray[UInt32],
) -> Unit {
  c_compress_parent_pairs(src, pair_cnt, key_cv, flags_extra, dst)
}

///|
/// Computes a BLAKE3 subtree hash or XOF output via the native C SIMD backend.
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
  let out_len = if is_root && xof_len >= 0 { xof_len } else { 32 }
  let out = FixedArray::make(out_len, b'\x00')
  c_subtree_hash(
    data,
    start,
    len,
    start_chunk,
    key_cv,
    flags_extra,
    if is_root {
      1
    } else {
      0
    },
    out,
    xof_len,
  )
  out.unsafe_reinterpret_as_bytes()
}
