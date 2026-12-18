///|
/// Computes the sum of squared errors between two 16×16 blocks (scalar/Wasm-GC).
pub fn sse16x16(
  a : FixedArray[Byte],
  a_off : Int32,
  a_stride : Int32,
  b : FixedArray[Byte],
  b_off : Int32,
  b_stride : Int32,
) -> Int32 {
  let mut sum = 0
  let mut ao = a_off
  let mut bo = b_off
  for _ in 0..<16 {
    let mut c = 0
    while c < 16 {
      let d0 = a.unsafe_get(ao + c).to_int() - b.unsafe_get(bo + c).to_int()
      let d1 = a.unsafe_get(ao + c + 1).to_int() -
        b.unsafe_get(bo + c + 1).to_int()
      let d2 = a.unsafe_get(ao + c + 2).to_int() -
        b.unsafe_get(bo + c + 2).to_int()
      let d3 = a.unsafe_get(ao + c + 3).to_int() -
        b.unsafe_get(bo + c + 3).to_int()
      sum += d0 * d0 + d1 * d1 + d2 * d2 + d3 * d3
      c += 4
    }
    ao += a_stride
    bo += b_stride
  }
  sum
}

///|
/// Computes the sum of squared errors between two 8×8 blocks.
pub fn sse8x8(
  a : FixedArray[Byte],
  a_off : Int32,
  a_stride : Int32,
  b : FixedArray[Byte],
  b_off : Int32,
  b_stride : Int32,
) -> Int32 {
  let mut sum = 0
  let mut ao = a_off
  let mut bo = b_off
  for _ in 0..<8 {
    let d0 = a.unsafe_get(ao).to_int() - b.unsafe_get(bo).to_int()
    let d1 = a.unsafe_get(ao + 1).to_int() - b.unsafe_get(bo + 1).to_int()
    let d2 = a.unsafe_get(ao + 2).to_int() - b.unsafe_get(bo + 2).to_int()
    let d3 = a.unsafe_get(ao + 3).to_int() - b.unsafe_get(bo + 3).to_int()
    let d4 = a.unsafe_get(ao + 4).to_int() - b.unsafe_get(bo + 4).to_int()
    let d5 = a.unsafe_get(ao + 5).to_int() - b.unsafe_get(bo + 5).to_int()
    let d6 = a.unsafe_get(ao + 6).to_int() - b.unsafe_get(bo + 6).to_int()
    let d7 = a.unsafe_get(ao + 7).to_int() - b.unsafe_get(bo + 7).to_int()
    sum += d0 * d0 +
      d1 * d1 +
      d2 * d2 +
      d3 * d3 +
      d4 * d4 +
      d5 * d5 +
      d6 * d6 +
      d7 * d7
    ao += a_stride
    bo += b_stride
  }
  sum
}

///|
/// Generates VP8 16×16 intra prediction block for `mode`.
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
      let dc = if !has_top && !has_left {
        b'\x80'
      } else {
        let mut sum = 0
        if has_top {
          let to = off - stride
          for c in 0..<16 {
            sum += dst.unsafe_get(to + c).to_int()
          }
        }
        if has_left {
          for r in 0..<16 {
            sum += dst.unsafe_get(off + r * stride - 1).to_int()
          }
        }
        if has_top && has_left {
          ((sum + 16) >> 5).to_byte()
        } else {
          ((sum + 8) >> 4).to_byte()
        }
      }
      for r in 0..<16 {
        let ro = off + r * stride
        for c in 0..<16 {
          dst.unsafe_set(ro + c, dc)
        }
      }
    }
    1 => {
      let to = off - stride
      for r in 0..<16 {
        dst.unsafe_blit(off + r * stride, dst, to, 16)
      }
    }
    2 =>
      for r in 0..<16 {
        let ro = off + r * stride
        let lv = dst.unsafe_get(ro - 1)
        for c in 0..<16 {
          dst.unsafe_set(ro + c, lv)
        }
      }
    _ => {
      let to = off - stride
      let p = dst.unsafe_get(to - 1).to_int()
      for r in 0..<16 {
        let ro = off + r * stride
        let lp = dst.unsafe_get(ro - 1).to_int() - p
        for c in 0..<16 {
          dst.unsafe_set(
            ro + c,
            @color.clamp_byte(lp + dst.unsafe_get(to + c).to_int()),
          )
        }
      }
    }
  }
}

///|
/// Generates VP8 8×8 chroma intra prediction block for `mode`.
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
          let to = off - stride
          for c in 0..<8 {
            sum += dst.unsafe_get(to + c).to_int()
          }
        }
        if has_left {
          for r in 0..<8 {
            sum += dst.unsafe_get(off + r * stride - 1).to_int()
          }
        }
        if has_top && has_left {
          ((sum + 8) >> 4).to_byte()
        } else {
          ((sum + 4) >> 3).to_byte()
        }
      }
      for r in 0..<8 {
        let ro = off + r * stride
        for c in 0..<8 {
          dst.unsafe_set(ro + c, dc)
        }
      }
    }
    1 => {
      let to = off - stride
      for r in 0..<8 {
        dst.unsafe_blit(off + r * stride, dst, to, 8)
      }
    }
    2 =>
      for r in 0..<8 {
        let ro = off + r * stride
        let lv = dst.unsafe_get(ro - 1)
        for c in 0..<8 {
          dst.unsafe_set(ro + c, lv)
        }
      }
    _ => {
      let to = off - stride
      let p = dst.unsafe_get(to - 1).to_int()
      for r in 0..<8 {
        let ro = off + r * stride
        let lp = dst.unsafe_get(ro - 1).to_int() - p
        for c in 0..<8 {
          dst.unsafe_set(
            ro + c,
            @color.clamp_byte(lp + dst.unsafe_get(to + c).to_int()),
          )
        }
      }
    }
  }
}

///|
#inline
fn lf_clamp_i8(v : Int32) -> Int32 {
  if v < -128 {
    -128
  } else if v > 127 {
    127
  } else {
    v
  }
}

///|
#inline
fn lf_s2u(v : Int32) -> Byte {
  (lf_clamp_i8(v) + 128).to_byte()
}

///|
#inline
fn lf_abs_diff(a : Int32, b : Int32) -> Int32 {
  let d = a - b
  let m = d >> 31
  (d ^ m) - m
}

///|
#inline
fn lf_filter_edge_line(
  pixels : FixedArray[Byte],
  point : Int32,
  step : Int32,
  is_mb_edge : Bool,
  hev_thresh : Int32,
  interior_limit : Int32,
  edge_limit : Int32,
) -> Unit {
  let step2 = step * 2
  let p1 = pixels.unsafe_get(point - step2).to_int()
  let p0 = pixels.unsafe_get(point - step).to_int()
  let q0 = pixels.unsafe_get(point).to_int()
  let q1 = pixels.unsafe_get(point + step).to_int()
  if lf_abs_diff(p0, q0) * 2 + (lf_abs_diff(p1, q1) >> 1) > edge_limit {
    return
  }
  let ad_p10 = lf_abs_diff(p1, p0)
  let ad_q10 = lf_abs_diff(q1, q0)
  if ad_p10 > interior_limit || ad_q10 > interior_limit {
    return
  }
  let step3 = step * 3
  let step4 = step * 4
  let p3 = pixels.unsafe_get(point - step4).to_int()
  let p2 = pixels.unsafe_get(point - step3).to_int()
  let q2 = pixels.unsafe_get(point + step2).to_int()
  let q3 = pixels.unsafe_get(point + step3).to_int()
  if lf_abs_diff(p3, p2) > interior_limit ||
    lf_abs_diff(p2, p1) > interior_limit ||
    lf_abs_diff(q3, q2) > interior_limit ||
    lf_abs_diff(q2, q1) > interior_limit {
    return
  }
  let p1s = p1 - 128
  let p0s = p0 - 128
  let q0s = q0 - 128
  let q1s = q1 - 128
  let hv = ad_p10 > hev_thresh || ad_q10 > hev_thresh
  if hv || !is_mb_edge {
    let outer = if hv { lf_clamp_i8(p1s - q1s) } else { 0 }
    let a = lf_clamp_i8(outer + 3 * (q0s - p0s))
    let b = lf_clamp_i8(a + 3) >> 3
    let a1 = lf_clamp_i8(a + 4) >> 3
    pixels.unsafe_set(point, lf_s2u(q0s - a1))
    pixels.unsafe_set(point - step, lf_s2u(p0s + b))
    if !hv {
      let a2 = (a1 + 1) >> 1
      pixels.unsafe_set(point + step, lf_s2u(q1s - a2))
      pixels.unsafe_set(point - step2, lf_s2u(p1s + a2))
    }
  } else {
    let p2s = p2 - 128
    let q2s = q2 - 128
    let w = lf_clamp_i8(lf_clamp_i8(p1s - q1s) + 3 * (q0s - p0s))
    let a0 = lf_clamp_i8((27 * w + 63) >> 7)
    let a1 = lf_clamp_i8((18 * w + 63) >> 7)
    let a2 = lf_clamp_i8((9 * w + 63) >> 7)
    pixels.unsafe_set(point, lf_s2u(q0s - a0))
    pixels.unsafe_set(point - step, lf_s2u(p0s + a0))
    pixels.unsafe_set(point + step, lf_s2u(q1s - a1))
    pixels.unsafe_set(point - step2, lf_s2u(p1s + a1))
    pixels.unsafe_set(point + step2, lf_s2u(q2s - a2))
    pixels.unsafe_set(point - step3, lf_s2u(p2s + a2))
  }
}

///|
/// Applies the VP8 normal loop filter across a vertical edge.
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
  let mut pt = point
  if is_mb_edge {
    for _ in 0..<count {
      lf_filter_edge_line(
        pixels, pt, stride, true, hev_thresh, interior_limit, edge_limit,
      )
      pt += 1
    }
  } else {
    for _ in 0..<count {
      lf_filter_edge_line(
        pixels, pt, stride, false, hev_thresh, interior_limit, edge_limit,
      )
      pt += 1
    }
  }
}

///|
/// Applies the VP8 normal loop filter across a horizontal edge.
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
  let mut pt = point
  if is_mb_edge {
    for _ in 0..<count {
      lf_filter_edge_line(
        pixels, pt, 1, true, hev_thresh, interior_limit, edge_limit,
      )
      pt += stride
    }
  } else {
    for _ in 0..<count {
      lf_filter_edge_line(
        pixels, pt, 1, false, hev_thresh, interior_limit, edge_limit,
      )
      pt += stride
    }
  }
}

///|
#inline
fn lf_simple_filter(
  pixels : FixedArray[Byte],
  point : Int32,
  col_step : Int32,
  edge_step : Int32,
  edge_limit : Int32,
) -> Unit {
  let edge_step2 = edge_step * 2
  let mut pt = point
  for _ in 0..<16 {
    let p1 = pixels.unsafe_get(pt - edge_step2).to_int()
    let p0 = pixels.unsafe_get(pt - edge_step).to_int()
    let q0 = pixels.unsafe_get(pt).to_int()
    let q1 = pixels.unsafe_get(pt + edge_step).to_int()
    if lf_abs_diff(p0, q0) * 2 + (lf_abs_diff(p1, q1) >> 1) <= edge_limit {
      let p1s = p1 - 128
      let p0s = p0 - 128
      let q0s = q0 - 128
      let q1s = q1 - 128
      let a = lf_clamp_i8(lf_clamp_i8(p1s - q1s) + 3 * (q0s - p0s))
      let b = lf_clamp_i8(a + 3) >> 3
      let a1 = lf_clamp_i8(a + 4) >> 3
      pixels.unsafe_set(pt, lf_s2u(q0s - a1))
      pixels.unsafe_set(pt - edge_step, lf_s2u(p0s + b))
    }
    pt += col_step
  }
}

///|
/// Applies the VP8 simple loop filter across a vertical edge.
pub fn simple_filter_v_edge(
  pixels : FixedArray[Byte],
  point : Int32,
  stride : Int32,
  edge_limit : Int32,
) -> Unit {
  lf_simple_filter(pixels, point, 1, stride, edge_limit)
}

///|
/// Applies the VP8 simple loop filter across a horizontal edge.
pub fn simple_filter_h_edge(
  pixels : FixedArray[Byte],
  point : Int32,
  stride : Int32,
  edge_limit : Int32,
) -> Unit {
  lf_simple_filter(pixels, point, stride, 1, edge_limit)
}

///|
/// Quantizes 16 DCT coefficients in `in_coeffs[in_off..in_off+16]` (branchless scalar).
/// Writes quantized levels to `out_q[q_off..]` and dequantized coefficients to `out_dq[dq_off..]`.
/// Returns `last_nz + 1` (number of coefficients in @core.zigzag order up to last non-zero, `0` if all zero).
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
  let mut nz_mask = 0
  let c0 = in_coeffs.unsafe_get(in_off)
  let neg0 = c0 >> 31
  let abs_c0 = (c0 ^ neg0) - neg0 + sharpen.unsafe_get(0)
  let raw0 = (abs_c0 * m.iq_dc + m.bias_dc) >> 17
  let ov0 = raw0 - 2047
  let level0 = raw0 - (ov0 & (ov0 >> 31).lnot())
  nz_mask = nz_mask | ((-level0 >> 31) & 1)
  let slevel0 = (level0 ^ neg0) - neg0
  out_q.unsafe_set(q_off, slevel0)
  out_dq.unsafe_set(dq_off, slevel0 * m.q_dc)

  let iq_ac = m.iq_ac
  let bias_ac = m.bias_ac
  let q_ac = m.q_ac
  for z in 1..<16 {
    let pos = @core.zigzag.unsafe_get(z)
    let c = in_coeffs.unsafe_get(in_off + pos)
    let neg = c >> 31
    let abs_c = (c ^ neg) - neg + sharpen.unsafe_get(pos)
    let raw = (abs_c * iq_ac + bias_ac) >> 17
    let ov = raw - 2047
    let level = raw - (ov & (ov >> 31).lnot())
    nz_mask = nz_mask | ((-level >> 31) & (1 << z))
    let slevel = (level ^ neg) - neg
    out_q.unsafe_set(q_off + z, slevel)
    out_dq.unsafe_set(dq_off + pos, slevel * q_ac)
  }
  32 - nz_mask.clz()
}

///|
/// Forward 4×4 DCT on `(src - ref_buf)` matching `libwebp` `FTransform_C`.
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
  let s0 = src_off
  let rf0 = ref_off
  let d00 = src.unsafe_get(s0).to_int() - ref_buf.unsafe_get(rf0).to_int()
  let d01 = src.unsafe_get(s0 + 1).to_int() -
    ref_buf.unsafe_get(rf0 + 1).to_int()
  let d02 = src.unsafe_get(s0 + 2).to_int() -
    ref_buf.unsafe_get(rf0 + 2).to_int()
  let d03 = src.unsafe_get(s0 + 3).to_int() -
    ref_buf.unsafe_get(rf0 + 3).to_int()
  let r0a0 = d00 + d03
  let r0a1 = d01 + d02
  let r0a2 = d01 - d02
  let r0a3 = d00 - d03
  let m0 = (r0a0 + r0a1) * 8
  let m1 = (r0a2 * 2217 + r0a3 * 5352 + 1812) >> 9
  let m2 = (r0a0 - r0a1) * 8
  let m3 = (r0a3 * 2217 - r0a2 * 5352 + 937) >> 9

  let s1 = s0 + src_stride
  let rf1 = rf0 + ref_stride
  let d10 = src.unsafe_get(s1).to_int() - ref_buf.unsafe_get(rf1).to_int()
  let d11 = src.unsafe_get(s1 + 1).to_int() -
    ref_buf.unsafe_get(rf1 + 1).to_int()
  let d12 = src.unsafe_get(s1 + 2).to_int() -
    ref_buf.unsafe_get(rf1 + 2).to_int()
  let d13 = src.unsafe_get(s1 + 3).to_int() -
    ref_buf.unsafe_get(rf1 + 3).to_int()
  let r1a0 = d10 + d13
  let r1a1 = d11 + d12
  let r1a2 = d11 - d12
  let r1a3 = d10 - d13
  let m4 = (r1a0 + r1a1) * 8
  let m5 = (r1a2 * 2217 + r1a3 * 5352 + 1812) >> 9
  let m6 = (r1a0 - r1a1) * 8
  let m7 = (r1a3 * 2217 - r1a2 * 5352 + 937) >> 9

  let s2 = s1 + src_stride
  let rf2 = rf1 + ref_stride
  let d20 = src.unsafe_get(s2).to_int() - ref_buf.unsafe_get(rf2).to_int()
  let d21 = src.unsafe_get(s2 + 1).to_int() -
    ref_buf.unsafe_get(rf2 + 1).to_int()
  let d22 = src.unsafe_get(s2 + 2).to_int() -
    ref_buf.unsafe_get(rf2 + 2).to_int()
  let d23 = src.unsafe_get(s2 + 3).to_int() -
    ref_buf.unsafe_get(rf2 + 3).to_int()
  let r2a0 = d20 + d23
  let r2a1 = d21 + d22
  let r2a2 = d21 - d22
  let r2a3 = d20 - d23
  let m8 = (r2a0 + r2a1) * 8
  let m9 = (r2a2 * 2217 + r2a3 * 5352 + 1812) >> 9
  let m10 = (r2a0 - r2a1) * 8
  let m11 = (r2a3 * 2217 - r2a2 * 5352 + 937) >> 9

  let s3 = s2 + src_stride
  let rf3 = rf2 + ref_stride
  let d30 = src.unsafe_get(s3).to_int() - ref_buf.unsafe_get(rf3).to_int()
  let d31 = src.unsafe_get(s3 + 1).to_int() -
    ref_buf.unsafe_get(rf3 + 1).to_int()
  let d32 = src.unsafe_get(s3 + 2).to_int() -
    ref_buf.unsafe_get(rf3 + 2).to_int()
  let d33 = src.unsafe_get(s3 + 3).to_int() -
    ref_buf.unsafe_get(rf3 + 3).to_int()
  let r3a0 = d30 + d33
  let r3a1 = d31 + d32
  let r3a2 = d31 - d32
  let r3a3 = d30 - d33
  let m12 = (r3a0 + r3a1) * 8
  let m13 = (r3a2 * 2217 + r3a3 * 5352 + 1812) >> 9
  let m14 = (r3a0 - r3a1) * 8
  let m15 = (r3a3 * 2217 - r3a2 * 5352 + 937) >> 9

  // Column pass
  let c0a0 = m0 + m12
  let c0a1 = m4 + m8
  let c0a2 = m4 - m8
  let c0a3 = m0 - m12
  let nz0 = if c0a3 != 0 { 1 } else { 0 }
  out.unsafe_set(out_off, (c0a0 + c0a1 + 7) >> 4)
  out.unsafe_set(out_off + 4, ((c0a2 * 2217 + c0a3 * 5352 + 12000) >> 16) + nz0)
  out.unsafe_set(out_off + 8, (c0a0 - c0a1 + 7) >> 4)
  out.unsafe_set(out_off + 12, (c0a3 * 2217 - c0a2 * 5352 + 51000) >> 16)

  let c1a0 = m1 + m13
  let c1a1 = m5 + m9
  let c1a2 = m5 - m9
  let c1a3 = m1 - m13
  let nz1 = if c1a3 != 0 { 1 } else { 0 }
  out.unsafe_set(out_off + 1, (c1a0 + c1a1 + 7) >> 4)
  out.unsafe_set(out_off + 5, ((c1a2 * 2217 + c1a3 * 5352 + 12000) >> 16) + nz1)
  out.unsafe_set(out_off + 9, (c1a0 - c1a1 + 7) >> 4)
  out.unsafe_set(out_off + 13, (c1a3 * 2217 - c1a2 * 5352 + 51000) >> 16)

  let c2a0 = m2 + m14
  let c2a1 = m6 + m10
  let c2a2 = m6 - m10
  let c2a3 = m2 - m14
  let nz2 = if c2a3 != 0 { 1 } else { 0 }
  out.unsafe_set(out_off + 2, (c2a0 + c2a1 + 7) >> 4)
  out.unsafe_set(out_off + 6, ((c2a2 * 2217 + c2a3 * 5352 + 12000) >> 16) + nz2)
  out.unsafe_set(out_off + 10, (c2a0 - c2a1 + 7) >> 4)
  out.unsafe_set(out_off + 14, (c2a3 * 2217 - c2a2 * 5352 + 51000) >> 16)

  let c3a0 = m3 + m15
  let c3a1 = m7 + m11
  let c3a2 = m7 - m11
  let c3a3 = m3 - m15
  let nz3 = if c3a3 != 0 { 1 } else { 0 }
  out.unsafe_set(out_off + 3, (c3a0 + c3a1 + 7) >> 4)
  out.unsafe_set(out_off + 7, ((c3a2 * 2217 + c3a3 * 5352 + 12000) >> 16) + nz3)
  out.unsafe_set(out_off + 11, (c3a0 - c3a1 + 7) >> 4)
  out.unsafe_set(out_off + 15, (c3a3 * 2217 - c3a2 * 5352 + 51000) >> 16)
}

///|
/// DC-only inverse DCT + saturating add to `dst[off..]`.
#inline
pub fn idct4x4_dc_add(
  dc : Int32,
  dst : FixedArray[Byte],
  off : Int32,
  stride : Int32,
) -> Unit {
  let dc_val = (dc + 4) >> 3
  for r in 0..<4 {
    let ro = off + r * stride
    dst.unsafe_set(ro, @color.clamp_byte(dst.unsafe_get(ro).to_int() + dc_val))
    dst.unsafe_set(
      ro + 1,
      @color.clamp_byte(dst.unsafe_get(ro + 1).to_int() + dc_val),
    )
    dst.unsafe_set(
      ro + 2,
      @color.clamp_byte(dst.unsafe_get(ro + 2).to_int() + dc_val),
    )
    dst.unsafe_set(
      ro + 3,
      @color.clamp_byte(dst.unsafe_get(ro + 3).to_int() + dc_val),
    )
  }
}

///|
/// Full 4×4 inverse DCT (RFC 6386 §14.4) + saturating add to `dst[dst_off..]`.
pub fn idct4x4_add(
  coeffs : FixedArray[Int32],
  c_off : Int32,
  dst : FixedArray[Byte],
  dst_off : Int32,
  stride : Int32,
) -> Unit {
  let p00 = coeffs.unsafe_get(c_off)
  let p10 = coeffs.unsafe_get(c_off + 4)
  let p20 = coeffs.unsafe_get(c_off + 8)
  let p30 = coeffs.unsafe_get(c_off + 12)
  let a0 = p00 + p20
  let b0 = p00 - p20
  let cc0 = ((p10 * 35468) >> 16) - (p30 + ((p30 * 20091) >> 16))
  let d0 = p10 + ((p10 * 20091) >> 16) + ((p30 * 35468) >> 16)
  let m0 = a0 + d0
  let m4 = b0 + cc0
  let m8 = b0 - cc0
  let m12 = a0 - d0

  let p01 = coeffs.unsafe_get(c_off + 1)
  let p11 = coeffs.unsafe_get(c_off + 5)
  let p21 = coeffs.unsafe_get(c_off + 9)
  let p31 = coeffs.unsafe_get(c_off + 13)
  let a1 = p01 + p21
  let b1 = p01 - p21
  let cc1 = ((p11 * 35468) >> 16) - (p31 + ((p31 * 20091) >> 16))
  let d1 = p11 + ((p11 * 20091) >> 16) + ((p31 * 35468) >> 16)
  let m1 = a1 + d1
  let m5 = b1 + cc1
  let m9 = b1 - cc1
  let m13 = a1 - d1

  let p02 = coeffs.unsafe_get(c_off + 2)
  let p12 = coeffs.unsafe_get(c_off + 6)
  let p22 = coeffs.unsafe_get(c_off + 10)
  let p32 = coeffs.unsafe_get(c_off + 14)
  let a2 = p02 + p22
  let b2 = p02 - p22
  let cc2 = ((p12 * 35468) >> 16) - (p32 + ((p32 * 20091) >> 16))
  let d2 = p12 + ((p12 * 20091) >> 16) + ((p32 * 35468) >> 16)
  let m2 = a2 + d2
  let m6 = b2 + cc2
  let m10 = b2 - cc2
  let m14 = a2 - d2

  let p03 = coeffs.unsafe_get(c_off + 3)
  let p13 = coeffs.unsafe_get(c_off + 7)
  let p23 = coeffs.unsafe_get(c_off + 11)
  let p33 = coeffs.unsafe_get(c_off + 15)
  let a3 = p03 + p23
  let b3 = p03 - p23
  let cc3 = ((p13 * 35468) >> 16) - (p33 + ((p33 * 20091) >> 16))
  let d3 = p13 + ((p13 * 20091) >> 16) + ((p33 * 35468) >> 16)
  let m3 = a3 + d3
  let m7 = b3 + cc3
  let m11 = b3 - cc3
  let m15 = a3 - d3

  // Row pass
  let ra0 = m0 + m2
  let rb0 = m0 - m2
  let rcc0 = ((m1 * 35468) >> 16) - (m3 + ((m3 * 20091) >> 16))
  let rd0 = m1 + ((m1 * 20091) >> 16) + ((m3 * 35468) >> 16)
  dst.unsafe_set(
    dst_off,
    @color.clamp_byte(dst.unsafe_get(dst_off).to_int() + ((ra0 + rd0 + 4) >> 3)),
  )
  dst.unsafe_set(
    dst_off + 1,
    @color.clamp_byte(
      dst.unsafe_get(dst_off + 1).to_int() + ((rb0 + rcc0 + 4) >> 3),
    ),
  )
  dst.unsafe_set(
    dst_off + 2,
    @color.clamp_byte(
      dst.unsafe_get(dst_off + 2).to_int() + ((rb0 - rcc0 + 4) >> 3),
    ),
  )
  dst.unsafe_set(
    dst_off + 3,
    @color.clamp_byte(
      dst.unsafe_get(dst_off + 3).to_int() + ((ra0 - rd0 + 4) >> 3),
    ),
  )

  let ro1 = dst_off + stride
  let ra1 = m4 + m6
  let rb1 = m4 - m6
  let rcc1 = ((m5 * 35468) >> 16) - (m7 + ((m7 * 20091) >> 16))
  let rd1 = m5 + ((m5 * 20091) >> 16) + ((m7 * 35468) >> 16)
  dst.unsafe_set(
    ro1,
    @color.clamp_byte(dst.unsafe_get(ro1).to_int() + ((ra1 + rd1 + 4) >> 3)),
  )
  dst.unsafe_set(
    ro1 + 1,
    @color.clamp_byte(
      dst.unsafe_get(ro1 + 1).to_int() + ((rb1 + rcc1 + 4) >> 3),
    ),
  )
  dst.unsafe_set(
    ro1 + 2,
    @color.clamp_byte(
      dst.unsafe_get(ro1 + 2).to_int() + ((rb1 - rcc1 + 4) >> 3),
    ),
  )
  dst.unsafe_set(
    ro1 + 3,
    @color.clamp_byte(dst.unsafe_get(ro1 + 3).to_int() + ((ra1 - rd1 + 4) >> 3)),
  )

  let ro2 = ro1 + stride
  let ra2 = m8 + m10
  let rb2 = m8 - m10
  let rcc2 = ((m9 * 35468) >> 16) - (m11 + ((m11 * 20091) >> 16))
  let rd2 = m9 + ((m9 * 20091) >> 16) + ((m11 * 35468) >> 16)
  dst.unsafe_set(
    ro2,
    @color.clamp_byte(dst.unsafe_get(ro2).to_int() + ((ra2 + rd2 + 4) >> 3)),
  )
  dst.unsafe_set(
    ro2 + 1,
    @color.clamp_byte(
      dst.unsafe_get(ro2 + 1).to_int() + ((rb2 + rcc2 + 4) >> 3),
    ),
  )
  dst.unsafe_set(
    ro2 + 2,
    @color.clamp_byte(
      dst.unsafe_get(ro2 + 2).to_int() + ((rb2 - rcc2 + 4) >> 3),
    ),
  )
  dst.unsafe_set(
    ro2 + 3,
    @color.clamp_byte(dst.unsafe_get(ro2 + 3).to_int() + ((ra2 - rd2 + 4) >> 3)),
  )

  let ro3 = ro2 + stride
  let ra3 = m12 + m14
  let rb3 = m12 - m14
  let rcc3 = ((m13 * 35468) >> 16) - (m15 + ((m15 * 20091) >> 16))
  let rd3 = m13 + ((m13 * 20091) >> 16) + ((m15 * 35468) >> 16)
  dst.unsafe_set(
    ro3,
    @color.clamp_byte(dst.unsafe_get(ro3).to_int() + ((ra3 + rd3 + 4) >> 3)),
  )
  dst.unsafe_set(
    ro3 + 1,
    @color.clamp_byte(
      dst.unsafe_get(ro3 + 1).to_int() + ((rb3 + rcc3 + 4) >> 3),
    ),
  )
  dst.unsafe_set(
    ro3 + 2,
    @color.clamp_byte(
      dst.unsafe_get(ro3 + 2).to_int() + ((rb3 - rcc3 + 4) >> 3),
    ),
  )
  dst.unsafe_set(
    ro3 + 3,
    @color.clamp_byte(dst.unsafe_get(ro3 + 3).to_int() + ((ra3 - rd3 + 4) >> 3)),
  )
}
