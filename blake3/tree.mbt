// BLAKE3 Merkle subtree entrypoints, XOF output, keyed/derive-key modes, and per-block APIs

///|
fn parse_key_cv(key : BytesView) -> FixedArray[UInt32] {
  FixedArray::makei(8, i => @buf.read_uint32_le(key, i * 4))
}

///|
fn bytes_to_cv_words(
  b : BytesView,
  out : FixedArray[UInt32],
  off : Int32,
) -> Unit {
  for i = 0; i < 8; i = i + 1 {
    out.unsafe_set(off + i, @buf.read_uint32_le(b, i * 4))
  }
}

///|
/// Computes the standard 32-byte BLAKE3 hash of `data` (`Bytes` or `BytesView`).
pub fn hash(data : BytesView) -> Bytes {
  if data.length() == 0 {
    return empty_digest
  }
  let raw = data.data()
  @imp.subtree_hash_impl(
    raw,
    data.start_offset(),
    data.length(),
    0UL,
    @core.make_iv_cv(),
    0U,
    true,
    -1,
  )
}

///|
/// Computes an extended-output (XOF) BLAKE3 digest of `out_len` bytes.
pub fn hash_xof(data : BytesView, out_len : Int32) -> Bytes raise Blake3Error {
  if out_len < 0 {
    raise InvalidLength
  }
  if out_len == 0 {
    return b""
  }
  @imp.subtree_hash_impl(
    data.data(),
    data.start_offset(),
    data.length(),
    0UL,
    @core.make_iv_cv(),
    0U,
    true,
    out_len,
  )
}

///|
/// Computes the 32-byte keyed BLAKE3 MAC using a 32-byte secret `key`.
pub fn keyed_hash(key : BytesView, data : BytesView) -> Bytes raise Blake3Error {
  if key.length() != KEY_LEN {
    raise InvalidLength
  }
  @imp.subtree_hash_impl(
    data.data(),
    data.start_offset(),
    data.length(),
    0UL,
    parse_key_cv(key),
    @core.KEYED_HASH,
    true,
    -1,
  )
}

///|
/// Derives a 32-byte key from a domain-separation `context` string and `key_material`.
pub fn derive_key(context : StringView, key_material : BytesView) -> Bytes {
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
  @imp.subtree_hash_impl(
    key_material.data(),
    key_material.start_offset(),
    key_material.length(),
    0UL,
    parse_key_cv(ctx_hash),
    @core.DERIVE_KEY_MATERIAL,
    true,
    -1,
  )
}

///|
/// Computes the BLAKE3 root hash with block size `block_size` (default `1 MiB`) and invokes
/// `on_block(offset, block_len, sub_hash)` for every block in order, matching `b3_tree::hash_with`.
/// When total input length `<= block_size`, the single emitted `sub_hash` is the final root hash;
/// otherwise each `sub_hash` is the subtree chaining value that merges back into the identical root hash.
pub fn hash_with(
  data : BytesView,
  on_block : (Int64, Int32, Bytes) -> Unit,
  block_size~ : Int32 = MIN_SIZE,
) -> Bytes raise Blake3Error {
  check_block_size(block_size)
  let raw = data.data()
  let base = data.start_offset()
  let len = data.length()
  if len == 0 {
    return empty_digest
  }
  if len <= block_size {
    let root = hash(data)
    on_block(0L, len, root)
    return root
  }
  let iv = @core.make_iv_cv()
  let merger = Merger()
  let step_chunks = (block_size / CHUNK_LEN).to_uint64()
  let mut off = 0
  let mut blk_idx = 0UL
  while off + block_size <= len {
    let cv_b = @imp.subtree_hash_impl(
      raw,
      base + off,
      block_size,
      blk_idx * step_chunks,
      iv,
      0U,
      false,
      -1,
    )
    on_block(off.to_int64(), block_size, cv_b)
    merger.push(cv_b)
    off += block_size
    blk_idx += 1UL
  }
  if off < len {
    let rem = len - off
    let cv_b = @imp.subtree_hash_impl(
      raw,
      base + off,
      rem,
      blk_idx * step_chunks,
      iv,
      0U,
      false,
      -1,
    )
    on_block(off.to_int64(), rem, cv_b)
    merger.push(cv_b)
  }
  merger.finalize()
}

///|
/// Convenience helper returning `(root_hash, block_hashes)` with `block_size` (default `1 MiB`).
pub fn hash_blocks(
  data : BytesView,
  block_size~ : Int32 = MIN_SIZE,
) -> (Bytes, Array[Bytes]) raise Blake3Error {
  let block_li : Array[Bytes] = []
  let root = hash_with(data, (_off, _len, h) => block_li.push(h), block_size~)
  (root, block_li)
}

///|
/// Independently computes the sub-hash of a single block starting at `offset` (default `1 MiB` block size).
/// Set `is_only = true` when the entire stream consists solely of this single block (`<= block_size` bytes),
/// or `is_only = false` for a block inside a multi-block file, matching `b3_tree::part_hash`.
pub fn part_hash(
  offset : Int64,
  is_only : Bool,
  data : BytesView,
  block_size~ : Int32 = MIN_SIZE,
) -> Bytes raise Blake3Error {
  check_block_size(block_size)
  if offset < 0L || offset % block_size.to_int64() != 0L {
    raise InvalidOffset
  }
  let len = data.length()
  if len > block_size {
    raise InvalidLength
  }
  if is_only {
    if offset != 0L {
      raise InvalidOffset
    }
    return hash(data)
  }
  if len == 0 {
    raise InvalidLength
  }
  let start_chunk = (offset / CHUNK_LEN.to_int64()).reinterpret_as_uint64()
  @imp.subtree_hash_impl(
    data.data(),
    data.start_offset(),
    len,
    start_chunk,
    @core.make_iv_cv(),
    0U,
    false,
    -1,
  )
}
