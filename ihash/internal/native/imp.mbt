///|
#borrow(data)
extern "c" fn c_hash64_bytes(
  data : Bytes,
  off : Int32,
  len : Int32,
  seed : UInt64,
) -> UInt64 = "ihash_hash64_c"

///|
#borrow(data)
extern "c" fn c_hash64_fixed(
  data : FixedArray[Byte],
  off : Int32,
  len : Int32,
  seed : UInt64,
) -> UInt64 = "ihash_hash64_c"

///|
#borrow(data, out)
extern "c" fn c_hash128_bytes(
  data : Bytes,
  off : Int32,
  len : Int32,
  seed : UInt64,
  out : FixedArray[Byte],
) -> Unit = "ihash_hash128_c"

///|
#borrow(data, out)
extern "c" fn c_hash256_bytes(
  data : Bytes,
  off : Int32,
  len : Int32,
  seed : UInt64,
  out : FixedArray[Byte],
) -> Unit = "ihash_hash256_c"

///|
#borrow(data, out)
extern "c" fn c_hash256_fixed(
  data : FixedArray[Byte],
  off : Int32,
  len : Int32,
  seed : UInt64,
  out : FixedArray[Byte],
) -> Unit = "ihash_hash256_c"

///|
#borrow(root, buf)
extern "c" fn c_ctr_fixed(
  root : FixedArray[Byte],
  blk : UInt64,
  buf : FixedArray[Byte],
  off : Int32,
  len : Int32,
  do_xor : Int32,
) -> Unit = "ihash_ctr_c"

///|
#borrow(root, buf)
extern "c" fn c_ctr_u64(
  root : FixedArray[Byte],
  blk : UInt64,
  buf : FixedArray[UInt64],
  u64_off : Int32,
  byte_len : Int32,
) -> Unit = "ihash_ctr_u64_c"

///|
/// Computes a 64-bit native digest of `data[off..off+len]`.
#inline
pub fn hash64_bytes_impl(
  data : Bytes,
  off : Int32,
  len : Int32,
  seed : UInt64,
) -> UInt64 {
  c_hash64_bytes(data, off, len, seed)
}

///|
/// Computes a 64-bit native digest of `data[off..off+len]` from a `FixedArray[Byte]`.
#inline
pub fn hash64_fixed_impl(
  data : FixedArray[Byte],
  off : Int32,
  len : Int32,
  seed : UInt64,
) -> UInt64 {
  c_hash64_fixed(data, off, len, seed)
}

///|
/// Computes a 128-bit native digest of `data[off..off+len]` into `out`.
#inline
pub fn hash128_bytes_impl(
  data : Bytes,
  off : Int32,
  len : Int32,
  seed : UInt64,
  out : FixedArray[Byte],
) -> Unit {
  c_hash128_bytes(data, off, len, seed, out)
}

///|
/// Computes a 256-bit native digest of `data[off..off+len]` into `out`.
#inline
pub fn hash256_bytes_impl(
  data : Bytes,
  off : Int32,
  len : Int32,
  seed : UInt64,
  out : FixedArray[Byte],
) -> Unit {
  c_hash256_bytes(data, off, len, seed, out)
}

///|
/// Computes a 256-bit native digest of `data[off..off+len]` from a `FixedArray[Byte]`.
#inline
pub fn hash256_fixed_impl(
  data : FixedArray[Byte],
  off : Int32,
  len : Int32,
  seed : UInt64,
  out : FixedArray[Byte],
) -> Unit {
  c_hash256_fixed(data, off, len, seed, out)
}

///|
/// Generates or XORs `len` bytes of CTR keystream starting at block counter `blk`.
#inline
pub fn ctr_blocks_impl(
  root : FixedArray[Byte],
  blk : UInt64,
  buf : FixedArray[Byte],
  off : Int32,
  len : Int32,
  do_xor : Bool,
) -> Unit {
  c_ctr_fixed(root, blk, buf, off, len, if do_xor { 1 } else { 0 })
}

///|
/// Fills `dst[off..off+count]` with 64-bit keystream words in bulk.
#inline
pub fn ctr_fill_u64_fast_impl(
  root : FixedArray[Byte],
  blk : UInt64,
  dst : FixedArray[UInt64],
  off : Int32,
  count : Int32,
) -> Bool {
  c_ctr_u64(root, blk, dst, off, count * 8)
  true
}
