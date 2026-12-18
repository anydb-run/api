///|
/// Scalar / SWAR fallback kernels for non-linear-memory backends (`wasm-gc`, `js`).

///|
#inline
fn rotl1_u32(v : UInt32) -> UInt32 {
  (v << 1) | (v >> 31)
}

///|
#inline
fn rotr1_u32(v : UInt32) -> UInt32 {
  (v >> 1) | (v << 31)
}

///|
#inline
fn read_u64_le(buf : FixedArray[Byte], off : Int32) -> UInt64 {
  let lo = buf.unsafe_get(off).to_uint64() |
    (buf.unsafe_get(off + 1).to_uint64() << 8) |
    (buf.unsafe_get(off + 2).to_uint64() << 16) |
    (buf.unsafe_get(off + 3).to_uint64() << 24)
  let hi = buf.unsafe_get(off + 4).to_uint64() |
    (buf.unsafe_get(off + 5).to_uint64() << 8) |
    (buf.unsafe_get(off + 6).to_uint64() << 16) |
    (buf.unsafe_get(off + 7).to_uint64() << 24)
  lo | (hi << 32)
}

///|
pub fn simd_is_ascii(data : FixedArray[Byte], off : Int32, len : Int32) -> Bool {
  let mut i = 0
  while i + 8 <= len {
    if (read_u64_le(data, off + i) & 0x8080_8080_8080_8080UL) != 0UL {
      return false
    }
    i += 8
  }
  while i < len {
    if data.unsafe_get(off + i) >= b'\x80' {
      return false
    }
    i += 1
  }
  true
}

///|
pub fn simd_minmax(
  data : FixedArray[Byte],
  off : Int32,
  len : Int32,
) -> (Byte, Byte) {
  let mut lo = b'\xFF'
  let mut hi = b'\x00'
  for i in 0..<len {
    let b = data.unsafe_get(off + i)
    if b < lo {
      lo = b
    }
    if b > hi {
      hi = b
    }
  }
  (lo, hi)
}

///|
pub fn simd_sum_and_max(
  data : FixedArray[Byte],
  off : Int32,
  len : Int32,
) -> (UInt64, Byte) {
  let mut sum = 0UL
  let mut hi = b'\x00'
  for i in 0..<len {
    let b = data.unsafe_get(off + i)
    sum = sum + b.to_uint64()
    if b > hi {
      hi = b
    }
  }
  (sum, hi)
}

///|
pub fn simd_pack_nibble(
  src : FixedArray[Byte],
  soff : Int32,
  base : Byte,
  dst : FixedArray[Byte],
  doff : Int32,
  pair_n : Int32,
) -> Unit {
  for p in 0..<pair_n {
    let s = soff + p * 2
    let lo = (src.unsafe_get(s) - base) & b'\x0F'
    let hi = (src.unsafe_get(s + 1) - base) & b'\x0F'
    dst.unsafe_set(doff + p, lo | (hi << 4))
  }
}

///|
pub fn simd_unpack_nibble(
  packed : FixedArray[Byte],
  poff : Int32,
  base : Byte,
  dst : FixedArray[Byte],
  doff : Int32,
  pair_n : Int32,
) -> Byte {
  let mut hi_nib = b'\x00'
  for p in 0..<pair_n {
    let b = packed.unsafe_get(poff + p)
    let l = b & b'\x0F'
    let h = b >> 4
    if l > hi_nib {
      hi_nib = l
    }
    if h > hi_nib {
      hi_nib = h
    }
    let d = doff + p * 2
    dst.unsafe_set(d, base + l)
    dst.unsafe_set(d + 1, base + h)
  }
  hi_nib
}

///|
pub fn simd_pack_pfor(
  src : FixedArray[Byte],
  soff : Int32,
  base : Byte,
  dst : FixedArray[Byte],
  doff : Int32,
  pair_n : Int32,
  esc_out : FixedArray[Byte],
) -> Int32 {
  let mut ek = 0
  for p in 0..<pair_n {
    let s = soff + p * 2
    let orig0 = src.unsafe_get(s)
    let mut d0 = orig0 - base
    if d0 >= b'\x0F' {
      esc_out.unsafe_set(ek, orig0)
      ek += 1
      d0 = b'\x0F'
    }
    let orig1 = src.unsafe_get(s + 1)
    let mut d1 = orig1 - base
    if d1 >= b'\x0F' {
      esc_out.unsafe_set(ek, orig1)
      ek += 1
      d1 = b'\x0F'
    }
    dst.unsafe_set(doff + p, d0 | (d1 << 4))
  }
  ek
}

///|
pub fn simd_unpfor_nibble(
  packed : FixedArray[Byte],
  poff : Int32,
  base : Byte,
  n : Int32,
  dst : FixedArray[Byte],
  doff : Int32,
  esc_data : FixedArray[Byte],
  esc_off : Int32,
  esc_len : Int32,
) -> Int32 {
  let pair_n = n / 2
  let mut ek = 0
  for p in 0..<pair_n {
    let b = packed.unsafe_get(poff + p)
    let l = b & b'\x0F'
    let h = b >> 4
    let d = doff + p * 2
    if l == b'\x0F' {
      if ek >= esc_len {
        return -1
      }
      dst.unsafe_set(d, esc_data.unsafe_get(esc_off + ek))
      ek += 1
    } else {
      dst.unsafe_set(d, base + l)
    }
    if h == b'\x0F' {
      if ek >= esc_len {
        return -1
      }
      dst.unsafe_set(d + 1, esc_data.unsafe_get(esc_off + ek))
      ek += 1
    } else {
      dst.unsafe_set(d + 1, base + h)
    }
  }
  if (n & 1) == 1 {
    let l = packed.unsafe_get(poff + pair_n) & b'\x0F'
    let d = doff + n - 1
    if l == b'\x0F' {
      if ek >= esc_len {
        return -1
      }
      dst.unsafe_set(d, esc_data.unsafe_get(esc_off + ek))
      ek += 1
    } else {
      dst.unsafe_set(d, base + l)
    }
  }
  ek
}

///|
pub fn simd_utf16_ascii_copy(
  s : String,
  out : FixedArray[Byte],
  base_off : Int32,
) -> Bool {
  let len = s.length()
  if len == 0 {
    return true
  }
  let mut acc = 0
  for i in 0..<len {
    let c = s.unsafe_get(i).to_int()
    acc = acc | c
    out.unsafe_set(base_off + i, c.to_byte())
  }
  acc < 0x80
}

///|
pub fn simd_ascii_to_utf16le(
  src : FixedArray[Byte],
  off : Int32,
  len : Int32,
) -> Bytes? {
  ignore((src, off, len))
  None
}

///|
pub fn simd_split_u32_planes(
  src : FixedArray[UInt32],
  n : Int32,
  base : UInt32,
  w : Int32,
  d0 : FixedArray[Byte],
  o0 : Int32,
  d1 : FixedArray[Byte],
  o1 : Int32,
  d2 : FixedArray[Byte],
  o2 : Int32,
  d3 : FixedArray[Byte],
  o3 : Int32,
) -> Unit {
  match w {
    1 =>
      for i in 0..<n {
        d0.unsafe_set(o0 + i, (src.unsafe_get(i) - base).to_byte())
      }
    2 =>
      for i in 0..<n {
        let d = src.unsafe_get(i) - base
        d0.unsafe_set(o0 + i, d.to_byte())
        d1.unsafe_set(o1 + i, (d >> 8).to_byte())
      }
    3 =>
      for i in 0..<n {
        let d = src.unsafe_get(i) - base
        d0.unsafe_set(o0 + i, d.to_byte())
        d1.unsafe_set(o1 + i, (d >> 8).to_byte())
        d2.unsafe_set(o2 + i, (d >> 16).to_byte())
      }
    _ =>
      for i in 0..<n {
        let d = src.unsafe_get(i) - base
        d0.unsafe_set(o0 + i, d.to_byte())
        d1.unsafe_set(o1 + i, (d >> 8).to_byte())
        d2.unsafe_set(o2 + i, (d >> 16).to_byte())
        d3.unsafe_set(o3 + i, (d >> 24).to_byte())
      }
  }
}

///|
pub fn simd_split_f32_planes(
  src : FixedArray[UInt32],
  n : Int32,
  d0 : FixedArray[Byte],
  o0 : Int32,
  d1 : FixedArray[Byte],
  o1 : Int32,
  d2 : FixedArray[Byte],
  o2 : Int32,
  d3 : FixedArray[Byte],
  o3 : Int32,
) -> Unit {
  for i in 0..<n {
    let r = rotl1_u32(src.unsafe_get(i))
    d0.unsafe_set(o0 + i, r.to_byte())
    d1.unsafe_set(o1 + i, (r >> 8).to_byte())
    d2.unsafe_set(o2 + i, (r >> 16).to_byte())
    d3.unsafe_set(o3 + i, (r >> 24).to_byte())
  }
}

///|
pub fn simd_merge_u32_add(
  w : Int32,
  n : Int32,
  base : UInt32,
  d0 : FixedArray[Byte],
  o0 : Int32,
  d1 : FixedArray[Byte],
  o1 : Int32,
  d2 : FixedArray[Byte],
  o2 : Int32,
  d3 : FixedArray[Byte],
  o3 : Int32,
  dst : FixedArray[UInt32],
) -> Unit {
  match w {
    1 =>
      for i in 0..<n {
        dst.unsafe_set(i, d0.unsafe_get(o0 + i).to_uint() + base)
      }
    2 =>
      for i in 0..<n {
        let v = d0.unsafe_get(o0 + i).to_uint() |
          (d1.unsafe_get(o1 + i).to_uint() << 8)
        dst.unsafe_set(i, v + base)
      }
    3 =>
      for i in 0..<n {
        let v = d0.unsafe_get(o0 + i).to_uint() |
          (d1.unsafe_get(o1 + i).to_uint() << 8) |
          (d2.unsafe_get(o2 + i).to_uint() << 16)
        dst.unsafe_set(i, v + base)
      }
    _ =>
      for i in 0..<n {
        let v = d0.unsafe_get(o0 + i).to_uint() |
          (d1.unsafe_get(o1 + i).to_uint() << 8) |
          (d2.unsafe_get(o2 + i).to_uint() << 16) |
          (d3.unsafe_get(o3 + i).to_uint() << 24)
        dst.unsafe_set(i, v + base)
      }
  }
}

///|
pub fn simd_merge_f32_rotr1(
  n : Int32,
  d0 : FixedArray[Byte],
  o0 : Int32,
  d1 : FixedArray[Byte],
  o1 : Int32,
  d2 : FixedArray[Byte],
  o2 : Int32,
  d3 : FixedArray[Byte],
  o3 : Int32,
  dst : FixedArray[UInt32],
) -> Unit {
  for i in 0..<n {
    let b0 = d0.unsafe_get(o0 + i).to_uint()
    let b1 = d1.unsafe_get(o1 + i).to_uint()
    let b2 = d2.unsafe_get(o2 + i).to_uint()
    let b3 = d3.unsafe_get(o3 + i).to_uint()
    dst.unsafe_set(i, rotr1_u32(b0 | (b1 << 8) | (b2 << 16) | (b3 << 24)))
  }
}
