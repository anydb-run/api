///|
#warnings("-alert_experimental")
let zero_v128 : V128 = @simd.i32x4_const(0U, 0U, 0U, 0U)

///|
/// V128 SIMD sum of squared errors between two 16×16 blocks.
#warnings("-alert_experimental")
pub fn sse16x16(
  a : FixedArray[Byte],
  a_off : Int32,
  a_stride : Int32,
  b : FixedArray[Byte],
  b_off : Int32,
  b_stride : Int32,
) -> Int32 {
  let mut acc = zero_v128
  let mut ao = a_off
  let mut bo = b_off
  for _ in 0..<16 {
    let va = @simd.v128_load(a, ao)
    let vb = @simd.v128_load(b, bo)
    let d_lo = @simd.i16x8_sub(
      @simd.i16x8_extend_low_i8x16_u(va),
      @simd.i16x8_extend_low_i8x16_u(vb),
    )
    let d_hi = @simd.i16x8_sub(
      @simd.i16x8_extend_high_i8x16_u(va),
      @simd.i16x8_extend_high_i8x16_u(vb),
    )
    acc = @simd.i32x4_add(
      acc,
      @simd.i32x4_add(
        @simd.i32x4_dot_i16x8_s(d_lo, d_lo),
        @simd.i32x4_dot_i16x8_s(d_hi, d_hi),
      ),
    )
    ao += a_stride
    bo += b_stride
  }
  @simd.i32x4_extract_lane(acc, 0).reinterpret_as_int() +
  @simd.i32x4_extract_lane(acc, 1).reinterpret_as_int() +
  @simd.i32x4_extract_lane(acc, 2).reinterpret_as_int() +
  @simd.i32x4_extract_lane(acc, 3).reinterpret_as_int()
}

///|
/// V128 SIMD sum of squared errors between two 8×8 blocks.
#warnings("-alert_experimental")
pub fn sse8x8(
  a : FixedArray[Byte],
  a_off : Int32,
  a_stride : Int32,
  b : FixedArray[Byte],
  b_off : Int32,
  b_stride : Int32,
) -> Int32 {
  let mut acc = zero_v128
  let mut ao = a_off
  let mut bo = b_off
  for _ in 0..<8 {
    let diff = @simd.i16x8_sub(
      @simd.v128_load8x8_u(a, ao),
      @simd.v128_load8x8_u(b, bo),
    )
    acc = @simd.i32x4_add(acc, @simd.i32x4_dot_i16x8_s(diff, diff))
    ao += a_stride
    bo += b_stride
  }
  @simd.i32x4_extract_lane(acc, 0).reinterpret_as_int() +
  @simd.i32x4_extract_lane(acc, 1).reinterpret_as_int() +
  @simd.i32x4_extract_lane(acc, 2).reinterpret_as_int() +
  @simd.i32x4_extract_lane(acc, 3).reinterpret_as_int()
}

///|
/// V128 SIMD 16×16 intra prediction for `mode`.
#warnings("-alert_experimental")
pub fn pred16x16(
  mode : Int32,
  dst : FixedArray[Byte],
  off : Int32,
  stride : Int32,
  has_top : Bool,
  has_left : Bool,
) -> Unit {
  match mode {
    0 => {
      // DC_PRED
      let dc = if !has_top && !has_left {
        b'\x80'
      } else {
        let mut sum = 0
        if has_top {
          let tv = @simd.v128_load(dst, off - stride)
          let p16 = @simd.i16x8_extadd_pairwise_i8x16_u(tv)
          let p32 = @simd.i32x4_extadd_pairwise_i16x8_u(p16)
          sum += @simd.i32x4_extract_lane(p32, 0).reinterpret_as_int() +
            @simd.i32x4_extract_lane(p32, 1).reinterpret_as_int() +
            @simd.i32x4_extract_lane(p32, 2).reinterpret_as_int() +
            @simd.i32x4_extract_lane(p32, 3).reinterpret_as_int()
        }
        if has_left {
          let mut lo = off - 1
          for _ in 0..<16 {
            sum += dst.unsafe_get(lo).to_int()
            lo += stride
          }
        }
        if has_top && has_left {
          ((sum + 16) >> 5).to_byte()
        } else {
          ((sum + 8) >> 4).to_byte()
        }
      }
      let vdc = @simd.i8x16_splat(dc)
      let mut ro = off
      for _ in 0..<16 {
        @simd.v128_store(dst, ro, vdc)
        ro += stride
      }
    }
    1 => {
      // V_PRED
      let top = @simd.v128_load(dst, off - stride)
      let mut ro = off
      for _ in 0..<16 {
        @simd.v128_store(dst, ro, top)
        ro += stride
      }
    }
    2 => {
      // H_PRED
      let mut ro = off
      for _ in 0..<16 {
        let lv = @simd.i8x16_splat(dst.unsafe_get(ro - 1))
        @simd.v128_store(dst, ro, lv)
        ro += stride
      }
    }
    _ => {
      // TM_PRED
      let top_row = @simd.v128_load(dst, off - stride)
      let top_lo = @simd.i16x8_extend_low_i8x16_u(top_row)
      let top_hi = @simd.i16x8_extend_high_i8x16_u(top_row)
      let vp = @simd.i16x8_splat(dst.unsafe_get(off - stride - 1).to_uint16())
      let top_lo_p = @simd.i16x8_sub(top_lo, vp)
      let top_hi_p = @simd.i16x8_sub(top_hi, vp)
      let mut ro = off
      for _ in 0..<16 {
        let vl = @simd.i16x8_splat(dst.unsafe_get(ro - 1).to_uint16())
        let row = @simd.i8x16_narrow_i16x8_u(
          @simd.i16x8_add(top_lo_p, vl),
          @simd.i16x8_add(top_hi_p, vl),
        )
        @simd.v128_store(dst, ro, row)
        ro += stride
      }
    }
  }
}

///|
/// V128 SIMD 8×8 chroma intra prediction for `mode`.
#warnings("-alert_experimental")
pub fn pred8x8(
  mode : Int32,
  dst : FixedArray[Byte],
  off : Int32,
  stride : Int32,
  has_top : Bool,
  has_left : Bool,
) -> Unit {
  match mode {
    0 => {
      let dc = if !has_top && !has_left {
        b'\x80'
      } else {
        let mut sum = 0
        if has_top {
          let tv = @simd.v128_load64_zero(dst, off - stride)
          let p16 = @simd.i16x8_extadd_pairwise_i8x16_u(tv)
          let p32 = @simd.i32x4_extadd_pairwise_i16x8_u(p16)
          sum += @simd.i32x4_extract_lane(p32, 0).reinterpret_as_int() +
            @simd.i32x4_extract_lane(p32, 1).reinterpret_as_int()
        }
        if has_left {
          let mut lo = off - 1
          for _ in 0..<8 {
            sum += dst.unsafe_get(lo).to_int()
            lo += stride
          }
        }
        if has_top && has_left {
          ((sum + 8) >> 4).to_byte()
        } else {
          ((sum + 4) >> 3).to_byte()
        }
      }
      let vdc = @simd.i8x16_splat(dc)
      let mut ro = off
      for _ in 0..<8 {
        @simd.v128_store64_lane(dst, ro, vdc, 0)
        ro += stride
      }
    }
    1 => {
      let top = @simd.v128_load64_zero(dst, off - stride)
      let mut ro = off
      for _ in 0..<8 {
        @simd.v128_store64_lane(dst, ro, top, 0)
        ro += stride
      }
    }
    2 => {
      let mut ro = off
      for _ in 0..<8 {
        let lv = @simd.i8x16_splat(dst.unsafe_get(ro - 1))
        @simd.v128_store64_lane(dst, ro, lv, 0)
        ro += stride
      }
    }
    _ => {
      let top = @simd.v128_load8x8_u(dst, off - stride)
      let vp = @simd.i16x8_splat(dst.unsafe_get(off - stride - 1).to_uint16())
      let top_p = @simd.i16x8_sub(top, vp)
      let mut ro = off
      for _ in 0..<8 {
        let vl = @simd.i16x8_splat(dst.unsafe_get(ro - 1).to_uint16())
        let row = @simd.i8x16_narrow_i16x8_u(
          @simd.i16x8_add(top_p, vl),
          zero_v128,
        )
        @simd.v128_store64_lane(dst, ro, row, 0)
        ro += stride
      }
    }
  }
}

///|
#warnings("-alert_experimental")
#inline
fn lf_abs_diff_u8(a : V128, b : V128) -> V128 {
  @simd.v128_or_(@simd.i8x16_sub_sat_u(a, b), @simd.i8x16_sub_sat_u(b, a))
}

///|
#warnings("-alert_experimental")
#inline
fn lf_w_v128(outer : V128, q0s : V128, p0s : V128) -> V128 {
  let q0_p0 = @simd.i8x16_sub_sat_s(q0s, p0s)
  @simd.i8x16_add_sat_s(
    @simd.i8x16_add_sat_s(@simd.i8x16_add_sat_s(outer, q0_p0), q0_p0),
    q0_p0,
  )
}

///|
#warnings("-alert_experimental")
#inline
fn lf_scale_v128(w_lo : V128, w_hi : V128, k : V128, k63 : V128) -> V128 {
  @simd.i8x16_narrow_i16x8_s(
    @simd.i16x8_shr_s(@simd.i16x8_add(@simd.i16x8_mul(w_lo, k), k63), 7),
    @simd.i16x8_shr_s(@simd.i16x8_add(@simd.i16x8_mul(w_hi, k), k63), 7),
  )
}

///|
#warnings("-alert_experimental")
#inline
fn lf_edge_mask_v128(
  p3 : V128,
  p2 : V128,
  p1 : V128,
  p0 : V128,
  q0 : V128,
  q1 : V128,
  q2 : V128,
  q3 : V128,
  ad_p10 : V128,
  ad_q10 : V128,
  interior_limit : Int32,
  edge_limit : Int32,
) -> V128 {
  let ad_p32 = lf_abs_diff_u8(p3, p2)
  let ad_p21 = lf_abs_diff_u8(p2, p1)
  let ad_q32 = lf_abs_diff_u8(q3, q2)
  let ad_q21 = lf_abs_diff_u8(q2, q1)
  let max_int = @simd.i8x16_max_u(
    @simd.i8x16_max_u(
      @simd.i8x16_max_u(ad_p32, ad_p21),
      @simd.i8x16_max_u(ad_p10, ad_q32),
    ),
    @simd.i8x16_max_u(ad_q21, ad_q10),
  )
  let vint = @simd.i8x16_splat(interior_limit.to_byte())
  let ok_int = @simd.i8x16_le_u(max_int, vint)
  let ad_p0q0 = lf_abs_diff_u8(p0, q0)
  let ad_p1q1 = lf_abs_diff_u8(p1, q1)
  let edge_sum = @simd.i8x16_add_sat_u(
    @simd.i8x16_add_sat_u(ad_p0q0, ad_p0q0),
    @simd.i8x16_shr_u(ad_p1q1, 1),
  )
  let vedg = @simd.i8x16_splat(
    (if edge_limit > 255 { 255 } else { edge_limit }).to_byte(),
  )
  let ok_edge = @simd.i8x16_le_u(edge_sum, vedg)
  @simd.v128_and_(ok_int, ok_edge)
}

///|
#warnings("-alert_experimental")
#inline
fn lf_unpack_lo8(a : V128, b : V128) -> V128 {
  @simd.i8x16_shuffle(
    a, b, 0, 16, 1, 17, 2, 18, 3, 19, 8, 24, 9, 25, 10, 26, 11, 27,
  )
}

///|
#warnings("-alert_experimental")
#inline
fn lf_unpack_hi8(a : V128, b : V128) -> V128 {
  @simd.i8x16_shuffle(
    a, b, 4, 20, 5, 21, 6, 22, 7, 23, 12, 28, 13, 29, 14, 30, 15, 31,
  )
}

///|
#warnings("-alert_experimental")
#inline
fn lf_unpack_lo16(a : V128, b : V128) -> V128 {
  @simd.i8x16_shuffle(
    a, b, 0, 1, 16, 17, 2, 3, 18, 19, 8, 9, 24, 25, 10, 11, 26, 27,
  )
}

///|
#warnings("-alert_experimental")
#inline
fn lf_unpack_hi16(a : V128, b : V128) -> V128 {
  @simd.i8x16_shuffle(
    a, b, 4, 5, 20, 21, 6, 7, 22, 23, 12, 13, 28, 29, 14, 15, 30, 31,
  )
}

///|
#warnings("-alert_experimental")
#inline
fn lf_unpack_lo32(a : V128, b : V128) -> V128 {
  @simd.i8x16_shuffle(
    a, b, 0, 1, 2, 3, 16, 17, 18, 19, 8, 9, 10, 11, 24, 25, 26, 27,
  )
}

///|
#warnings("-alert_experimental")
#inline
fn lf_unpack_hi32(a : V128, b : V128) -> V128 {
  @simd.i8x16_shuffle(
    a, b, 4, 5, 6, 7, 20, 21, 22, 23, 12, 13, 14, 15, 28, 29, 30, 31,
  )
}

///|
#warnings("-alert_experimental")
#inline
fn filter_v_edge_core(
  pixels : FixedArray[Byte],
  point : Int32,
  stride : Int32,
  s2 : Int32,
  s3 : Int32,
  is_8 : Bool,
  is_mb_edge : Bool,
  hev_thresh : Int32,
  interior_limit : Int32,
  edge_limit : Int32,
  p3 : V128,
  p2 : V128,
  p1 : V128,
  p0 : V128,
  q0 : V128,
  q1 : V128,
  q2 : V128,
  q3 : V128,
) -> Unit {
  let ad_p10 = lf_abs_diff_u8(p1, p0)
  let ad_q10 = lf_abs_diff_u8(q1, q0)
  let mask = lf_edge_mask_v128(
    p3, p2, p1, p0, q0, q1, q2, q3, ad_p10, ad_q10, interior_limit, edge_limit,
  )
  if is_8 {
    if (@simd.i8x16_bitmask(mask) & 0xFF) == 0 {
      return
    }
  } else if !@simd.v128_any_true(mask) {
    return
  }

  let vhev = @simd.i8x16_splat(hev_thresh.to_byte())
  let hev = @simd.i8x16_gt_u(@simd.i8x16_max_u(ad_p10, ad_q10), vhev)
  let sign_bit = @simd.i8x16_splat(b'\x80')
  let p1s = @simd.v128_xor(p1, sign_bit)
  let p0s = @simd.v128_xor(p0, sign_bit)
  let q0s = @simd.v128_xor(q0, sign_bit)
  let q1s = @simd.v128_xor(q1, sign_bit)

  let p1_q1 = @simd.i8x16_sub_sat_s(p1s, q1s)
  let outer = if is_mb_edge { p1_q1 } else { @simd.v128_and_(p1_q1, hev) }
  let w = lf_w_v128(outer, q0s, p0s)

  let c3 = @simd.i8x16_splat(b'\x03')
  let c4 = @simd.i8x16_splat(b'\x04')
  let hev_a = @simd.i8x16_shr_s(@simd.i8x16_add_sat_s(w, c4), 3)
  let hev_b = @simd.i8x16_shr_s(@simd.i8x16_add_sat_s(w, c3), 3)
  let non_hev_mask = @simd.v128_andnot(mask, hev)

  if is_mb_edge {
    let p2s = @simd.v128_xor(p2, sign_bit)
    let q2s = @simd.v128_xor(q2, sign_bit)
    let w_lo = @simd.i16x8_extend_low_i8x16_s(w)
    let w_hi = @simd.i16x8_extend_high_i8x16_s(w)
    let k63 = @simd.i16x8_splat((63 : UInt16))
    let a0_s = lf_scale_v128(w_lo, w_hi, @simd.i16x8_splat((27 : UInt16)), k63)
    let a1_s = lf_scale_v128(w_lo, w_hi, @simd.i16x8_splat((18 : UInt16)), k63)
    let a2_s = lf_scale_v128(w_lo, w_hi, @simd.i16x8_splat((9 : UInt16)), k63)
    let dq0 = @simd.v128_and_(@simd.v128_bitselect(hev_a, a0_s, hev), mask)
    let dp0 = @simd.v128_and_(@simd.v128_bitselect(hev_b, a0_s, hev), mask)
    let d1 = @simd.v128_and_(a1_s, non_hev_mask)
    let d2 = @simd.v128_and_(a2_s, non_hev_mask)
    let q0_out = @simd.v128_xor(@simd.i8x16_sub_sat_s(q0s, dq0), sign_bit)
    let p0_out = @simd.v128_xor(@simd.i8x16_add_sat_s(p0s, dp0), sign_bit)
    let q1_out = @simd.v128_xor(@simd.i8x16_sub_sat_s(q1s, d1), sign_bit)
    let p1_out = @simd.v128_xor(@simd.i8x16_add_sat_s(p1s, d1), sign_bit)
    let q2_out = @simd.v128_xor(@simd.i8x16_sub_sat_s(q2s, d2), sign_bit)
    let p2_out = @simd.v128_xor(@simd.i8x16_add_sat_s(p2s, d2), sign_bit)
    if is_8 {
      @simd.v128_store64_lane(pixels, point, q0_out, 0)
      @simd.v128_store64_lane(pixels, point - stride, p0_out, 0)
      @simd.v128_store64_lane(pixels, point + stride, q1_out, 0)
      @simd.v128_store64_lane(pixels, point - s2, p1_out, 0)
      @simd.v128_store64_lane(pixels, point + s2, q2_out, 0)
      @simd.v128_store64_lane(pixels, point - s3, p2_out, 0)
    } else {
      @simd.v128_store(pixels, point, q0_out)
      @simd.v128_store(pixels, point - stride, p0_out)
      @simd.v128_store(pixels, point + stride, q1_out)
      @simd.v128_store(pixels, point - s2, p1_out)
      @simd.v128_store(pixels, point + s2, q2_out)
      @simd.v128_store(pixels, point - s3, p2_out)
    }
  } else {
    let c1 = @simd.i8x16_splat(b'\x01')
    let a2_sub = @simd.i8x16_shr_s(@simd.i8x16_add_sat_s(hev_a, c1), 1)
    let dq0 = @simd.v128_and_(hev_a, mask)
    let dp0 = @simd.v128_and_(hev_b, mask)
    let d1 = @simd.v128_and_(a2_sub, non_hev_mask)
    let q0_out = @simd.v128_xor(@simd.i8x16_sub_sat_s(q0s, dq0), sign_bit)
    let p0_out = @simd.v128_xor(@simd.i8x16_add_sat_s(p0s, dp0), sign_bit)
    let q1_out = @simd.v128_xor(@simd.i8x16_sub_sat_s(q1s, d1), sign_bit)
    let p1_out = @simd.v128_xor(@simd.i8x16_add_sat_s(p1s, d1), sign_bit)
    if is_8 {
      @simd.v128_store64_lane(pixels, point, q0_out, 0)
      @simd.v128_store64_lane(pixels, point - stride, p0_out, 0)
      @simd.v128_store64_lane(pixels, point + stride, q1_out, 0)
      @simd.v128_store64_lane(pixels, point - s2, p1_out, 0)
    } else {
      @simd.v128_store(pixels, point, q0_out)
      @simd.v128_store(pixels, point - stride, p0_out)
      @simd.v128_store(pixels, point + stride, q1_out)
      @simd.v128_store(pixels, point - s2, p1_out)
    }
  }
}

///|
/// V128 SIMD vertical normal edge filter across `count` columns (8 or 16),
/// supporting both macroblock (`is_mb_edge = true`) and subblock (`is_mb_edge = false`) edges.
#warnings("-alert_experimental")
pub fn filter_v_edge(
  pixels : FixedArray[Byte],
  point : Int32,
  stride : Int32,
  count : Int32,
  is_mb_edge : Bool,
  hev_thresh : Int32,
  interior_limit : Int32,
  edge_limit : Int32,
) -> Unit {
  let s2 = stride * 2
  let s3 = stride * 3
  let s4 = stride * 4
  if count == 16 {
    filter_v_edge_core(
      pixels,
      point,
      stride,
      s2,
      s3,
      false,
      is_mb_edge,
      hev_thresh,
      interior_limit,
      edge_limit,
      @simd.v128_load(pixels, point - s4),
      @simd.v128_load(pixels, point - s3),
      @simd.v128_load(pixels, point - s2),
      @simd.v128_load(pixels, point - stride),
      @simd.v128_load(pixels, point),
      @simd.v128_load(pixels, point + stride),
      @simd.v128_load(pixels, point + s2),
      @simd.v128_load(pixels, point + s3),
    )
  } else if count == 8 {
    filter_v_edge_core(
      pixels,
      point,
      stride,
      s2,
      s3,
      true,
      is_mb_edge,
      hev_thresh,
      interior_limit,
      edge_limit,
      @simd.v128_load64_zero(pixels, point - s4),
      @simd.v128_load64_zero(pixels, point - s3),
      @simd.v128_load64_zero(pixels, point - s2),
      @simd.v128_load64_zero(pixels, point - stride),
      @simd.v128_load64_zero(pixels, point),
      @simd.v128_load64_zero(pixels, point + stride),
      @simd.v128_load64_zero(pixels, point + s2),
      @simd.v128_load64_zero(pixels, point + s3),
    )
  }
}

///|
/// V128 SIMD horizontal normal edge filter across `count` rows (8 or 16)
/// using an in-register 8×8 byte transpose (two halves for 16 rows).
#warnings("-alert_experimental")
pub fn filter_h_edge(
  pixels : FixedArray[Byte],
  point : Int32,
  stride : Int32,
  count : Int32,
  is_mb_edge : Bool,
  hev_thresh : Int32,
  interior_limit : Int32,
  edge_limit : Int32,
) -> Unit {
  if count != 16 && count != 8 {
    return
  }
  let is_8 = count == 8
  let s2 = stride * 2
  let s3 = stride * 3
  let s4 = stride * 4
  let s5 = stride * 5
  let s6 = stride * 6
  let s7 = stride * 7
  let base = point - 4
  let mut x0 = @simd.v128_load64_zero(pixels, base)
  let mut x1 = @simd.v128_load64_zero(pixels, base + stride)
  let mut x2 = @simd.v128_load64_zero(pixels, base + s2)
  let mut x3 = @simd.v128_load64_zero(pixels, base + s3)
  let mut x4 = @simd.v128_load64_zero(pixels, base + s4)
  let mut x5 = @simd.v128_load64_zero(pixels, base + s5)
  let mut x6 = @simd.v128_load64_zero(pixels, base + s6)
  let mut x7 = @simd.v128_load64_zero(pixels, base + s7)
  if !is_8 {
    let base2 = base + stride * 8
    x0 = @simd.v128_load64_lane(pixels, base2, x0, 1)
    x1 = @simd.v128_load64_lane(pixels, base2 + stride, x1, 1)
    x2 = @simd.v128_load64_lane(pixels, base2 + s2, x2, 1)
    x3 = @simd.v128_load64_lane(pixels, base2 + s3, x3, 1)
    x4 = @simd.v128_load64_lane(pixels, base2 + s4, x4, 1)
    x5 = @simd.v128_load64_lane(pixels, base2 + s5, x5, 1)
    x6 = @simd.v128_load64_lane(pixels, base2 + s6, x6, 1)
    x7 = @simd.v128_load64_lane(pixels, base2 + s7, x7, 1)
  }

  // Forward 8x8 transpose on low and high 64-bit halves in parallel
  let ta0 = lf_unpack_lo8(x0, x1)
  let tb0 = lf_unpack_hi8(x0, x1)
  let ta1 = lf_unpack_lo8(x2, x3)
  let tb1 = lf_unpack_hi8(x2, x3)
  let ta2 = lf_unpack_lo8(x4, x5)
  let tb2 = lf_unpack_hi8(x4, x5)
  let ta3 = lf_unpack_lo8(x6, x7)
  let tb3 = lf_unpack_hi8(x6, x7)

  let tu0 = lf_unpack_lo16(ta0, ta1)
  let tu1 = lf_unpack_hi16(ta0, ta1)
  let tu2 = lf_unpack_lo16(ta2, ta3)
  let tu3 = lf_unpack_hi16(ta2, ta3)
  let tv0 = lf_unpack_lo16(tb0, tb1)
  let tv1 = lf_unpack_hi16(tb0, tb1)
  let tv2 = lf_unpack_lo16(tb2, tb3)
  let tv3 = lf_unpack_hi16(tb2, tb3)

  let p3 = lf_unpack_lo32(tu0, tu2)
  let p2 = lf_unpack_hi32(tu0, tu2)
  let p1 = lf_unpack_lo32(tu1, tu3)
  let p0 = lf_unpack_hi32(tu1, tu3)
  let q0 = lf_unpack_lo32(tv0, tv2)
  let q1 = lf_unpack_hi32(tv0, tv2)
  let q2 = lf_unpack_lo32(tv1, tv3)
  let q3 = lf_unpack_hi32(tv1, tv3)

  let ad_p10 = lf_abs_diff_u8(p1, p0)
  let ad_q10 = lf_abs_diff_u8(q1, q0)
  let mask = lf_edge_mask_v128(
    p3, p2, p1, p0, q0, q1, q2, q3, ad_p10, ad_q10, interior_limit, edge_limit,
  )
  if is_8 {
    if (@simd.i8x16_bitmask(mask) & 0xFF) == 0 {
      return
    }
  } else if !@simd.v128_any_true(mask) {
    return
  }

  let vhev = @simd.i8x16_splat(hev_thresh.to_byte())
  let hev = @simd.i8x16_gt_u(@simd.i8x16_max_u(ad_p10, ad_q10), vhev)
  let sign_bit = @simd.i8x16_splat(b'\x80')
  let p1s = @simd.v128_xor(p1, sign_bit)
  let p0s = @simd.v128_xor(p0, sign_bit)
  let q0s = @simd.v128_xor(q0, sign_bit)
  let q1s = @simd.v128_xor(q1, sign_bit)

  let p1_q1 = @simd.i8x16_sub_sat_s(p1s, q1s)
  let outer = if is_mb_edge { p1_q1 } else { @simd.v128_and_(p1_q1, hev) }
  let w = lf_w_v128(outer, q0s, p0s)

  let c3 = @simd.i8x16_splat(b'\x03')
  let c4 = @simd.i8x16_splat(b'\x04')
  let hev_a = @simd.i8x16_shr_s(@simd.i8x16_add_sat_s(w, c4), 3)
  let hev_b = @simd.i8x16_shr_s(@simd.i8x16_add_sat_s(w, c3), 3)
  let non_hev_mask = @simd.v128_andnot(mask, hev)

  let mut p2_out = p2
  let mut q2_out = q2
  let mut p1_out = zero_v128
  let mut p0_out = zero_v128
  let mut q0_out = zero_v128
  let mut q1_out = zero_v128
  if is_mb_edge {
    let p2s = @simd.v128_xor(p2, sign_bit)
    let q2s = @simd.v128_xor(q2, sign_bit)
    let w_lo = @simd.i16x8_extend_low_i8x16_s(w)
    let w_hi = @simd.i16x8_extend_high_i8x16_s(w)
    let k63 = @simd.i16x8_splat((63 : UInt16))
    let a0_s = lf_scale_v128(w_lo, w_hi, @simd.i16x8_splat((27 : UInt16)), k63)
    let a1_s = lf_scale_v128(w_lo, w_hi, @simd.i16x8_splat((18 : UInt16)), k63)
    let a2_s = lf_scale_v128(w_lo, w_hi, @simd.i16x8_splat((9 : UInt16)), k63)
    let dq0 = @simd.v128_and_(@simd.v128_bitselect(hev_a, a0_s, hev), mask)
    let dp0 = @simd.v128_and_(@simd.v128_bitselect(hev_b, a0_s, hev), mask)
    let d1 = @simd.v128_and_(a1_s, non_hev_mask)
    let d2 = @simd.v128_and_(a2_s, non_hev_mask)
    q0_out = @simd.v128_xor(@simd.i8x16_sub_sat_s(q0s, dq0), sign_bit)
    p0_out = @simd.v128_xor(@simd.i8x16_add_sat_s(p0s, dp0), sign_bit)
    q1_out = @simd.v128_xor(@simd.i8x16_sub_sat_s(q1s, d1), sign_bit)
    p1_out = @simd.v128_xor(@simd.i8x16_add_sat_s(p1s, d1), sign_bit)
    q2_out = @simd.v128_xor(@simd.i8x16_sub_sat_s(q2s, d2), sign_bit)
    p2_out = @simd.v128_xor(@simd.i8x16_add_sat_s(p2s, d2), sign_bit)
  } else {
    let c1 = @simd.i8x16_splat(b'\x01')
    let a2_sub = @simd.i8x16_shr_s(@simd.i8x16_add_sat_s(hev_a, c1), 1)
    let dq0 = @simd.v128_and_(hev_a, mask)
    let dp0 = @simd.v128_and_(hev_b, mask)
    let d1 = @simd.v128_and_(a2_sub, non_hev_mask)
    q0_out = @simd.v128_xor(@simd.i8x16_sub_sat_s(q0s, dq0), sign_bit)
    p0_out = @simd.v128_xor(@simd.i8x16_add_sat_s(p0s, dp0), sign_bit)
    q1_out = @simd.v128_xor(@simd.i8x16_sub_sat_s(q1s, d1), sign_bit)
    p1_out = @simd.v128_xor(@simd.i8x16_add_sat_s(p1s, d1), sign_bit)
  }

  // Inverse 8x8 transpose back to row order
  let ra0 = lf_unpack_lo8(p3, p2_out)
  let rb0 = lf_unpack_hi8(p3, p2_out)
  let ra1 = lf_unpack_lo8(p1_out, p0_out)
  let rb1 = lf_unpack_hi8(p1_out, p0_out)
  let ra2 = lf_unpack_lo8(q0_out, q1_out)
  let rb2 = lf_unpack_hi8(q0_out, q1_out)
  let ra3 = lf_unpack_lo8(q2_out, q3)
  let rb3 = lf_unpack_hi8(q2_out, q3)

  let ru0 = lf_unpack_lo16(ra0, ra1)
  let ru1 = lf_unpack_hi16(ra0, ra1)
  let ru2 = lf_unpack_lo16(ra2, ra3)
  let ru3 = lf_unpack_hi16(ra2, ra3)
  let rv0 = lf_unpack_lo16(rb0, rb1)
  let rv1 = lf_unpack_hi16(rb0, rb1)
  let rv2 = lf_unpack_lo16(rb2, rb3)
  let rv3 = lf_unpack_hi16(rb2, rb3)

  let y0 = lf_unpack_lo32(ru0, ru2)
  let y1 = lf_unpack_hi32(ru0, ru2)
  let y2 = lf_unpack_lo32(ru1, ru3)
  let y3 = lf_unpack_hi32(ru1, ru3)
  let y4 = lf_unpack_lo32(rv0, rv2)
  let y5 = lf_unpack_hi32(rv0, rv2)
  let y6 = lf_unpack_lo32(rv1, rv3)
  let y7 = lf_unpack_hi32(rv1, rv3)

  @simd.v128_store64_lane(pixels, base, y0, 0)
  @simd.v128_store64_lane(pixels, base + stride, y1, 0)
  @simd.v128_store64_lane(pixels, base + s2, y2, 0)
  @simd.v128_store64_lane(pixels, base + s3, y3, 0)
  @simd.v128_store64_lane(pixels, base + s4, y4, 0)
  @simd.v128_store64_lane(pixels, base + s5, y5, 0)
  @simd.v128_store64_lane(pixels, base + s6, y6, 0)
  @simd.v128_store64_lane(pixels, base + s7, y7, 0)
  if !is_8 {
    let base2 = base + stride * 8
    @simd.v128_store64_lane(pixels, base2, y0, 1)
    @simd.v128_store64_lane(pixels, base2 + stride, y1, 1)
    @simd.v128_store64_lane(pixels, base2 + s2, y2, 1)
    @simd.v128_store64_lane(pixels, base2 + s3, y3, 1)
    @simd.v128_store64_lane(pixels, base2 + s4, y4, 1)
    @simd.v128_store64_lane(pixels, base2 + s5, y5, 1)
    @simd.v128_store64_lane(pixels, base2 + s6, y6, 1)
    @simd.v128_store64_lane(pixels, base2 + s7, y7, 1)
  }
}

///|
/// V128 SIMD vertical simple edge loop filter across 16 columns.
#warnings("-alert_experimental")
pub fn simple_filter_v_edge(
  pixels : FixedArray[Byte],
  point : Int32,
  stride : Int32,
  edge_limit : Int32,
) -> Unit {
  let s2 = stride * 2
  let p1 = @simd.v128_load(pixels, point - s2)
  let p0 = @simd.v128_load(pixels, point - stride)
  let q0 = @simd.v128_load(pixels, point)
  let q1 = @simd.v128_load(pixels, point + stride)
  let ad_p0q0 = lf_abs_diff_u8(p0, q0)
  let ad_p1q1 = lf_abs_diff_u8(p1, q1)
  let edge_sum = @simd.i8x16_add_sat_u(
    @simd.i8x16_add_sat_u(ad_p0q0, ad_p0q0),
    @simd.i8x16_shr_u(ad_p1q1, 1),
  )
  let vedg = @simd.i8x16_splat(
    (if edge_limit > 255 { 255 } else { edge_limit }).to_byte(),
  )
  let mask = @simd.i8x16_le_u(edge_sum, vedg)
  if !@simd.v128_any_true(mask) {
    return
  }
  let sign_bit = @simd.i8x16_splat(b'\x80')
  let p1s = @simd.v128_xor(p1, sign_bit)
  let p0s = @simd.v128_xor(p0, sign_bit)
  let q0s = @simd.v128_xor(q0, sign_bit)
  let q1s = @simd.v128_xor(q1, sign_bit)
  let w = lf_w_v128(@simd.i8x16_sub_sat_s(p1s, q1s), q0s, p0s)
  let c3 = @simd.i8x16_splat(b'\x03')
  let c4 = @simd.i8x16_splat(b'\x04')
  let a1 = @simd.v128_and_(
    @simd.i8x16_shr_s(@simd.i8x16_add_sat_s(w, c4), 3),
    mask,
  )
  let b = @simd.v128_and_(
    @simd.i8x16_shr_s(@simd.i8x16_add_sat_s(w, c3), 3),
    mask,
  )
  @simd.v128_store(
    pixels,
    point,
    @simd.v128_xor(@simd.i8x16_sub_sat_s(q0s, a1), sign_bit),
  )
  @simd.v128_store(
    pixels,
    point - stride,
    @simd.v128_xor(@simd.i8x16_add_sat_s(p0s, b), sign_bit),
  )
}

///|
/// V128 SIMD horizontal simple edge filter across 16 rows using a 16×4 transpose.
#warnings("-alert_experimental")
pub fn simple_filter_h_edge(
  pixels : FixedArray[Byte],
  point : Int32,
  stride : Int32,
  edge_limit : Int32,
) -> Unit {
  let s2 = stride * 2
  let s3 = stride * 3
  let s4 = stride * 4
  let mut b = point - 2
  let mut r0 = @simd.v128_load32_zero(pixels, b)
  r0 = @simd.v128_load32_lane(pixels, b + stride, r0, 1)
  r0 = @simd.v128_load32_lane(pixels, b + s2, r0, 2)
  r0 = @simd.v128_load32_lane(pixels, b + s3, r0, 3)
  b += s4
  let mut r1 = @simd.v128_load32_zero(pixels, b)
  r1 = @simd.v128_load32_lane(pixels, b + stride, r1, 1)
  r1 = @simd.v128_load32_lane(pixels, b + s2, r1, 2)
  r1 = @simd.v128_load32_lane(pixels, b + s3, r1, 3)
  b += s4
  let mut r2 = @simd.v128_load32_zero(pixels, b)
  r2 = @simd.v128_load32_lane(pixels, b + stride, r2, 1)
  r2 = @simd.v128_load32_lane(pixels, b + s2, r2, 2)
  r2 = @simd.v128_load32_lane(pixels, b + s3, r2, 3)
  b += s4
  let mut r3 = @simd.v128_load32_zero(pixels, b)
  r3 = @simd.v128_load32_lane(pixels, b + stride, r3, 1)
  r3 = @simd.v128_load32_lane(pixels, b + s2, r3, 2)
  r3 = @simd.v128_load32_lane(pixels, b + s3, r3, 3)

  // Transpose 16x4 -> p1, p0, q0, q1
  let t0 = @simd.i8x16_shuffle(
    r0, r1, 0, 16, 4, 20, 8, 24, 12, 28, 1, 17, 5, 21, 9, 25, 13, 29,
  )
  let t1 = @simd.i8x16_shuffle(
    r0, r1, 2, 18, 6, 22, 10, 26, 14, 30, 3, 19, 7, 23, 11, 27, 15, 31,
  )
  let t2 = @simd.i8x16_shuffle(
    r2, r3, 0, 16, 4, 20, 8, 24, 12, 28, 1, 17, 5, 21, 9, 25, 13, 29,
  )
  let t3 = @simd.i8x16_shuffle(
    r2, r3, 2, 18, 6, 22, 10, 26, 14, 30, 3, 19, 7, 23, 11, 27, 15, 31,
  )
  let p1 = @simd.i8x16_shuffle(
    t0, t2, 0, 2, 4, 6, 1, 3, 5, 7, 16, 18, 20, 22, 17, 19, 21, 23,
  )
  let p0 = @simd.i8x16_shuffle(
    t0, t2, 8, 10, 12, 14, 9, 11, 13, 15, 24, 26, 28, 30, 25, 27, 29, 31,
  )
  let q0 = @simd.i8x16_shuffle(
    t1, t3, 0, 2, 4, 6, 1, 3, 5, 7, 16, 18, 20, 22, 17, 19, 21, 23,
  )
  let q1 = @simd.i8x16_shuffle(
    t1, t3, 8, 10, 12, 14, 9, 11, 13, 15, 24, 26, 28, 30, 25, 27, 29, 31,
  )

  let ad_p0q0 = lf_abs_diff_u8(p0, q0)
  let ad_p1q1 = lf_abs_diff_u8(p1, q1)
  let edge_sum = @simd.i8x16_add_sat_u(
    @simd.i8x16_add_sat_u(ad_p0q0, ad_p0q0),
    @simd.i8x16_shr_u(ad_p1q1, 1),
  )
  let vedg = @simd.i8x16_splat(
    (if edge_limit > 255 { 255 } else { edge_limit }).to_byte(),
  )
  let mask = @simd.i8x16_le_u(edge_sum, vedg)
  if !@simd.v128_any_true(mask) {
    return
  }

  let sign_bit = @simd.i8x16_splat(b'\x80')
  let p1s = @simd.v128_xor(p1, sign_bit)
  let p0s = @simd.v128_xor(p0, sign_bit)
  let q0s = @simd.v128_xor(q0, sign_bit)
  let q1s = @simd.v128_xor(q1, sign_bit)
  let w = lf_w_v128(@simd.i8x16_sub_sat_s(p1s, q1s), q0s, p0s)
  let c3 = @simd.i8x16_splat(b'\x03')
  let c4 = @simd.i8x16_splat(b'\x04')
  let a1 = @simd.v128_and_(
    @simd.i8x16_shr_s(@simd.i8x16_add_sat_s(w, c4), 3),
    mask,
  )
  let bv = @simd.v128_and_(
    @simd.i8x16_shr_s(@simd.i8x16_add_sat_s(w, c3), 3),
    mask,
  )
  let q0_out = @simd.v128_xor(@simd.i8x16_sub_sat_s(q0s, a1), sign_bit)
  let p0_out = @simd.v128_xor(@simd.i8x16_add_sat_s(p0s, bv), sign_bit)

  let pq_lo = @simd.i8x16_shuffle(
    p0_out, q0_out, 0, 16, 1, 17, 2, 18, 3, 19, 4, 20, 5, 21, 6, 22, 7, 23,
  )
  let pq_hi = @simd.i8x16_shuffle(
    p0_out, q0_out, 8, 24, 9, 25, 10, 26, 11, 27, 12, 28, 13, 29, 14, 30, 15, 31,
  )
  let mut p = point - 1
  @simd.v128_store16_lane(pixels, p, pq_lo, 0)
  @simd.v128_store16_lane(pixels, p + stride, pq_lo, 1)
  @simd.v128_store16_lane(pixels, p + s2, pq_lo, 2)
  @simd.v128_store16_lane(pixels, p + s3, pq_lo, 3)
  p += s4
  @simd.v128_store16_lane(pixels, p, pq_lo, 4)
  @simd.v128_store16_lane(pixels, p + stride, pq_lo, 5)
  @simd.v128_store16_lane(pixels, p + s2, pq_lo, 6)
  @simd.v128_store16_lane(pixels, p + s3, pq_lo, 7)
  p += s4
  @simd.v128_store16_lane(pixels, p, pq_hi, 0)
  @simd.v128_store16_lane(pixels, p + stride, pq_hi, 1)
  @simd.v128_store16_lane(pixels, p + s2, pq_hi, 2)
  @simd.v128_store16_lane(pixels, p + s3, pq_hi, 3)
  p += s4
  @simd.v128_store16_lane(pixels, p, pq_hi, 4)
  @simd.v128_store16_lane(pixels, p + stride, pq_hi, 5)
  @simd.v128_store16_lane(pixels, p + s2, pq_hi, 6)
  @simd.v128_store16_lane(pixels, p + s3, pq_hi, 7)
}

///|
#warnings("-alert_experimental")
#inline
fn v128_load_i32x4(src : FixedArray[Int32], off : Int32) -> V128 {
  @simd.i32x4_const(
    src.unsafe_get(off).reinterpret_as_uint(),
    src.unsafe_get(off + 1).reinterpret_as_uint(),
    src.unsafe_get(off + 2).reinterpret_as_uint(),
    src.unsafe_get(off + 3).reinterpret_as_uint(),
  )
}

///|
#warnings("-alert_experimental")
#inline
fn v128_store_i32x4(dst : FixedArray[Int32], off : Int32, v : V128) -> Unit {
  dst.unsafe_set(off, @simd.i32x4_extract_lane(v, 0).reinterpret_as_int())
  dst.unsafe_set(off + 1, @simd.i32x4_extract_lane(v, 1).reinterpret_as_int())
  dst.unsafe_set(off + 2, @simd.i32x4_extract_lane(v, 2).reinterpret_as_int())
  dst.unsafe_set(off + 3, @simd.i32x4_extract_lane(v, 3).reinterpret_as_int())
}

///|
/// V128 SIMD quantization of 16 DCT coefficients in `in_coeffs[in_off..in_off+16]`.
/// When non-zero (`return > 0`), writes quantized levels to `out_q[q_off..]` in @core.zigzag
/// order and dequantized coefficients to `out_dq[dq_off..]` in natural order.
/// When all coefficients quantize to zero (`return 0`), leaves `out_q` and `out_dq` unspecified.
#warnings("-alert_experimental")
#inline
pub fn quantize_block(
  in_coeffs : FixedArray[Int32],
  in_off : Int32,
  m : @core.QuantMatrix,
  out_q : FixedArray[Int32],
  q_off : Int32,
  out_dq : FixedArray[Int32],
  dq_off : Int32,
) -> Int32 {
  let sharpen = m.sharpen
  let viq = @simd.i32x4_splat(m.iq_ac.reinterpret_as_uint())
  let vbias = @simd.i32x4_splat(m.bias_ac.reinterpret_as_uint())
  let viq0 = @simd.i32x4_replace_lane(viq, m.iq_dc.reinterpret_as_uint(), 0)
  let vbias0 = @simd.i32x4_replace_lane(
    vbias,
    m.bias_dc.reinterpret_as_uint(),
    0,
  )
  let vmax = @simd.i32x4_splat(2047U)

  let vc0 = v128_load_i32x4(in_coeffs, in_off)
  let vc1 = v128_load_i32x4(in_coeffs, in_off + 4)
  let vc2 = v128_load_i32x4(in_coeffs, in_off + 8)
  let vc3 = v128_load_i32x4(in_coeffs, in_off + 12)

  let vsh0 = v128_load_i32x4(sharpen, 0)
  let vsh1 = v128_load_i32x4(sharpen, 4)
  let vsh2 = v128_load_i32x4(sharpen, 8)
  let vsh3 = v128_load_i32x4(sharpen, 12)

  let vabs0 = @simd.i32x4_add(@simd.i32x4_abs(vc0), vsh0)
  let vabs1 = @simd.i32x4_add(@simd.i32x4_abs(vc1), vsh1)
  let vabs2 = @simd.i32x4_add(@simd.i32x4_abs(vc2), vsh2)
  let vabs3 = @simd.i32x4_add(@simd.i32x4_abs(vc3), vsh3)

  let vlev0 = @simd.i32x4_min_s(
    @simd.i32x4_shr_s(@simd.i32x4_add(@simd.i32x4_mul(vabs0, viq0), vbias0), 17),
    vmax,
  )
  let vlev1 = @simd.i32x4_min_s(
    @simd.i32x4_shr_s(@simd.i32x4_add(@simd.i32x4_mul(vabs1, viq), vbias), 17),
    vmax,
  )
  let vlev2 = @simd.i32x4_min_s(
    @simd.i32x4_shr_s(@simd.i32x4_add(@simd.i32x4_mul(vabs2, viq), vbias), 17),
    vmax,
  )
  let vlev3 = @simd.i32x4_min_s(
    @simd.i32x4_shr_s(@simd.i32x4_add(@simd.i32x4_mul(vabs3, viq), vbias), 17),
    vmax,
  )

  let nz0 = @simd.i32x4_gt_s(vlev0, zero_v128)
  let nz1 = @simd.i32x4_gt_s(vlev1, zero_v128)
  let nz2 = @simd.i32x4_gt_s(vlev2, zero_v128)
  let nz3 = @simd.i32x4_gt_s(vlev3, zero_v128)
  let nz_nat = @simd.i8x16_narrow_i16x8_s(
    @simd.i16x8_narrow_i32x4_s(nz0, nz1),
    @simd.i16x8_narrow_i32x4_s(nz2, nz3),
  )
  let nz_zz = @simd.i8x16_shuffle(
    nz_nat, nz_nat, 0, 1, 4, 8, 5, 2, 3, 6, 9, 12, 13, 10, 7, 11, 14, 15,
  )
  let mask = @simd.i8x16_bitmask(nz_zz)
  if mask == 0 {
    return 0
  }

  let vneg0 = @simd.i32x4_shr_s(vc0, 31)
  let vneg1 = @simd.i32x4_shr_s(vc1, 31)
  let vneg2 = @simd.i32x4_shr_s(vc2, 31)
  let vneg3 = @simd.i32x4_shr_s(vc3, 31)

  let vslev0 = @simd.i32x4_sub(@simd.v128_xor(vlev0, vneg0), vneg0)
  let vslev1 = @simd.i32x4_sub(@simd.v128_xor(vlev1, vneg1), vneg1)
  let vslev2 = @simd.i32x4_sub(@simd.v128_xor(vlev2, vneg2), vneg2)
  let vslev3 = @simd.i32x4_sub(@simd.v128_xor(vlev3, vneg3), vneg3)

  let vq = @simd.i32x4_splat(m.q_ac.reinterpret_as_uint())
  let vq0 = @simd.i32x4_replace_lane(vq, m.q_dc.reinterpret_as_uint(), 0)

  v128_store_i32x4(out_dq, dq_off, @simd.i32x4_mul(vslev0, vq0))
  v128_store_i32x4(out_dq, dq_off + 4, @simd.i32x4_mul(vslev1, vq))
  v128_store_i32x4(out_dq, dq_off + 8, @simd.i32x4_mul(vslev2, vq))
  v128_store_i32x4(out_dq, dq_off + 12, @simd.i32x4_mul(vslev3, vq))

  out_q.unsafe_set(
    q_off,
    @simd.i32x4_extract_lane(vslev0, 0).reinterpret_as_int(),
  )
  out_q.unsafe_set(
    q_off + 1,
    @simd.i32x4_extract_lane(vslev0, 1).reinterpret_as_int(),
  )
  out_q.unsafe_set(
    q_off + 5,
    @simd.i32x4_extract_lane(vslev0, 2).reinterpret_as_int(),
  )
  out_q.unsafe_set(
    q_off + 6,
    @simd.i32x4_extract_lane(vslev0, 3).reinterpret_as_int(),
  )
  out_q.unsafe_set(
    q_off + 2,
    @simd.i32x4_extract_lane(vslev1, 0).reinterpret_as_int(),
  )
  out_q.unsafe_set(
    q_off + 4,
    @simd.i32x4_extract_lane(vslev1, 1).reinterpret_as_int(),
  )
  out_q.unsafe_set(
    q_off + 7,
    @simd.i32x4_extract_lane(vslev1, 2).reinterpret_as_int(),
  )
  out_q.unsafe_set(
    q_off + 12,
    @simd.i32x4_extract_lane(vslev1, 3).reinterpret_as_int(),
  )
  out_q.unsafe_set(
    q_off + 3,
    @simd.i32x4_extract_lane(vslev2, 0).reinterpret_as_int(),
  )
  out_q.unsafe_set(
    q_off + 8,
    @simd.i32x4_extract_lane(vslev2, 1).reinterpret_as_int(),
  )
  out_q.unsafe_set(
    q_off + 11,
    @simd.i32x4_extract_lane(vslev2, 2).reinterpret_as_int(),
  )
  out_q.unsafe_set(
    q_off + 13,
    @simd.i32x4_extract_lane(vslev2, 3).reinterpret_as_int(),
  )
  out_q.unsafe_set(
    q_off + 9,
    @simd.i32x4_extract_lane(vslev3, 0).reinterpret_as_int(),
  )
  out_q.unsafe_set(
    q_off + 10,
    @simd.i32x4_extract_lane(vslev3, 1).reinterpret_as_int(),
  )
  out_q.unsafe_set(
    q_off + 14,
    @simd.i32x4_extract_lane(vslev3, 2).reinterpret_as_int(),
  )
  out_q.unsafe_set(
    q_off + 15,
    @simd.i32x4_extract_lane(vslev3, 3).reinterpret_as_int(),
  )
  32 - mask.clz()
}

///|
/// V128 SIMD forward 4×4 DCT on `(src - ref_buf)` matching `libwebp` `FTransform_C`.
#warnings("-alert_experimental")
pub fn fdct4x4(
  src : FixedArray[Byte],
  src_off : Int32,
  src_stride : Int32,
  ref_buf : FixedArray[Byte],
  ref_off : Int32,
  ref_stride : Int32,
  out : FixedArray[Int32],
  out_off : Int32,
) -> Unit {
  let src_s2 = src_stride * 2
  let src_s3 = src_stride * 3
  let ref_s2 = ref_stride * 2
  let ref_s3 = ref_stride * 3
  let mut vsrc = @simd.v128_load32_zero(src, src_off)
  vsrc = @simd.v128_load32_lane(src, src_off + src_stride, vsrc, 1)
  vsrc = @simd.v128_load32_lane(src, src_off + src_s2, vsrc, 2)
  vsrc = @simd.v128_load32_lane(src, src_off + src_s3, vsrc, 3)

  let mut vref = @simd.v128_load32_zero(ref_buf, ref_off)
  vref = @simd.v128_load32_lane(ref_buf, ref_off + ref_stride, vref, 1)
  vref = @simd.v128_load32_lane(ref_buf, ref_off + ref_s2, vref, 2)
  vref = @simd.v128_load32_lane(ref_buf, ref_off + ref_s3, vref, 3)

  let diff_lo = @simd.i16x8_sub(
    @simd.i16x8_extend_low_i8x16_u(vsrc),
    @simd.i16x8_extend_low_i8x16_u(vref),
  )
  let diff_hi = @simd.i16x8_sub(
    @simd.i16x8_extend_high_i8x16_u(vsrc),
    @simd.i16x8_extend_high_i8x16_u(vref),
  )
  let col01 = @simd.i8x16_shuffle(
    diff_lo, diff_hi, 0, 1, 8, 9, 16, 17, 24, 25, 2, 3, 10, 11, 18, 19, 26, 27,
  )
  let col32 = @simd.i8x16_shuffle(
    diff_lo, diff_hi, 6, 7, 14, 15, 22, 23, 30, 31, 4, 5, 12, 13, 20, 21, 28, 29,
  )
  let sum03_12 = @simd.i16x8_add(col01, col32)
  let sub03_12 = @simd.i16x8_sub(col01, col32)
  let sum12_03 = @simd.i8x16_shuffle(
    sum03_12, sum03_12, 8, 9, 10, 11, 12, 13, 14, 15, 0, 1, 2, 3, 4, 5, 6, 7,
  )
  let m02 = @simd.i16x8_shl(
    @simd.i8x16_shuffle(
      @simd.i16x8_add(sum03_12, sum12_03),
      @simd.i16x8_sub(sum03_12, sum12_03),
      0,
      1,
      2,
      3,
      4,
      5,
      6,
      7,
      16,
      17,
      18,
      19,
      20,
      21,
      22,
      23,
    ),
    3,
  )
  let a23 = @simd.i8x16_shuffle(
    sub03_12, sub03_12, 8, 9, 0, 1, 10, 11, 2, 3, 12, 13, 4, 5, 14, 15, 6, 7,
  )
  let k2217_5352 = @simd.i32x4_splat(2217U | (5352U << 16))
  let k_n5352_2217 = @simd.i32x4_splat(60184U | (2217U << 16))
  let k1812 = @simd.i32x4_splat(1812U)
  let k937 = @simd.i32x4_splat(937U)

  // Row pass across all 4 rows in parallel
  let m1 = @simd.i32x4_shr_s(
    @simd.i32x4_add(@simd.i32x4_dot_i16x8_s(a23, k2217_5352), k1812),
    9,
  )
  let m3 = @simd.i32x4_shr_s(
    @simd.i32x4_add(@simd.i32x4_dot_i16x8_s(a23, k_n5352_2217), k937),
    9,
  )
  let m13 = @simd.i16x8_narrow_i32x4_s(m1, m3)

  // Transpose intermediate matrix so rows 0..3 become ready for column pass
  let m02_tr = @simd.i8x16_shuffle(
    m02, m13, 0, 1, 16, 17, 8, 9, 24, 25, 2, 3, 18, 19, 10, 11, 26, 27,
  )
  let m32_tr = @simd.i8x16_shuffle(
    m02, m13, 6, 7, 22, 23, 14, 15, 30, 31, 4, 5, 20, 21, 12, 13, 28, 29,
  )
  let ca01 = @simd.i16x8_add(m02_tr, m32_tr)
  let ca32 = @simd.i16x8_sub(m02_tr, m32_tr)
  let ca0 = @simd.i32x4_extend_low_i16x8_s(ca01)
  let ca1 = @simd.i32x4_extend_high_i16x8_s(ca01)
  let ca3 = @simd.i32x4_extend_low_i16x8_s(ca32)
  let ca23 = @simd.i8x16_shuffle(
    ca32, ca32, 8, 9, 0, 1, 10, 11, 2, 3, 12, 13, 4, 5, 14, 15, 6, 7,
  )
  let k7 = @simd.i32x4_splat(7U)
  let k12000 = @simd.i32x4_splat(12000U)
  let k51000 = @simd.i32x4_splat(51000U)

  // Column pass across all 4 columns in parallel
  let nz = @simd.i32x4_sub(zero_v128, @simd.i32x4_ne(ca3, zero_v128))
  let o0 = @simd.i32x4_shr_s(@simd.i32x4_add(@simd.i32x4_add(ca0, ca1), k7), 4)
  let o1 = @simd.i32x4_add(
    @simd.i32x4_shr_s(
      @simd.i32x4_add(@simd.i32x4_dot_i16x8_s(ca23, k2217_5352), k12000),
      16,
    ),
    nz,
  )
  let o2 = @simd.i32x4_shr_s(@simd.i32x4_add(@simd.i32x4_sub(ca0, ca1), k7), 4)
  let o3 = @simd.i32x4_shr_s(
    @simd.i32x4_add(@simd.i32x4_dot_i16x8_s(ca23, k_n5352_2217), k51000),
    16,
  )

  v128_store_i32x4(out, out_off, o0)
  v128_store_i32x4(out, out_off + 4, o1)
  v128_store_i32x4(out, out_off + 8, o2)
  v128_store_i32x4(out, out_off + 12, o3)
}

///|
/// V128 SIMD DC-only inverse DCT + saturating add to `dst[off..]`.
#warnings("-alert_experimental")
#inline
pub fn idct4x4_dc_add(
  dc : Int32,
  dst : FixedArray[Byte],
  off : Int32,
  stride : Int32,
) -> Unit {
  let dc_val = ((dc + 4) >> 3).max(-255).min(255)
  let vdc = @simd.i16x8_splat(dc_val.to_uint16())
  let s2 = stride * 2
  let s3 = stride * 3
  let mut rows = @simd.v128_load32_zero(dst, off)
  rows = @simd.v128_load32_lane(dst, off + stride, rows, 1)
  rows = @simd.v128_load32_lane(dst, off + s2, rows, 2)
  rows = @simd.v128_load32_lane(dst, off + s3, rows, 3)
  let lo = @simd.i16x8_add(@simd.i16x8_extend_low_i8x16_u(rows), vdc)
  let hi = @simd.i16x8_add(@simd.i16x8_extend_high_i8x16_u(rows), vdc)
  let out = @simd.i8x16_narrow_i16x8_u(lo, hi)
  @simd.v128_store32_lane(dst, off, out, 0)
  @simd.v128_store32_lane(dst, off + stride, out, 1)
  @simd.v128_store32_lane(dst, off + s2, out, 2)
  @simd.v128_store32_lane(dst, off + s3, out, 3)
}

///|
/// V128 SIMD full 4×4 inverse DCT (RFC 6386 §14.4) + saturating add to `dst[dst_off..]`.
#warnings("-alert_experimental")
pub fn idct4x4_add(
  coeffs : FixedArray[Int32],
  c_off : Int32,
  dst : FixedArray[Byte],
  dst_off : Int32,
  stride : Int32,
) -> Unit {
  let p0 = v128_load_i32x4(coeffs, c_off)
  let p1 = v128_load_i32x4(coeffs, c_off + 4)
  let p2 = v128_load_i32x4(coeffs, c_off + 8)
  let p3 = v128_load_i32x4(coeffs, c_off + 12)
  let k35468 = @simd.i32x4_splat(35468U)
  let k20091 = @simd.i32x4_splat(20091U)

  // Column pass across all 4 columns in parallel
  let a = @simd.i32x4_add(p0, p2)
  let b = @simd.i32x4_sub(p0, p2)
  let c = @simd.i32x4_sub(
    @simd.i32x4_shr_s(@simd.i32x4_mul(p1, k35468), 16),
    @simd.i32x4_add(p3, @simd.i32x4_shr_s(@simd.i32x4_mul(p3, k20091), 16)),
  )
  let d = @simd.i32x4_add(
    @simd.i32x4_add(p1, @simd.i32x4_shr_s(@simd.i32x4_mul(p1, k20091), 16)),
    @simd.i32x4_shr_s(@simd.i32x4_mul(p3, k35468), 16),
  )
  let m0 = @simd.i32x4_add(a, d)
  let m1 = @simd.i32x4_add(b, c)
  let m2 = @simd.i32x4_sub(b, c)
  let m3 = @simd.i32x4_sub(a, d)

  // Transpose to run row pass across all 4 rows in parallel
  let it0 = @simd.i8x16_shuffle(
    m0, m1, 0, 1, 2, 3, 16, 17, 18, 19, 4, 5, 6, 7, 20, 21, 22, 23,
  )
  let it1 = @simd.i8x16_shuffle(
    m0, m1, 8, 9, 10, 11, 24, 25, 26, 27, 12, 13, 14, 15, 28, 29, 30, 31,
  )
  let it2 = @simd.i8x16_shuffle(
    m2, m3, 0, 1, 2, 3, 16, 17, 18, 19, 4, 5, 6, 7, 20, 21, 22, 23,
  )
  let it3 = @simd.i8x16_shuffle(
    m2, m3, 8, 9, 10, 11, 24, 25, 26, 27, 12, 13, 14, 15, 28, 29, 30, 31,
  )
  let t0 = @simd.i8x16_shuffle(
    it0, it2, 0, 1, 2, 3, 4, 5, 6, 7, 16, 17, 18, 19, 20, 21, 22, 23,
  )
  let t1 = @simd.i8x16_shuffle(
    it0, it2, 8, 9, 10, 11, 12, 13, 14, 15, 24, 25, 26, 27, 28, 29, 30, 31,
  )
  let t2 = @simd.i8x16_shuffle(
    it1, it3, 0, 1, 2, 3, 4, 5, 6, 7, 16, 17, 18, 19, 20, 21, 22, 23,
  )
  let t3 = @simd.i8x16_shuffle(
    it1, it3, 8, 9, 10, 11, 12, 13, 14, 15, 24, 25, 26, 27, 28, 29, 30, 31,
  )
  let ra = @simd.i32x4_add(t0, t2)
  let rb = @simd.i32x4_sub(t0, t2)
  let rc = @simd.i32x4_sub(
    @simd.i32x4_shr_s(@simd.i32x4_mul(t1, k35468), 16),
    @simd.i32x4_add(t3, @simd.i32x4_shr_s(@simd.i32x4_mul(t3, k20091), 16)),
  )
  let rd = @simd.i32x4_add(
    @simd.i32x4_add(t1, @simd.i32x4_shr_s(@simd.i32x4_mul(t1, k20091), 16)),
    @simd.i32x4_shr_s(@simd.i32x4_mul(t3, k35468), 16),
  )
  let k4 = @simd.i32x4_splat(4U)
  let q0 = @simd.i32x4_shr_s(@simd.i32x4_add(@simd.i32x4_add(ra, rd), k4), 3)
  let q1 = @simd.i32x4_shr_s(@simd.i32x4_add(@simd.i32x4_add(rb, rc), k4), 3)
  let q2 = @simd.i32x4_shr_s(@simd.i32x4_add(@simd.i32x4_sub(rb, rc), k4), 3)
  let q3 = @simd.i32x4_shr_s(@simd.i32x4_add(@simd.i32x4_sub(ra, rd), k4), 3)

  let q01 = @simd.i16x8_narrow_i32x4_s(q0, q1)
  let q23 = @simd.i16x8_narrow_i32x4_s(q2, q3)
  let r01 = @simd.i8x16_shuffle(
    q01, q23, 0, 1, 8, 9, 16, 17, 24, 25, 2, 3, 10, 11, 18, 19, 26, 27,
  )
  let r23 = @simd.i8x16_shuffle(
    q01, q23, 4, 5, 12, 13, 20, 21, 28, 29, 6, 7, 14, 15, 22, 23, 30, 31,
  )
  let s2 = stride * 2
  let s3 = stride * 3
  let mut vdst = @simd.v128_load32_zero(dst, dst_off)
  vdst = @simd.v128_load32_lane(dst, dst_off + stride, vdst, 1)
  vdst = @simd.v128_load32_lane(dst, dst_off + s2, vdst, 2)
  vdst = @simd.v128_load32_lane(dst, dst_off + s3, vdst, 3)
  let d_lo16 = @simd.i16x8_extend_low_i8x16_u(vdst)
  let d_hi16 = @simd.i16x8_extend_high_i8x16_u(vdst)
  let out = @simd.i8x16_narrow_i16x8_u(
    @simd.i16x8_add_sat_s(d_lo16, r01),
    @simd.i16x8_add_sat_s(d_hi16, r23),
  )
  @simd.v128_store32_lane(dst, dst_off, out, 0)
  @simd.v128_store32_lane(dst, dst_off + stride, out, 1)
  @simd.v128_store32_lane(dst, dst_off + s2, out, 2)
  @simd.v128_store32_lane(dst, dst_off + s3, out, 3)
}
