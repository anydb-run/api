///|
#warnings("-alert_experimental")
let zero_v128 : V128 = @simd.i32x4_const(0U, 0U, 0U, 0U)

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
#warnings("-alert_experimental")
#inline
fn v128_hmin_u8(v : V128) -> Byte {
  let a = @simd.i8x16_min_u(
    v,
    @simd.i8x16_shuffle(
      v, v, 8, 9, 10, 11, 12, 13, 14, 15, 0, 1, 2, 3, 4, 5, 6, 7,
    ),
  )
  let b = @simd.i8x16_min_u(
    a,
    @simd.i8x16_shuffle(
      a, a, 4, 5, 6, 7, 0, 1, 2, 3, 12, 13, 14, 15, 8, 9, 10, 11,
    ),
  )
  let c = @simd.i8x16_min_u(
    b,
    @simd.i8x16_shuffle(
      b, b, 2, 3, 0, 1, 6, 7, 4, 5, 10, 11, 8, 9, 14, 15, 12, 13,
    ),
  )
  let d = @simd.i8x16_min_u(
    c,
    @simd.i8x16_shuffle(
      c, c, 1, 0, 3, 2, 5, 4, 7, 6, 9, 8, 11, 10, 13, 12, 15, 14,
    ),
  )
  @simd.i8x16_extract_lane_u(d, 0).to_byte()
}

///|
#warnings("-alert_experimental")
#inline
fn v128_hmax_u8(v : V128) -> Byte {
  let a = @simd.i8x16_max_u(
    v,
    @simd.i8x16_shuffle(
      v, v, 8, 9, 10, 11, 12, 13, 14, 15, 0, 1, 2, 3, 4, 5, 6, 7,
    ),
  )
  let b = @simd.i8x16_max_u(
    a,
    @simd.i8x16_shuffle(
      a, a, 4, 5, 6, 7, 0, 1, 2, 3, 12, 13, 14, 15, 8, 9, 10, 11,
    ),
  )
  let c = @simd.i8x16_max_u(
    b,
    @simd.i8x16_shuffle(
      b, b, 2, 3, 0, 1, 6, 7, 4, 5, 10, 11, 8, 9, 14, 15, 12, 13,
    ),
  )
  let d = @simd.i8x16_max_u(
    c,
    @simd.i8x16_shuffle(
      c, c, 1, 0, 3, 2, 5, 4, 7, 6, 9, 8, 11, 10, 13, 12, 15, 14,
    ),
  )
  @simd.i8x16_extract_lane_u(d, 0).to_byte()
}

///|
#warnings("-alert_experimental")
#inline
fn v128_load_u32x4(src : FixedArray[UInt32], off : Int32) -> V128 {
  @simd.i32x4_const(
    src.unsafe_get(off),
    src.unsafe_get(off + 1),
    src.unsafe_get(off + 2),
    src.unsafe_get(off + 3),
  )
}

///|
#warnings("-alert_experimental")
#inline
fn v128_store_u32x4(dst : FixedArray[UInt32], off : Int32, v : V128) -> Unit {
  dst.unsafe_set(off, @simd.i32x4_extract_lane(v, 0))
  dst.unsafe_set(off + 1, @simd.i32x4_extract_lane(v, 1))
  dst.unsafe_set(off + 2, @simd.i32x4_extract_lane(v, 2))
  dst.unsafe_set(off + 3, @simd.i32x4_extract_lane(v, 3))
}

///|
/// Returns `true` if every byte in `data[off:off+len]` is `< 0x80`.
#warnings("-alert_experimental")
pub fn simd_is_ascii(data : FixedArray[Byte], off : Int32, len : Int32) -> Bool {
  let mut i = 0
  while i + 16 <= len {
    let v = @simd.v128_load(data, off + i)
    if @simd.i8x16_bitmask(v) != 0 {
      return false
    }
    i += 16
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
/// Returns `(min, max)` over `data[off:off+len]`.
#warnings("-alert_experimental")
pub fn simd_minmax(
  data : FixedArray[Byte],
  off : Int32,
  len : Int32,
) -> (Byte, Byte) {
  if len == 0 {
    return (b'\xFF', b'\x00')
  }
  let mut i = 0
  let mut vmin = @simd.i8x16_splat(b'\xFF')
  let mut vmax = @simd.i8x16_splat(b'\x00')
  let has_vec = len >= 16
  while i + 16 <= len {
    let v = @simd.v128_load(data, off + i)
    vmin = @simd.i8x16_min_u(vmin, v)
    vmax = @simd.i8x16_max_u(vmax, v)
    i += 16
  }
  let mut lo = b'\xFF'
  let mut hi = b'\x00'
  if has_vec {
    lo = v128_hmin_u8(vmin)
    hi = v128_hmax_u8(vmax)
  }
  while i < len {
    let b = data.unsafe_get(off + i)
    if b < lo {
      lo = b
    }
    if b > hi {
      hi = b
    }
    i += 1
  }
  (lo, hi)
}

///|
/// Returns `(sum, max)` over all bytes in `data[off:off+len]`.
#warnings("-alert_experimental")
pub fn simd_sum_and_max(
  data : FixedArray[Byte],
  off : Int32,
  len : Int32,
) -> (UInt64, Byte) {
  if len == 0 {
    return (0UL, b'\x00')
  }
  let mut i = 0
  let mut sum = 0UL
  let mut vmax = @simd.i8x16_splat(b'\x00')
  let has_vec = len >= 16
  while i + 16 <= len {
    let mut acc = zero_v128
    let chunk_end = if i + 65536 <= len { i + 65536 } else { len }
    while i + 16 <= chunk_end {
      let v = @simd.v128_load(data, off + i)
      vmax = @simd.i8x16_max_u(vmax, v)
      let p16 = @simd.i16x8_extadd_pairwise_i8x16_u(v)
      let p32 = @simd.i32x4_extadd_pairwise_i16x8_u(p16)
      acc = @simd.i32x4_add(acc, p32)
      i += 16
    }
    sum = sum +
      @simd.i32x4_extract_lane(acc, 0).to_uint64() +
      @simd.i32x4_extract_lane(acc, 1).to_uint64() +
      @simd.i32x4_extract_lane(acc, 2).to_uint64() +
      @simd.i32x4_extract_lane(acc, 3).to_uint64()
  }
  let mut hi = b'\x00'
  if has_vec {
    hi = v128_hmax_u8(vmax)
  }
  while i < len {
    let b = data.unsafe_get(off + i)
    sum = sum + b.to_uint64()
    if b > hi {
      hi = b
    }
    i += 1
  }
  (sum, hi)
}

///|
/// Packs `pair_n` byte pairs `(src - base)` (each `< 16`) into `dst`.
#warnings("-alert_experimental")
pub fn simd_pack_nibble(
  src : FixedArray[Byte],
  soff : Int32,
  base : Byte,
  dst : FixedArray[Byte],
  doff : Int32,
  pair_n : Int32,
) -> Unit {
  let vbase = @simd.i8x16_splat(base)
  let mut p = 0
  while p + 16 <= pair_n {
    let s = soff + p * 2
    let v0 = @simd.i8x16_sub(@simd.v128_load(src, s), vbase)
    let v1 = @simd.i8x16_sub(@simd.v128_load(src, s + 16), vbase)
    let evens = @simd.i8x16_shuffle(
      v0, v1, 0, 2, 4, 6, 8, 10, 12, 14, 16, 18, 20, 22, 24, 26, 28, 30,
    )
    let odds = @simd.i8x16_shuffle(
      v0, v1, 1, 3, 5, 7, 9, 11, 13, 15, 17, 19, 21, 23, 25, 27, 29, 31,
    )
    let packed = @simd.v128_or_(evens, @simd.i8x16_shl(odds, 4))
    @simd.v128_store(dst, doff + p, packed)
    p += 16
  }
  while p < pair_n {
    let s = soff + p * 2
    let lo = (src.unsafe_get(s) - base) & b'\x0F'
    let hi = (src.unsafe_get(s + 1) - base) & b'\x0F'
    dst.unsafe_set(doff + p, lo | (hi << 4))
    p += 1
  }
}

///|
/// Expands `pair_n` packed bytes (`2 * pair_n` nibbles) into `dst`, returning the max nibble seen.
#warnings("-alert_experimental")
pub fn simd_unpack_nibble(
  packed : FixedArray[Byte],
  poff : Int32,
  base : Byte,
  dst : FixedArray[Byte],
  doff : Int32,
  pair_n : Int32,
) -> Byte {
  let vbase = @simd.i8x16_splat(base)
  let mask0f = @simd.i8x16_splat(b'\x0F')
  let mut vmax = @simd.i8x16_splat(b'\x00')
  let mut p = 0
  let has_vec = pair_n >= 16
  while p + 16 <= pair_n {
    let v = @simd.v128_load(packed, poff + p)
    let lo = @simd.v128_and_(v, mask0f)
    let hi = @simd.i8x16_shr_u(v, 4)
    vmax = @simd.i8x16_max_u(vmax, @simd.i8x16_max_u(lo, hi))
    let lo_v = @simd.i8x16_add(lo, vbase)
    let hi_v = @simd.i8x16_add(hi, vbase)
    let out0 = @simd.i8x16_shuffle(
      lo_v, hi_v, 0, 16, 1, 17, 2, 18, 3, 19, 4, 20, 5, 21, 6, 22, 7, 23,
    )
    let out1 = @simd.i8x16_shuffle(
      lo_v, hi_v, 8, 24, 9, 25, 10, 26, 11, 27, 12, 28, 13, 29, 14, 30, 15, 31,
    )
    let d = doff + p * 2
    @simd.v128_store(dst, d, out0)
    @simd.v128_store(dst, d + 16, out1)
    p += 16
  }
  let mut hi_nib = b'\x00'
  if has_vec {
    hi_nib = v128_hmax_u8(vmax)
  }
  while p < pair_n {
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
    p += 1
  }
  hi_nib
}

///|
/// Packs `pair_n` byte pairs `(src - base)` into nibbles, clamping `>= 15` to `15`
/// and writing escaped original bytes into `esc_out[0..]`; returns escapes written.
#warnings("-alert_experimental")
pub fn simd_pack_pfor(
  src : FixedArray[Byte],
  soff : Int32,
  base : Byte,
  dst : FixedArray[Byte],
  doff : Int32,
  pair_n : Int32,
  esc_out : FixedArray[Byte],
) -> Int32 {
  let vbase = @simd.i8x16_splat(base)
  let v15 = @simd.i8x16_splat(b'\x0F')
  let mut p = 0
  let mut ek = 0
  while p + 16 <= pair_n {
    let s = soff + p * 2
    let d0 = @simd.i8x16_sub(@simd.v128_load(src, s), vbase)
    let d1 = @simd.i8x16_sub(@simd.v128_load(src, s + 16), vbase)
    let m0 = @simd.i8x16_bitmask(@simd.i8x16_ge_u(d0, v15)).reinterpret_as_uint()
    let m1 = @simd.i8x16_bitmask(@simd.i8x16_ge_u(d1, v15)).reinterpret_as_uint()
    let (c0, c1) = if (m0 | m1) == 0U {
      (d0, d1)
    } else {
      let mut mm0 = m0
      while mm0 != 0U {
        let bit = mm0.ctz()
        esc_out.unsafe_set(ek, src.unsafe_get(s + bit))
        ek += 1
        mm0 = mm0 & (mm0 - 1U)
      }
      let mut mm1 = m1
      while mm1 != 0U {
        let bit = mm1.ctz()
        esc_out.unsafe_set(ek, src.unsafe_get(s + 16 + bit))
        ek += 1
        mm1 = mm1 & (mm1 - 1U)
      }
      (@simd.i8x16_min_u(d0, v15), @simd.i8x16_min_u(d1, v15))
    }
    let evens = @simd.i8x16_shuffle(
      c0, c1, 0, 2, 4, 6, 8, 10, 12, 14, 16, 18, 20, 22, 24, 26, 28, 30,
    )
    let odds = @simd.i8x16_shuffle(
      c0, c1, 1, 3, 5, 7, 9, 11, 13, 15, 17, 19, 21, 23, 25, 27, 29, 31,
    )
    @simd.v128_store(
      dst,
      doff + p,
      @simd.v128_or_(evens, @simd.i8x16_shl(odds, 4)),
    )
    p += 16
  }
  while p < pair_n {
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
    p += 1
  }
  ek
}

///|
/// Expands `n` PFOR nibbles with inline escape patching; returns escapes consumed,
/// or `-1` when escapes are exhausted.
#warnings("-alert_experimental")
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
  let vbase = @simd.i8x16_splat(base)
  let mask0f = @simd.i8x16_splat(b'\x0F')
  let mut p = 0
  let mut ek = 0
  while p + 16 <= pair_n {
    let v = @simd.v128_load(packed, poff + p)
    let lo = @simd.v128_and_(v, mask0f)
    let hi = @simd.i8x16_shr_u(v, 4)
    let lo_v = @simd.i8x16_add(lo, vbase)
    let hi_v = @simd.i8x16_add(hi, vbase)
    let out0 = @simd.i8x16_shuffle(
      lo_v, hi_v, 0, 16, 1, 17, 2, 18, 3, 19, 4, 20, 5, 21, 6, 22, 7, 23,
    )
    let out1 = @simd.i8x16_shuffle(
      lo_v, hi_v, 8, 24, 9, 25, 10, 26, 11, 27, 12, 28, 13, 29, 14, 30, 15, 31,
    )
    let d = doff + p * 2
    @simd.v128_store(dst, d, out0)
    @simd.v128_store(dst, d + 16, out1)
    let eq_lo = @simd.i8x16_eq(lo, mask0f)
    let eq_hi = @simd.i8x16_eq(hi, mask0f)
    if @simd.v128_any_true(@simd.v128_or_(eq_lo, eq_hi)) {
      let m0 = @simd.i8x16_bitmask(
        @simd.i8x16_shuffle(
          eq_lo, eq_hi, 0, 16, 1, 17, 2, 18, 3, 19, 4, 20, 5, 21, 6, 22, 7, 23,
        ),
      ).reinterpret_as_uint()
      let m1 = @simd.i8x16_bitmask(
        @simd.i8x16_shuffle(
          eq_lo, eq_hi, 8, 24, 9, 25, 10, 26, 11, 27, 12, 28, 13, 29, 14, 30, 15,
          31,
        ),
      ).reinterpret_as_uint()
      let mut mm0 = m0
      while mm0 != 0U {
        if ek >= esc_len {
          return -1
        }
        let bit = mm0.ctz()
        dst.unsafe_set(d + bit, esc_data.unsafe_get(esc_off + ek))
        ek += 1
        mm0 = mm0 & (mm0 - 1U)
      }
      let mut mm1 = m1
      while mm1 != 0U {
        if ek >= esc_len {
          return -1
        }
        let bit = mm1.ctz()
        dst.unsafe_set(d + 16 + bit, esc_data.unsafe_get(esc_off + ek))
        ek += 1
        mm1 = mm1 & (mm1 - 1U)
      }
    }
    p += 16
  }
  while p < pair_n {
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
    p += 1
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
/// Scans `s` (`len` UTF-16 code units) in a single speculative pass into `out[base_off..]`;
/// returns `true` if pure ASCII. Caller advances buffer length on `true`.
#warnings("-alert_experimental")
pub fn simd_utf16_ascii_copy(
  s : String,
  out : FixedArray[Byte],
  base_off : Int32,
) -> Bool {
  let len = s.length()
  if len == 0 {
    return true
  }
  if len < 16 {
    let mut acc = 0
    for j in 0..<len {
      let c = s.unsafe_get(j).to_int()
      acc = acc | c
      out.unsafe_set(base_off + j, c.to_byte())
    }
    return acc < 0x80
  }
  let hi_mask = @simd.i16x8_splat((0xFF80 : UInt16))
  let mut acc_vec = zero_v128
  let mut j = 0
  while j + 16 <= len {
    let v0 = @simd.v128_load_i16x8(s, j)
    let v1 = @simd.v128_load_i16x8(s, j + 8)
    acc_vec = @simd.v128_or_(acc_vec, @simd.v128_or_(v0, v1))
    @simd.v128_store(out, base_off + j, @simd.i8x16_narrow_i16x8_u(v0, v1))
    j += 16
  }
  if @simd.v128_any_true(@simd.v128_and_(acc_vec, hi_mask)) {
    return false
  }
  let mut acc = 0
  while j < len {
    let c = s.unsafe_get(j).to_int()
    acc = acc | c
    out.unsafe_set(base_off + j, c.to_byte())
    j += 1
  }
  acc < 0x80
}

///|
/// Widens `len` ASCII bytes from `src[off:off+len]` into UTF-16LE `Bytes`.
#warnings("-alert_experimental")
pub fn simd_ascii_to_utf16le(
  src : FixedArray[Byte],
  off : Int32,
  len : Int32,
) -> Bytes? {
  if len <= 0 {
    return Some(b"")
  }
  let out = FixedArray::make(len * 2, b'\x00')
  let zero = @simd.i8x16_splat(b'\x00')
  let mut i = 0
  while i + 16 <= len {
    let v = @simd.v128_load(src, off + i)
    let lo = @simd.i8x16_shuffle(
      v, zero, 0, 16, 1, 17, 2, 18, 3, 19, 4, 20, 5, 21, 6, 22, 7, 23,
    )
    let hi = @simd.i8x16_shuffle(
      v, zero, 8, 24, 9, 25, 10, 26, 11, 27, 12, 28, 13, 29, 14, 30, 15, 31,
    )
    let d = i * 2
    @simd.v128_store(out, d, lo)
    @simd.v128_store(out, d + 16, hi)
    i += 16
  }
  while i < len {
    out.unsafe_set(i * 2, src.unsafe_get(off + i))
    i += 1
  }
  Some(Bytes::from_array(out))
}

///|
/// Splits 4-byte `UInt` array (`src[0:n]`) after subtracting `base` into `w` (`1..=4`) byte planes.
#warnings("-alert_experimental")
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
  let vbase = @simd.i32x4_splat(base)
  let mut i = 0
  while i + 16 <= n {
    let a0 = @simd.i32x4_sub(v128_load_u32x4(src, i), vbase)
    let a1 = @simd.i32x4_sub(v128_load_u32x4(src, i + 4), vbase)
    let a2 = @simd.i32x4_sub(v128_load_u32x4(src, i + 8), vbase)
    let a3 = @simd.i32x4_sub(v128_load_u32x4(src, i + 12), vbase)
    let t0 = @simd.i8x16_shuffle(
      a0, a1, 0, 4, 8, 12, 16, 20, 24, 28, 1, 5, 9, 13, 17, 21, 25, 29,
    )
    let t1 = @simd.i8x16_shuffle(
      a2, a3, 0, 4, 8, 12, 16, 20, 24, 28, 1, 5, 9, 13, 17, 21, 25, 29,
    )
    let p0 = @simd.i8x16_shuffle(
      t0, t1, 0, 1, 2, 3, 4, 5, 6, 7, 16, 17, 18, 19, 20, 21, 22, 23,
    )
    @simd.v128_store(d0, o0 + i, p0)
    if w >= 2 {
      let p1 = @simd.i8x16_shuffle(
        t0, t1, 8, 9, 10, 11, 12, 13, 14, 15, 24, 25, 26, 27, 28, 29, 30, 31,
      )
      @simd.v128_store(d1, o1 + i, p1)
    }
    if w >= 3 {
      let u0 = @simd.i8x16_shuffle(
        a0, a1, 2, 6, 10, 14, 18, 22, 26, 30, 3, 7, 11, 15, 19, 23, 27, 31,
      )
      let u1 = @simd.i8x16_shuffle(
        a2, a3, 2, 6, 10, 14, 18, 22, 26, 30, 3, 7, 11, 15, 19, 23, 27, 31,
      )
      let p2 = @simd.i8x16_shuffle(
        u0, u1, 0, 1, 2, 3, 4, 5, 6, 7, 16, 17, 18, 19, 20, 21, 22, 23,
      )
      @simd.v128_store(d2, o2 + i, p2)
      if w >= 4 {
        let p3 = @simd.i8x16_shuffle(
          u0, u1, 8, 9, 10, 11, 12, 13, 14, 15, 24, 25, 26, 27, 28, 29, 30, 31,
        )
        @simd.v128_store(d3, o3 + i, p3)
      }
    }
    i += 16
  }
  while i < n {
    let d = src.unsafe_get(i) - base
    d0.unsafe_set(o0 + i, d.to_byte())
    if w >= 2 {
      d1.unsafe_set(o1 + i, (d >> 8).to_byte())
    }
    if w >= 3 {
      d2.unsafe_set(o2 + i, (d >> 16).to_byte())
    }
    if w >= 4 {
      d3.unsafe_set(o3 + i, (d >> 24).to_byte())
    }
    i += 1
  }
}

///|
/// Splits rotated `f32` words (`src[0:n]`) into 4 byte planes (`p0..p3`).
#warnings("-alert_experimental")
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
  let mut i = 0
  while i + 16 <= n {
    let x0 = v128_load_u32x4(src, i)
    let x1 = v128_load_u32x4(src, i + 4)
    let x2 = v128_load_u32x4(src, i + 8)
    let x3 = v128_load_u32x4(src, i + 12)
    let a0 = @simd.v128_or_(@simd.i32x4_shl(x0, 1), @simd.i32x4_shr_u(x0, 31))
    let a1 = @simd.v128_or_(@simd.i32x4_shl(x1, 1), @simd.i32x4_shr_u(x1, 31))
    let a2 = @simd.v128_or_(@simd.i32x4_shl(x2, 1), @simd.i32x4_shr_u(x2, 31))
    let a3 = @simd.v128_or_(@simd.i32x4_shl(x3, 1), @simd.i32x4_shr_u(x3, 31))
    let t0 = @simd.i8x16_shuffle(
      a0, a1, 0, 4, 8, 12, 16, 20, 24, 28, 1, 5, 9, 13, 17, 21, 25, 29,
    )
    let t1 = @simd.i8x16_shuffle(
      a2, a3, 0, 4, 8, 12, 16, 20, 24, 28, 1, 5, 9, 13, 17, 21, 25, 29,
    )
    let u0 = @simd.i8x16_shuffle(
      a0, a1, 2, 6, 10, 14, 18, 22, 26, 30, 3, 7, 11, 15, 19, 23, 27, 31,
    )
    let u1 = @simd.i8x16_shuffle(
      a2, a3, 2, 6, 10, 14, 18, 22, 26, 30, 3, 7, 11, 15, 19, 23, 27, 31,
    )
    @simd.v128_store(
      d0,
      o0 + i,
      @simd.i8x16_shuffle(
        t0, t1, 0, 1, 2, 3, 4, 5, 6, 7, 16, 17, 18, 19, 20, 21, 22, 23,
      ),
    )
    @simd.v128_store(
      d1,
      o1 + i,
      @simd.i8x16_shuffle(
        t0, t1, 8, 9, 10, 11, 12, 13, 14, 15, 24, 25, 26, 27, 28, 29, 30, 31,
      ),
    )
    @simd.v128_store(
      d2,
      o2 + i,
      @simd.i8x16_shuffle(
        u0, u1, 0, 1, 2, 3, 4, 5, 6, 7, 16, 17, 18, 19, 20, 21, 22, 23,
      ),
    )
    @simd.v128_store(
      d3,
      o3 + i,
      @simd.i8x16_shuffle(
        u0, u1, 8, 9, 10, 11, 12, 13, 14, 15, 24, 25, 26, 27, 28, 29, 30, 31,
      ),
    )
    i += 16
  }
  while i < n {
    let r = rotl1_u32(src.unsafe_get(i))
    d0.unsafe_set(o0 + i, r.to_byte())
    d1.unsafe_set(o1 + i, (r >> 8).to_byte())
    d2.unsafe_set(o2 + i, (r >> 16).to_byte())
    d3.unsafe_set(o3 + i, (r >> 24).to_byte())
    i += 1
  }
}

///|
/// Merges `w` (`1..=4`) byte planes and adds `base` into `dst[0:n]`.
#warnings("-alert_experimental")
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
  let vbase = @simd.i32x4_splat(base)
  let mut i = 0
  while i + 16 <= n {
    let p0 = @simd.v128_load(d0, o0 + i)
    let p1 = if w >= 2 { @simd.v128_load(d1, o1 + i) } else { zero_v128 }
    let p2 = if w >= 3 { @simd.v128_load(d2, o2 + i) } else { zero_v128 }
    let p3 = if w >= 4 { @simd.v128_load(d3, o3 + i) } else { zero_v128 }
    let a01_lo = @simd.i8x16_shuffle(
      p0, p1, 0, 16, 1, 17, 2, 18, 3, 19, 4, 20, 5, 21, 6, 22, 7, 23,
    )
    let a01_hi = @simd.i8x16_shuffle(
      p0, p1, 8, 24, 9, 25, 10, 26, 11, 27, 12, 28, 13, 29, 14, 30, 15, 31,
    )
    let a23_lo = @simd.i8x16_shuffle(
      p2, p3, 0, 16, 1, 17, 2, 18, 3, 19, 4, 20, 5, 21, 6, 22, 7, 23,
    )
    let a23_hi = @simd.i8x16_shuffle(
      p2, p3, 8, 24, 9, 25, 10, 26, 11, 27, 12, 28, 13, 29, 14, 30, 15, 31,
    )
    let w0 = @simd.i32x4_add(
      @simd.i8x16_shuffle(
        a01_lo, a23_lo, 0, 1, 16, 17, 2, 3, 18, 19, 4, 5, 20, 21, 6, 7, 22, 23,
      ),
      vbase,
    )
    let w1 = @simd.i32x4_add(
      @simd.i8x16_shuffle(
        a01_lo, a23_lo, 8, 9, 24, 25, 10, 11, 26, 27, 12, 13, 28, 29, 14, 15, 30,
        31,
      ),
      vbase,
    )
    let w2 = @simd.i32x4_add(
      @simd.i8x16_shuffle(
        a01_hi, a23_hi, 0, 1, 16, 17, 2, 3, 18, 19, 4, 5, 20, 21, 6, 7, 22, 23,
      ),
      vbase,
    )
    let w3 = @simd.i32x4_add(
      @simd.i8x16_shuffle(
        a01_hi, a23_hi, 8, 9, 24, 25, 10, 11, 26, 27, 12, 13, 28, 29, 14, 15, 30,
        31,
      ),
      vbase,
    )
    v128_store_u32x4(dst, i, w0)
    v128_store_u32x4(dst, i + 4, w1)
    v128_store_u32x4(dst, i + 8, w2)
    v128_store_u32x4(dst, i + 12, w3)
    i += 16
  }
  while i < n {
    let mut v = d0.unsafe_get(o0 + i).to_uint()
    if w >= 2 {
      v = v | (d1.unsafe_get(o1 + i).to_uint() << 8)
    }
    if w >= 3 {
      v = v | (d2.unsafe_get(o2 + i).to_uint() << 16)
    }
    if w >= 4 {
      v = v | (d3.unsafe_get(o3 + i).to_uint() << 24)
    }
    dst.unsafe_set(i, v + base)
    i += 1
  }
}

///|
/// Merges 4 rotated `f32` byte planes and rotates each word right by 1 bit into `dst[0:n]`.
#warnings("-alert_experimental")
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
  let mut i = 0
  while i + 16 <= n {
    let p0 = @simd.v128_load(d0, o0 + i)
    let p1 = @simd.v128_load(d1, o1 + i)
    let p2 = @simd.v128_load(d2, o2 + i)
    let p3 = @simd.v128_load(d3, o3 + i)
    let a01_lo = @simd.i8x16_shuffle(
      p0, p1, 0, 16, 1, 17, 2, 18, 3, 19, 4, 20, 5, 21, 6, 22, 7, 23,
    )
    let a01_hi = @simd.i8x16_shuffle(
      p0, p1, 8, 24, 9, 25, 10, 26, 11, 27, 12, 28, 13, 29, 14, 30, 15, 31,
    )
    let a23_lo = @simd.i8x16_shuffle(
      p2, p3, 0, 16, 1, 17, 2, 18, 3, 19, 4, 20, 5, 21, 6, 22, 7, 23,
    )
    let a23_hi = @simd.i8x16_shuffle(
      p2, p3, 8, 24, 9, 25, 10, 26, 11, 27, 12, 28, 13, 29, 14, 30, 15, 31,
    )
    let r0 = @simd.i8x16_shuffle(
      a01_lo, a23_lo, 0, 1, 16, 17, 2, 3, 18, 19, 4, 5, 20, 21, 6, 7, 22, 23,
    )
    let r1 = @simd.i8x16_shuffle(
      a01_lo, a23_lo, 8, 9, 24, 25, 10, 11, 26, 27, 12, 13, 28, 29, 14, 15, 30, 31,
    )
    let r2 = @simd.i8x16_shuffle(
      a01_hi, a23_hi, 0, 1, 16, 17, 2, 3, 18, 19, 4, 5, 20, 21, 6, 7, 22, 23,
    )
    let r3 = @simd.i8x16_shuffle(
      a01_hi, a23_hi, 8, 9, 24, 25, 10, 11, 26, 27, 12, 13, 28, 29, 14, 15, 30, 31,
    )
    let w0 = @simd.v128_or_(@simd.i32x4_shr_u(r0, 1), @simd.i32x4_shl(r0, 31))
    let w1 = @simd.v128_or_(@simd.i32x4_shr_u(r1, 1), @simd.i32x4_shl(r1, 31))
    let w2 = @simd.v128_or_(@simd.i32x4_shr_u(r2, 1), @simd.i32x4_shl(r2, 31))
    let w3 = @simd.v128_or_(@simd.i32x4_shr_u(r3, 1), @simd.i32x4_shl(r3, 31))
    v128_store_u32x4(dst, i, w0)
    v128_store_u32x4(dst, i + 4, w1)
    v128_store_u32x4(dst, i + 8, w2)
    v128_store_u32x4(dst, i + 12, w3)
    i += 16
  }
  while i < n {
    let b0 = d0.unsafe_get(o0 + i).to_uint()
    let b1 = d1.unsafe_get(o1 + i).to_uint()
    let b2 = d2.unsafe_get(o2 + i).to_uint()
    let b3 = d3.unsafe_get(o3 + i).to_uint()
    dst.unsafe_set(i, rotr1_u32(b0 | (b1 << 8) | (b2 << 16) | (b3 << 24)))
    i += 1
  }
}
