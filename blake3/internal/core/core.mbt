///|
/// BLAKE3 compression block length in bytes (`64`).
pub const BLOCK_LEN : Int32 = 64

///|
/// BLAKE3 leaf chunk length in bytes (`1024`).
pub const CHUNK_LEN : Int32 = 1024

///|
/// Domain flag marking the first block of a chunk.
pub const CHUNK_START : UInt32 = 1U

///|
/// Domain flag marking the final block of a chunk.
pub const CHUNK_END : UInt32 = 2U

///|
/// Domain flag marking an internal Merkle parent node.
pub const PARENT : UInt32 = 4U

///|
/// Domain flag marking the root compression node.
pub const ROOT : UInt32 = 8U

///|
/// Domain flag for keyed hashing mode.
pub const KEYED_HASH : UInt32 = 16U

///|
/// Domain flag for key-derivation context string compression.
pub const DERIVE_KEY_CONTEXT : UInt32 = 32U

///|
/// Domain flag for key-derivation key material compression.
pub const DERIVE_KEY_MATERIAL : UInt32 = 64U

///|
/// Maximum SIMD subtree chunk batch size (`64` chunks = `64 KiB`).
pub const BATCH_CHUNK : Int32 = 64

///|
/// Maximum Merkle stack height (`54` chaining values).
pub const STACK_MAX : Int32 = 54

///|
/// Standard BLAKE3 8-word initialization vector.
pub let iv_table : ReadOnlyArray[UInt32] = [
  0x6A09_E667U, 0xBB67_AE85U, 0x3C6E_F372U, 0xA54F_F53AU, 0x510E_527FU, 0x9B05_688CU,
  0x1F83_D9ABU, 0x5BE0_CD19U,
]

///|
/// Rotates a 32-bit unsigned word right by `n` bits (`1..31`).
#inline
pub fn rotr32(x : UInt32, n : Int32) -> UInt32 {
  (x >> n) | (x << (32 - n))
}

///|
/// Allocates an 8-word chaining value array initialized to `iv_table`.
pub fn make_iv_cv() -> FixedArray[UInt32] {
  FixedArray::makei(8, i => iv_table[i])
}

///|
/// Serializes an 8-word little-endian chaining value into a 32-byte `Bytes`.
pub fn cv_words_to_bytes(cv : FixedArray[UInt32], off : Int32) -> Bytes {
  let out = FixedArray::make(32, b'\x00')
  for i = 0; i < 8; i = i + 1 {
    @buf.fixedarray_write_uint32_le(out, i * 4, cv.unsafe_get(off + i))
  }
  out.unsafe_reinterpret_as_bytes()
}

///|
/// Scalar BLAKE3 compression function taking an 8-word CV and 16-word message block.
pub fn compress_words(
  cv : FixedArray[UInt32],
  cv_off : Int32,
  m : FixedArray[UInt32],
  m_off : Int32,
  counter : UInt64,
  block_len : UInt32,
  flags : UInt32,
  out : FixedArray[UInt32],
  out_off : Int32,
  full_16 : Bool,
) -> Unit {
  let mut k0 = m.unsafe_get(m_off)
  let mut k1 = m.unsafe_get(m_off + 1)
  let mut k2 = m.unsafe_get(m_off + 2)
  let mut k3 = m.unsafe_get(m_off + 3)
  let mut k4 = m.unsafe_get(m_off + 4)
  let mut k5 = m.unsafe_get(m_off + 5)
  let mut k6 = m.unsafe_get(m_off + 6)
  let mut k7 = m.unsafe_get(m_off + 7)
  let mut k8 = m.unsafe_get(m_off + 8)
  let mut k9 = m.unsafe_get(m_off + 9)
  let mut k10 = m.unsafe_get(m_off + 10)
  let mut k11 = m.unsafe_get(m_off + 11)
  let mut k12 = m.unsafe_get(m_off + 12)
  let mut k13 = m.unsafe_get(m_off + 13)
  let mut k14 = m.unsafe_get(m_off + 14)
  let mut k15 = m.unsafe_get(m_off + 15)

  let c0 = cv.unsafe_get(cv_off)
  let c1 = cv.unsafe_get(cv_off + 1)
  let c2 = cv.unsafe_get(cv_off + 2)
  let c3 = cv.unsafe_get(cv_off + 3)
  let c4 = cv.unsafe_get(cv_off + 4)
  let c5 = cv.unsafe_get(cv_off + 5)
  let c6 = cv.unsafe_get(cv_off + 6)
  let c7 = cv.unsafe_get(cv_off + 7)

  let mut v0 = c0
  let mut v1 = c1
  let mut v2 = c2
  let mut v3 = c3
  let mut v4 = c4
  let mut v5 = c5
  let mut v6 = c6
  let mut v7 = c7
  let mut v8 = 0x6A09_E667U
  let mut v9 = 0xBB67_AE85U
  let mut v10 = 0x3C6E_F372U
  let mut v11 = 0xA54F_F53AU
  let mut v12 = counter.to_uint()
  let mut v13 = (counter >> 32).to_uint()
  let mut v14 = block_len
  let mut v15 = flags

  for r = 0; r < 7; r = r + 1 {
    v0 = v0 + v4 + k0
    v12 = rotr32(v12 ^ v0, 16)
    v8 = v8 + v12
    v4 = rotr32(v4 ^ v8, 12)
    v0 = v0 + v4 + k1
    v12 = rotr32(v12 ^ v0, 8)
    v8 = v8 + v12
    v4 = rotr32(v4 ^ v8, 7)

    v1 = v1 + v5 + k2
    v13 = rotr32(v13 ^ v1, 16)
    v9 = v9 + v13
    v5 = rotr32(v5 ^ v9, 12)
    v1 = v1 + v5 + k3
    v13 = rotr32(v13 ^ v1, 8)
    v9 = v9 + v13
    v5 = rotr32(v5 ^ v9, 7)

    v2 = v2 + v6 + k4
    v14 = rotr32(v14 ^ v2, 16)
    v10 = v10 + v14
    v6 = rotr32(v6 ^ v10, 12)
    v2 = v2 + v6 + k5
    v14 = rotr32(v14 ^ v2, 8)
    v10 = v10 + v14
    v6 = rotr32(v6 ^ v10, 7)

    v3 = v3 + v7 + k6
    v15 = rotr32(v15 ^ v3, 16)
    v11 = v11 + v15
    v7 = rotr32(v7 ^ v11, 12)
    v3 = v3 + v7 + k7
    v15 = rotr32(v15 ^ v3, 8)
    v11 = v11 + v15
    v7 = rotr32(v7 ^ v11, 7)

    v0 = v0 + v5 + k8
    v15 = rotr32(v15 ^ v0, 16)
    v10 = v10 + v15
    v5 = rotr32(v5 ^ v10, 12)
    v0 = v0 + v5 + k9
    v15 = rotr32(v15 ^ v0, 8)
    v10 = v10 + v15
    v5 = rotr32(v5 ^ v10, 7)

    v1 = v1 + v6 + k10
    v12 = rotr32(v12 ^ v1, 16)
    v11 = v11 + v12
    v6 = rotr32(v6 ^ v11, 12)
    v1 = v1 + v6 + k11
    v12 = rotr32(v12 ^ v1, 8)
    v11 = v11 + v12
    v6 = rotr32(v6 ^ v11, 7)

    v2 = v2 + v7 + k12
    v13 = rotr32(v13 ^ v2, 16)
    v8 = v8 + v13
    v7 = rotr32(v7 ^ v8, 12)
    v2 = v2 + v7 + k13
    v13 = rotr32(v13 ^ v2, 8)
    v8 = v8 + v13
    v7 = rotr32(v7 ^ v8, 7)

    v3 = v3 + v4 + k14
    v14 = rotr32(v14 ^ v3, 16)
    v9 = v9 + v14
    v4 = rotr32(v4 ^ v9, 12)
    v3 = v3 + v4 + k15
    v14 = rotr32(v14 ^ v3, 8)
    v9 = v9 + v14
    v4 = rotr32(v4 ^ v9, 7)

    if r < 6 {
      let t0 = k0
      let t1 = k1
      let t2 = k2
      let t3 = k3
      let t4 = k4
      let t5 = k5
      let t6 = k6
      let t7 = k7
      let t8 = k8
      let t9 = k9
      let t10 = k10
      let t11 = k11
      let t12 = k12
      let t13 = k13
      let t14 = k14
      let t15 = k15
      k0 = t2
      k1 = t6
      k2 = t3
      k3 = t10
      k4 = t7
      k5 = t0
      k6 = t4
      k7 = t13
      k8 = t1
      k9 = t11
      k10 = t12
      k11 = t5
      k12 = t9
      k13 = t14
      k14 = t15
      k15 = t8
    }
  }
  out.unsafe_set(out_off, v0 ^ v8)
  out.unsafe_set(out_off + 1, v1 ^ v9)
  out.unsafe_set(out_off + 2, v2 ^ v10)
  out.unsafe_set(out_off + 3, v3 ^ v11)
  out.unsafe_set(out_off + 4, v4 ^ v12)
  out.unsafe_set(out_off + 5, v5 ^ v13)
  out.unsafe_set(out_off + 6, v6 ^ v14)
  out.unsafe_set(out_off + 7, v7 ^ v15)
  if full_16 {
    out.unsafe_set(out_off + 8, v8 ^ c0)
    out.unsafe_set(out_off + 9, v9 ^ c1)
    out.unsafe_set(out_off + 10, v10 ^ c2)
    out.unsafe_set(out_off + 11, v11 ^ c3)
    out.unsafe_set(out_off + 12, v12 ^ c4)
    out.unsafe_set(out_off + 13, v13 ^ c5)
    out.unsafe_set(out_off + 14, v14 ^ c6)
    out.unsafe_set(out_off + 15, v15 ^ c7)
  }
}

///|
/// Writes `out_len` XOF output bytes using root node `(cv, m, counter=0, block_len, flags | ROOT)`.
pub fn fill_xof_node(
  cv : FixedArray[UInt32],
  cv_off : Int32,
  m : FixedArray[UInt32],
  m_off : Int32,
  block_len : UInt32,
  flags : UInt32,
  out_len : Int32,
) -> Bytes {
  let out = FixedArray::make(out_len, b'\x00')
  let out_w = FixedArray::make(16, 0U)
  let mut written = 0
  let mut blk_idx = 0UL
  let root_flags = flags | ROOT
  while written < out_len {
    compress_words(
      cv, cv_off, m, m_off, blk_idx, block_len, root_flags, out_w, 0, true,
    )
    let take = if out_len - written < 64 { out_len - written } else { 64 }
    let full_w = take >> 2
    for i = 0; i < full_w; i = i + 1 {
      @buf.fixedarray_write_uint32_le(out, written + i * 4, out_w.unsafe_get(i))
    }
    let rem = take & 3
    if rem > 0 {
      let last = out_w.unsafe_get(full_w)
      for j = 0; j < rem; j = j + 1 {
        out.unsafe_set(written + full_w * 4 + j, (last >> (j * 8)).to_byte())
      }
    }
    written += take
    blk_idx += 1UL
  }
  out.unsafe_reinterpret_as_bytes()
}

///|
/// Reduces `count` (`1..=64`) leaf chaining values in `cvs[0..count*8]` down to 1 CV in `out_cv[out_off..+8]`.
pub fn[Ctx] reduce_batch_cvs(
  cvs : FixedArray[UInt32],
  count : Int32,
  key_cv : FixedArray[UInt32],
  flags_extra : UInt32,
  out_cv : FixedArray[UInt32],
  out_off : Int32,
  ctx : Ctx,
  scratch_m : FixedArray[UInt32],
  tmp_cv : FixedArray[UInt32],
  compress_parents : (
    FixedArray[UInt32],
    Int32,
    FixedArray[UInt32],
    UInt32,
    FixedArray[UInt32],
    Ctx,
    FixedArray[UInt32],
  ) -> Unit,
) -> Unit {
  if count == 1 {
    out_cv.unsafe_blit(out_off, cvs, 0, 8)
    return
  }
  let mut n = count
  while n >= 2 {
    let pairs = n >> 1
    compress_parents(cvs, pairs, key_cv, flags_extra, tmp_cv, ctx, scratch_m)
    if (n & 1) != 0 {
      tmp_cv.unsafe_blit(pairs * 8, cvs, (n - 1) * 8, 8)
      n = pairs + 1
    } else {
      n = pairs
    }
    if n == 1 {
      out_cv.unsafe_blit(out_off, tmp_cv, 0, 8)
      return
    }
    cvs.unsafe_blit(0, tmp_cv, 0, n * 8)
  }
}

///|
/// Pushes one CV onto `stack`, merging trailing powers of two while `more || cur_sp > 1`
/// so that when `more == false` at least two children remain for final root compression.
pub fn stack_push_cv(
  stack : FixedArray[UInt32],
  sp : Int32,
  cv : FixedArray[UInt32],
  cv_off : Int32,
  total_items : UInt64,
  more : Bool,
  key_cv : FixedArray[UInt32],
  flags_extra : UInt32,
  pair : FixedArray[UInt32],
  cur : FixedArray[UInt32],
) -> Int32 {
  let mut cur_sp = sp
  cur.unsafe_blit(0, cv, cv_off, 8)
  let mut t = total_items
  let fl = PARENT | flags_extra
  while (t & 1UL) == 0UL && (more || cur_sp > 1) {
    cur_sp -= 1
    pair.unsafe_blit(0, stack, cur_sp * 8, 8)
    pair.unsafe_blit(8, cur, 0, 8)
    compress_words(key_cv, 0, pair, 0, 0UL, 64U, fl, cur, 0, false)
    t = t >> 1
  }
  stack.unsafe_blit(cur_sp * 8, cur, 0, 8)
  cur_sp + 1
}

///|
/// Collapses `stack[0..sp]` top-down down to 2 items and returns final root/non-root output.
pub fn finalize_cv_stack(
  stack : FixedArray[UInt32],
  sp : Int32,
  key_cv : FixedArray[UInt32],
  flags_extra : UInt32,
  is_root : Bool,
  xof_len : Int32,
) -> Bytes {
  let mut cur_sp = sp
  let pair = FixedArray::make(16, 0U)
  let out_cv = FixedArray::make(8, 0U)
  let fl = PARENT | flags_extra
  while cur_sp > 2 {
    cur_sp -= 1
    pair.unsafe_blit(8, stack, cur_sp * 8, 8)
    cur_sp -= 1
    pair.unsafe_blit(0, stack, cur_sp * 8, 8)
    compress_words(key_cv, 0, pair, 0, 0UL, 64U, fl, stack, cur_sp * 8, false)
    cur_sp += 1
  }
  if cur_sp == 1 {
    return cv_words_to_bytes(stack, 0)
  }
  pair.unsafe_blit(0, stack, 0, 16)
  if is_root {
    if xof_len >= 0 {
      return fill_xof_node(key_cv, 0, pair, 0, 64U, fl, xof_len)
    }
    compress_words(key_cv, 0, pair, 0, 0UL, 64U, fl | ROOT, out_cv, 0, false)
  } else {
    compress_words(key_cv, 0, pair, 0, 0UL, 64U, fl, out_cv, 0, false)
  }
  cv_words_to_bytes(out_cv, 0)
}
