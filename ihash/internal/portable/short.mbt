///|
/// 128-bit portable word quadruple representing four 32-bit AES lanes.
pub(all) struct Word4 {
  w0 : UInt32
  w1 : UInt32
  w2 : UInt32
  w3 : UInt32
}

///|
/// Zero 128-bit portable AES state block.
pub let w_zero : Word4 = { w0: 0U, w1: 0U, w2: 0U, w3: 0U, }

///|
/// Bitwise XOR of two 128-bit blocks.
#inline
pub fn w_xor(a : Word4, b : Word4) -> Word4 {
  { w0: a.w0 ^ b.w0, w1: a.w1 ^ b.w1, w2: a.w2 ^ b.w2, w3: a.w3 ^ b.w3, }
}

///|
/// Broadcasts a 32-bit word across all four lanes.
#inline
pub fn w_dup32(x : UInt32) -> Word4 {
  { w0: x, w1: x, w2: x, w3: x, }
}

///|
/// Packs two little-endian 64-bit integers into a `Word4`.
#inline
pub fn w_pair64(lo : UInt64, hi : UInt64) -> Word4 {
  {
    w0: (lo & 0xFFFF_FFFFUL).to_uint(),
    w1: ((lo >> 32) & 0xFFFF_FFFFUL).to_uint(),
    w2: (hi & 0xFFFF_FFFFUL).to_uint(),
    w3: ((hi >> 32) & 0xFFFF_FFFFUL).to_uint(),
  }
}

///|
/// Extracts the low 64-bit little-endian lane from a `Word4`.
#inline
pub fn w_to_u64(v : Word4) -> UInt64 {
  v.w0.to_uint64() | (v.w1.to_uint64() << 32)
}

///|
/// Performs lane-wise 64-bit modular addition across two `Word4` values.
#inline
pub fn w_add64(a : Word4, b : Word4) -> Word4 {
  let al = a.w0.to_uint64() | (a.w1.to_uint64() << 32)
  let bl = b.w0.to_uint64() | (b.w1.to_uint64() << 32)
  let ah = a.w2.to_uint64() | (a.w3.to_uint64() << 32)
  let bh = b.w2.to_uint64() | (b.w3.to_uint64() << 32)
  w_pair64(al + bl, ah + bh)
}

///|
/// Loads a 4-word constant entry from a flat `UInt32` table.
#inline
pub fn w_ld_tbl(arr : FixedArray[UInt32], idx : Int32) -> Word4 {
  let b = idx * 4
  {
    w0: arr.unsafe_get(b),
    w1: arr.unsafe_get(b + 1),
    w2: arr.unsafe_get(b + 2),
    w3: arr.unsafe_get(b + 3),
  }
}

///|
/// Loads 16 bytes in little-endian order from `Bytes`.
#inline
pub fn w_ld_bytes(data : Bytes, off : Int32) -> Word4 {
  {
    w0: @buf.read_uint32_le(data, off),
    w1: @buf.read_uint32_le(data, off + 4),
    w2: @buf.read_uint32_le(data, off + 8),
    w3: @buf.read_uint32_le(data, off + 12),
  }
}

///|
/// Loads 16 bytes in little-endian order from `FixedArray[Byte]`.
#inline
pub fn w_ld_fixed(data : FixedArray[Byte], off : Int32) -> Word4 {
  {
    w0: @buf.fixedarray_read_uint32_le(data, off),
    w1: @buf.fixedarray_read_uint32_le(data, off + 4),
    w2: @buf.fixedarray_read_uint32_le(data, off + 8),
    w3: @buf.fixedarray_read_uint32_le(data, off + 12),
  }
}

///|
/// Stores 16 bytes in little-endian order into `FixedArray[Byte]`.
#inline
pub fn w_st_fixed(dst : FixedArray[Byte], off : Int32, v : Word4) -> Unit {
  @buf.fixedarray_write_uint32_le(dst, off, v.w0)
  @buf.fixedarray_write_uint32_le(dst, off + 4, v.w1)
  @buf.fixedarray_write_uint32_le(dst, off + 8, v.w2)
  @buf.fixedarray_write_uint32_le(dst, off + 12, v.w3)
}

///|
/// Interleaves the low and high 64-bit bytes (`vzip1q_u8`/`punpcklbw` equivalent).
#inline
pub fn w_zip8(v : Word4) -> Word4 {
  let b0 = v.w0 & 0xFFU
  let b1 = (v.w0 >> 8) & 0xFFU
  let b2 = (v.w0 >> 16) & 0xFFU
  let b3 = v.w0 >> 24
  let b4 = v.w1 & 0xFFU
  let b5 = (v.w1 >> 8) & 0xFFU
  let b6 = (v.w1 >> 16) & 0xFFU
  let b7 = v.w1 >> 24
  let b8 = v.w2 & 0xFFU
  let b9 = (v.w2 >> 8) & 0xFFU
  let b10 = (v.w2 >> 16) & 0xFFU
  let b11 = v.w2 >> 24
  let b12 = v.w3 & 0xFFU
  let b13 = (v.w3 >> 8) & 0xFFU
  let b14 = (v.w3 >> 16) & 0xFFU
  let b15 = v.w3 >> 24
  {
    w0: b0 | (b8 << 8) | (b1 << 16) | (b9 << 24),
    w1: b2 | (b10 << 8) | (b3 << 16) | (b11 << 24),
    w2: b4 | (b12 << 8) | (b5 << 16) | (b13 << 24),
    w3: b6 | (b14 << 8) | (b7 << 16) | (b15 << 24),
  }
}

///|
/// One AES round followed by round key XOR.
#inline
pub fn w_pre_r1(a : Word4, b : Word4) -> Word4 {
  let s0 = a.w0 ^ b.w0
  let s1 = a.w1 ^ b.w1
  let s2 = a.w2 ^ b.w2
  let s3 = a.w3 ^ b.w3
  let (w0, w1, w2, w3) = aes_enc_words_scalar(
    tbls.t0,
    tbls.t1,
    tbls.t2,
    tbls.t3,
    s0,
    s1,
    s2,
    s3,
  )
  { w0, w1, w2, w3, }
}

///|
/// Final AES round (ShiftRows + SubBytes without MixColumns) followed by key XOR.
#inline
pub fn w_pre_fl(a : Word4, b : Word4) -> Word4 {
  let c0 = a.w0 ^ b.w0
  let c1 = a.w1 ^ b.w1
  let c2 = a.w2 ^ b.w2
  let c3 = a.w3 ^ b.w3
  let sb = tbls.sbox
  let w0 = sb.unsafe_get((c0 & 0xFFU).reinterpret_as_int()).to_uint() |
    (sb.unsafe_get(((c1 >> 8) & 0xFFU).reinterpret_as_int()).to_uint() << 8) |
    (sb.unsafe_get(((c2 >> 16) & 0xFFU).reinterpret_as_int()).to_uint() << 16) |
    (sb.unsafe_get((c3 >> 24).reinterpret_as_int()).to_uint() << 24)
  let w1 = sb.unsafe_get((c1 & 0xFFU).reinterpret_as_int()).to_uint() |
    (sb.unsafe_get(((c2 >> 8) & 0xFFU).reinterpret_as_int()).to_uint() << 8) |
    (sb.unsafe_get(((c3 >> 16) & 0xFFU).reinterpret_as_int()).to_uint() << 16) |
    (sb.unsafe_get((c0 >> 24).reinterpret_as_int()).to_uint() << 24)
  let w2 = sb.unsafe_get((c2 & 0xFFU).reinterpret_as_int()).to_uint() |
    (sb.unsafe_get(((c3 >> 8) & 0xFFU).reinterpret_as_int()).to_uint() << 8) |
    (sb.unsafe_get(((c0 >> 16) & 0xFFU).reinterpret_as_int()).to_uint() << 16) |
    (sb.unsafe_get((c1 >> 24).reinterpret_as_int()).to_uint() << 24)
  let w3 = sb.unsafe_get((c3 & 0xFFU).reinterpret_as_int()).to_uint() |
    (sb.unsafe_get(((c0 >> 8) & 0xFFU).reinterpret_as_int()).to_uint() << 8) |
    (sb.unsafe_get(((c1 >> 16) & 0xFFU).reinterpret_as_int()).to_uint() << 16) |
    (sb.unsafe_get((c2 >> 24).reinterpret_as_int()).to_uint() << 24)
  { w0, w1, w2, w3, }
}

///|
/// Computes the upper 128 bits of the 256-bit `ihash` digest when requested.
#inline
pub fn w_finalize_hi(
  lo : Word4,
  q1 : Word4,
  lk : Word4,
  want_hi : Bool,
) -> Word4 {
  if !want_hi {
    return w_zero
  }
  let c1 = w_ld_tbl(tbls.fin, 1)
  let c2 = w_ld_tbl(tbls.fin, 2)
  w_pre_r1(w_pre_r1(w_pre_r1(lo, w_xor(q1, c1)), lk), c2)
}

///|
/// Finalizes four accumulated lanes into the 128-bit or 256-bit `ihash` output.
#inline
pub fn w_finalize4(
  l0 : Word4,
  l1 : Word4,
  l2 : Word4,
  l3 : Word4,
  lk : Word4,
  want_hi : Bool,
) -> (Word4, Word4) {
  let q0a = w_pre_fl(l0, lk)
  let q1 = w_add64(w_pre_r1(l1, w_zero), l3)
  let q1z = w_zip8(q1)
  let sa = w_pre_r1(q0a, l2)
  let u = w_pre_r1(sa, q1z)
  let lo = w_add64(w_pre_r1(u, w_zero), u)
  (lo, w_finalize_hi(lo, q1z, lk, want_hi))
}

///|
/// Loads a short input (`0..16` bytes) from `Bytes` with length-preserving mixing.
#inline
pub fn w_load_short_bytes(data : Bytes, off : Int32, len : Int32) -> Word4 {
  if len >= 8 {
    if len == 16 {
      return w_ld_bytes(data, off)
    }
    let t = off + len - 8
    return {
      w0: @buf.read_uint32_le(data, off),
      w1: @buf.read_uint32_le(data, off + 4),
      w2: @buf.read_uint32_le(data, t),
      w3: @buf.read_uint32_le(data, t + 4),
    }
  }
  if len >= 4 {
    let t = off + len - 4
    return {
      w0: @buf.read_uint32_le(data, off),
      w1: @buf.read_uint32_le(data, t),
      w2: 0U,
      w3: 0U,
    }
  }
  if len > 0 {
    let v = data.unsafe_get(off).to_uint() |
      (data.unsafe_get(off + (len >> 1)).to_uint() << 8) |
      (data.unsafe_get(off + len - 1).to_uint() << 16)
    return { w0: v, w1: 0U, w2: 0U, w3: 0U, }
  }
  w_zero
}

///|
/// Loads a short input (`0..16` bytes) from `FixedArray[Byte]`.
#inline
pub fn w_load_short_fixed(
  data : FixedArray[Byte],
  off : Int32,
  len : Int32,
) -> Word4 {
  if len >= 8 {
    if len == 16 {
      return w_ld_fixed(data, off)
    }
    let t = off + len - 8
    return {
      w0: @buf.fixedarray_read_uint32_le(data, off),
      w1: @buf.fixedarray_read_uint32_le(data, off + 4),
      w2: @buf.fixedarray_read_uint32_le(data, t),
      w3: @buf.fixedarray_read_uint32_le(data, t + 4),
    }
  }
  if len >= 4 {
    let t = off + len - 4
    return {
      w0: @buf.fixedarray_read_uint32_le(data, off),
      w1: @buf.fixedarray_read_uint32_le(data, t),
      w2: 0U,
      w3: 0U,
    }
  }
  if len > 0 {
    let v = data.unsafe_get(off).to_uint() |
      (data.unsafe_get(off + (len >> 1)).to_uint() << 8) |
      (data.unsafe_get(off + len - 1).to_uint() << 16)
    return { w0: v, w1: 0U, w2: 0U, w3: 0U, }
  }
  w_zero
}

///|
/// Expands a 64-bit seed into a 128-bit whitened seed vector.
#inline
pub fn w_expand_seed(seed : UInt64) -> Word4 {
  if seed == 0UL {
    w_ld_tbl(tbls.sv0, 0)
  } else {
    w_pre_r1(w_pair64(seed, seed), w_ld_tbl(tbls.fin, 6))
  }
}

///|
/// Returns the lane key adjusted by the expanded seed vector.
#inline
pub fn w_lane_key(
  lp : FixedArray[UInt32],
  idx : Int32,
  seed0 : Bool,
  sv : Word4,
) -> Word4 {
  let k = w_ld_tbl(lp, idx)
  if seed0 {
    k
  } else {
    w_xor(sv, k)
  }
}

///|
/// Portable scalar compression for short messages up to 64 bytes.
pub fn w_compress_short(
  is_fixed : Bool,
  bsrc : Bytes,
  fsrc : FixedArray[Byte],
  off : Int32,
  len : Int32,
  seed : UInt64,
  want_hi : Bool,
) -> (Word4, Word4) {
  let seed0 = seed == 0UL
  let lk = w_dup32(len.reinterpret_as_uint())
  if len <= 16 {
    let b = if is_fixed {
      w_load_short_fixed(fsrc, off, len)
    } else {
      w_load_short_bytes(bsrc, off, len)
    }
    let sv = w_expand_seed(seed)
    let u = w_pre_r1(w_pre_r1(b, sv), lk)
    let lo = w_add64(w_pre_r1(u, w_zero), u)
    return (lo, w_finalize_hi(lo, sv, lk, want_hi))
  }
  let sv = if seed0 { w_zero } else { w_expand_seed(seed) }
  let lp = if seed0 { tbls.lane_sv0 } else { tbls.lane }
  if len <= 32 {
    let b0 = if is_fixed {
      w_ld_fixed(fsrc, off)
    } else {
      w_ld_bytes(bsrc, off)
    }
    let b1 = if is_fixed {
      w_ld_fixed(fsrc, off + len - 16)
    } else {
      w_ld_bytes(bsrc, off + len - 16)
    }
    let k0 = w_lane_key(lp, 0, seed0, sv)
    let k1 = w_lane_key(lp, 1, seed0, sv)
    let a = w_pre_r1(b0, k0)
    let c = w_pre_r1(b1, k1)
    let a2 = w_pre_r1(a, lk)
    let u = w_pre_r1(a2, c)
    let lo = w_add64(w_pre_r1(u, w_zero), u)
    return (lo, w_finalize_hi(lo, c, lk, want_hi))
  }
  if len <= 64 {
    let k0 = w_lane_key(lp, 0, seed0, sv)
    let k1 = w_lane_key(lp, 1, seed0, sv)
    let k2 = w_lane_key(lp, 2, seed0, sv)
    let k3 = w_lane_key(lp, 3, seed0, sv)
    let b0 = if is_fixed {
      w_ld_fixed(fsrc, off)
    } else {
      w_ld_bytes(bsrc, off)
    }
    let b1 = if is_fixed {
      w_ld_fixed(fsrc, off + 16)
    } else {
      w_ld_bytes(bsrc, off + 16)
    }
    let t = off + len - 32
    let b2 = if is_fixed { w_ld_fixed(fsrc, t) } else { w_ld_bytes(bsrc, t) }
    let b3 = if is_fixed {
      w_ld_fixed(fsrc, t + 16)
    } else {
      w_ld_bytes(bsrc, t + 16)
    }
    return w_finalize4(
      w_pre_r1(b0, k0),
      w_pre_r1(b1, k1),
      w_pre_r1(b2, k2),
      w_pre_r1(b3, k3),
      lk,
      want_hi,
    )
  }
  let h0 = if is_fixed { w_ld_fixed(fsrc, off) } else { w_ld_bytes(bsrc, off) }
  let h1 = if is_fixed {
    w_ld_fixed(fsrc, off + 16)
  } else {
    w_ld_bytes(bsrc, off + 16)
  }
  let h2 = if is_fixed {
    w_ld_fixed(fsrc, off + 32)
  } else {
    w_ld_bytes(bsrc, off + 32)
  }
  let h3 = if is_fixed {
    w_ld_fixed(fsrc, off + 48)
  } else {
    w_ld_bytes(bsrc, off + 48)
  }
  let mut a0 = w_pre_r1(w_lane_key(lp, 0, seed0, sv), h0)
  let mut a1 = w_pre_r1(w_lane_key(lp, 1, seed0, sv), h1)
  let mut a2 = w_pre_r1(w_lane_key(lp, 2, seed0, sv), h2)
  let mut a3 = w_pre_r1(w_lane_key(lp, 3, seed0, sv), h3)
  let t = off + len - 64
  let t0 = if is_fixed { w_ld_fixed(fsrc, t) } else { w_ld_bytes(bsrc, t) }
  let t1 = if is_fixed {
    w_ld_fixed(fsrc, t + 16)
  } else {
    w_ld_bytes(bsrc, t + 16)
  }
  let t2 = if is_fixed {
    w_ld_fixed(fsrc, t + 32)
  } else {
    w_ld_bytes(bsrc, t + 32)
  }
  let t3 = if is_fixed {
    w_ld_fixed(fsrc, t + 48)
  } else {
    w_ld_bytes(bsrc, t + 48)
  }
  a0 = w_pre_r1(a0, w_add64(t2, h2))
  a1 = w_pre_r1(a1, w_add64(t3, h3))
  a2 = w_pre_r1(a2, w_add64(t0, h0))
  a3 = w_pre_r1(a3, w_add64(t1, h1))
  w_finalize4(a0, a1, a2, a3, lk, want_hi)
}
