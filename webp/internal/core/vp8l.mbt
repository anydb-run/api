///|
/// RFC 6386 2D LZ77 spatial distance mapping table (`code 1..120`).
pub let vp8l_dist_map : FixedArray[Byte] = [
  0x18, 0x07, 0x17, 0x19, 0x28, 0x06, 0x27, 0x29, 0x16, 0x1a, 0x26, 0x2a, 0x38, 0x05,
  0x37, 0x39, 0x15, 0x1b, 0x36, 0x3a, 0x25, 0x2b, 0x48, 0x04, 0x47, 0x49, 0x14, 0x1c,
  0x35, 0x3b, 0x46, 0x4a, 0x24, 0x2c, 0x58, 0x45, 0x4b, 0x34, 0x3c, 0x03, 0x57, 0x59,
  0x13, 0x1d, 0x56, 0x5a, 0x23, 0x2d, 0x44, 0x4c, 0x55, 0x5b, 0x33, 0x3d, 0x68, 0x02,
  0x67, 0x69, 0x12, 0x1e, 0x66, 0x6a, 0x22, 0x2e, 0x54, 0x5c, 0x43, 0x4d, 0x65, 0x6b,
  0x32, 0x3e, 0x78, 0x01, 0x77, 0x79, 0x53, 0x5d, 0x11, 0x1f, 0x64, 0x6c, 0x42, 0x4e,
  0x76, 0x7a, 0x21, 0x2f, 0x75, 0x7b, 0x31, 0x3f, 0x63, 0x6d, 0x52, 0x5e, 0x00, 0x74,
  0x7c, 0x41, 0x4f, 0x10, 0x20, 0x62, 0x6e, 0x30, 0x73, 0x7d, 0x51, 0x5f, 0x40, 0x72,
  0x7e, 0x61, 0x6f, 0x50, 0x71, 0x7f, 0x60, 0x70,
]

///|
/// Multiplicative color-cache hash constant (`0x1e35a7bd`).
pub const VP8L_CACHE_HASH_MUL : UInt32 = 0x1e35a7bdU

///|
/// Ceiling division `ceil(size / 2^bits)`.
#inline
pub fn vp8l_sub_sample_size(size : Int32, bits : Int32) -> Int32 {
  (size + (1 << bits) - 1) >> bits
}

///|
/// Converts a VP8L 2D/1D distance `code` into a linear pixel distance.
#inline
pub fn vp8l_plane_code_to_dist(xsize : Int32, code : Int32) -> Int32 {
  if code > 120 {
    return code - 120
  }
  let entry = vp8l_dist_map.unsafe_get(code - 1).to_int()
  let y_offset = entry >> 4
  let x_offset = 8 - (entry & 0x0f)
  let d = y_offset * xsize + x_offset
  if d < 1 {
    1
  } else {
    d
  }
}

///|
/// Bytewise wrapping ARGB pixel addition.
#inline
pub fn vp8l_add_pixels(a : UInt32, b : UInt32) -> UInt32 {
  let lo = ((a & 0x00ff_00ffU) + (b & 0x00ff_00ffU)) & 0x00ff_00ffU
  let hi = (((a >> 8) & 0x00ff_00ffU) + ((b >> 8) & 0x00ff_00ffU)) &
    0x00ff_00ffU
  lo | (hi << 8)
}

///|
/// Bytewise floor average `floor((a + b) / 2)` per ARGB channel.
#inline
pub fn vp8l_average2(a : UInt32, b : UInt32) -> UInt32 {
  (((a ^ b) & 0xfefe_fefeU) >> 1) + (a & b)
}

///|
/// Branchless 32-bit signed absolute value.
#inline
pub fn vp8l_abs_i32(v : Int32) -> Int32 {
  let m = v >> 31
  (v ^ m) - m
}

///|
/// Branchless clamp of `v` into `0..=255` as `UInt32`.
#inline
pub fn vp8l_clamp_u8_i32(v : Int32) -> UInt32 {
  let non_neg = v & ((v >> 31) ^ -1)
  ((non_neg | ((255 - non_neg) >> 31)) & 0xff).reinterpret_as_uint()
}

///|
/// Channel-wise `clamp(a + b - c, 0, 255)` for ARGB pixels.
#inline
pub fn vp8l_clamp_add_sub_full(a : UInt32, b : UInt32, c : UInt32) -> UInt32 {
  let a0 = (a >> 24).reinterpret_as_int()
  let r0 = ((a >> 16) & 0xffU).reinterpret_as_int()
  let g0 = ((a >> 8) & 0xffU).reinterpret_as_int()
  let b0 = (a & 0xffU).reinterpret_as_int()
  let a1 = (b >> 24).reinterpret_as_int()
  let r1 = ((b >> 16) & 0xffU).reinterpret_as_int()
  let g1 = ((b >> 8) & 0xffU).reinterpret_as_int()
  let b1 = (b & 0xffU).reinterpret_as_int()
  let a2 = (c >> 24).reinterpret_as_int()
  let r2 = ((c >> 16) & 0xffU).reinterpret_as_int()
  let g2 = ((c >> 8) & 0xffU).reinterpret_as_int()
  let b2 = (c & 0xffU).reinterpret_as_int()
  let ao = vp8l_clamp_u8_i32(a0 + a1 - a2)
  let ro = vp8l_clamp_u8_i32(r0 + r1 - r2)
  let go = vp8l_clamp_u8_i32(g0 + g1 - g2)
  let bo = vp8l_clamp_u8_i32(b0 + b1 - b2)
  (ao << 24) | (ro << 16) | (go << 8) | bo
}

///|
/// Channel-wise `clamp(a + (a - b) / 2, 0, 255)` for ARGB pixels.
#inline
pub fn vp8l_clamp_add_sub_half(a : UInt32, b : UInt32) -> UInt32 {
  let a0 = (a >> 24).reinterpret_as_int()
  let r0 = ((a >> 16) & 0xffU).reinterpret_as_int()
  let g0 = ((a >> 8) & 0xffU).reinterpret_as_int()
  let b0 = (a & 0xffU).reinterpret_as_int()
  let a1 = (b >> 24).reinterpret_as_int()
  let r1 = ((b >> 16) & 0xffU).reinterpret_as_int()
  let g1 = ((b >> 8) & 0xffU).reinterpret_as_int()
  let b1 = (b & 0xffU).reinterpret_as_int()
  let ao = @color.clamp_byte(a0 + (a0 - a1) / 2).to_uint()
  let ro = @color.clamp_byte(r0 + (r0 - r1) / 2).to_uint()
  let go = @color.clamp_byte(g0 + (g0 - g1) / 2).to_uint()
  let bo = @color.clamp_byte(b0 + (b0 - b1) / 2).to_uint()
  (ao << 24) | (ro << 16) | (go << 8) | bo
}

///|
/// Evaluates one of the VP8L spatial predictors (`0..=13`).
pub fn vp8l_predictor(
  mode : Int32,
  left : UInt32,
  top : UInt32,
  top_left : UInt32,
  top_right : UInt32,
) -> UInt32 {
  match mode {
    3 => top_right
    4 => top_left
    5 => vp8l_average2(vp8l_average2(left, top_right), top)
    6 => vp8l_average2(left, top_left)
    8 => vp8l_average2(top_left, top)
    9 => vp8l_average2(top, top_right)
    10 =>
      vp8l_average2(
        vp8l_average2(left, top_left),
        vp8l_average2(top, top_right),
      )
    13 => vp8l_clamp_add_sub_half(vp8l_average2(left, top), top_left)
    _ => 0xff00_0000U
  }
}

///|
/// Hash table bit width (`15`) for VP8L LZ77 matching.
pub const VP8L_HASH_BITS : Int32 = 15

///|
/// Hash table bucket count (`32768`).
pub const VP8L_HASH_SIZE : Int32 = 32768

///|
/// Sliding window size (`32768`) for VP8L LZ77 matching.
pub const VP8L_WINDOW_SIZE : Int32 = 32768

///|
/// Sliding window bitmask (`32767`).
pub const VP8L_WINDOW_MASK : Int32 = 32767

///|
/// Maximum VP8L match length (`4096`).
pub const VP8L_MAX_MATCH : Int32 = 4096

///|
/// Inverse 2D distance map indexed by `(dy << 4) | (8 - dx)` for `dx in -7..8, dy in 0..8`.
pub let vp8l_inv_dist_map : FixedArray[Int32] = {
  let tbl = FixedArray::make(160, 0)
  for code = 1; code <= 120; code = code + 1 {
    let entry = vp8l_dist_map.unsafe_get(code - 1).to_int()
    if entry < 160 && tbl.unsafe_get(entry) == 0 {
      tbl.unsafe_set(entry, code)
    }
  }
  tbl
}

///|
/// Bytewise wrapping ARGB pixel subtraction `a - b`.
#inline
pub fn vp8l_sub_pixels(a : UInt32, b : UInt32) -> UInt32 {
  let lo = ((a & 0x00ff_00ffU) | 0x0100_0100U) - (b & 0x00ff_00ffU)
  let hi = (((a >> 8) & 0x00ff_00ffU) | 0x0100_0100U) -
    ((b >> 8) & 0x00ff_00ffU)
  (lo & 0x00ff_00ffU) | ((hi & 0x00ff_00ffU) << 8)
}

///|
/// Sum of signed 8-bit residual magnitudes across all 4 ARGB lanes.
#inline
pub fn vp8l_abs_byte_cost(v : UInt32) -> Int32 {
  let s0 = (v & 0xffU).reinterpret_as_int() << 24 >> 24
  let s1 = ((v >> 8) & 0xffU).reinterpret_as_int() << 24 >> 24
  let s2 = ((v >> 16) & 0xffU).reinterpret_as_int() << 24 >> 24
  let s3 = (v >> 24).reinterpret_as_int() << 24 >> 24
  let m0 = s0 >> 31
  let m1 = s1 >> 31
  let m2 = s2 >> 31
  let m3 = s3 >> 31
  (s0 ^ m0) - m0 + ((s1 ^ m1) - m1) + ((s2 ^ m2) - m2) + ((s3 ^ m3) - m3)
}

///|
/// Computes the VP8L prefix code index (`0..23`) for `val >= 1`.
#inline
pub fn vp8l_prefix_code_of(val : Int32) -> Int32 {
  if val <= 4 {
    return val - 1
  }
  let v = val - 1
  let hb = 31 - v.clz()
  let extra_bits = hb - 1
  let second = (v >> extra_bits) & 1
  (hb << 1) | second
}

///|
/// Returns the number of extra bits associated with prefix `code`.
#inline
pub fn vp8l_prefix_eb_of(code : Int32) -> Int32 {
  if code < 4 {
    0
  } else {
    (code - 2) >> 1
  }
}

///|
/// Returns the extra bits payload for `val` encoded with prefix `code` of width `eb`.
#inline
pub fn vp8l_prefix_extra_of(val : Int32, code : Int32, eb : Int32) -> Int32 {
  if code < 4 {
    0
  } else {
    (val - 1) & ((1 << eb) - 1)
  }
}

///|
/// Converts a 1D backward distance into a VP8L 2D plane code (`1..120`) or `dist + 120`.
#inline
pub fn vp8l_dist_to_plane_code(width : Int32, dist : Int32) -> Int32 {
  let dy = (dist + 7) / width
  let dx = dist - dy * width
  if dy <= 8 && dx >= -7 && dx <= 8 {
    let entry = (dy << 4) | (8 - dx)
    let code = vp8l_inv_dist_map.unsafe_get(entry)
    if code > 0 && vp8l_plane_code_to_dist(width, code) == dist {
      return code
    }
  }
  dist + 120
}

///|
/// Hashes two adjacent ARGB pixels for VP8L LZ77 bucket lookup.
#inline
pub fn vp8l_hash_pair(a : UInt32, b : UInt32) -> Int32 {
  let h = (a * 0x1e35a7bdU) ^ (b * 0x9e3779b1U)
  (h >> (32 - VP8L_HASH_BITS)).reinterpret_as_int()
}

///|
/// Gradient direction heuristic comparing `top` vs `left` against `tl` (VP8L mode 11).
#inline
pub fn vp8l_select_is_left(l : UInt32, t : UInt32, tl : UInt32) -> Bool {
  let tl_a = (tl >> 24).reinterpret_as_int()
  let tl_r = ((tl >> 16) & 0xffU).reinterpret_as_int()
  let tl_g = ((tl >> 8) & 0xffU).reinterpret_as_int()
  let tl_b = (tl & 0xffU).reinterpret_as_int()
  let sum_t = vp8l_abs_i32((t >> 24).reinterpret_as_int() - tl_a) +
    vp8l_abs_i32(((t >> 16) & 0xffU).reinterpret_as_int() - tl_r) +
    vp8l_abs_i32(((t >> 8) & 0xffU).reinterpret_as_int() - tl_g) +
    vp8l_abs_i32((t & 0xffU).reinterpret_as_int() - tl_b)
  let sum_l = vp8l_abs_i32((l >> 24).reinterpret_as_int() - tl_a) +
    vp8l_abs_i32(((l >> 16) & 0xffU).reinterpret_as_int() - tl_r) +
    vp8l_abs_i32(((l >> 8) & 0xffU).reinterpret_as_int() - tl_g) +
    vp8l_abs_i32((l & 0xffU).reinterpret_as_int() - tl_b)
  sum_t < sum_l
}
