///|
/// RFC 6386 4×4 zigzag scan order.
pub let zigzag : ReadOnlyArray[Int32] = [
  0, 1, 4, 8, 5, 2, 3, 6, 9, 12, 13, 10, 7, 11, 14, 15,
]

///|
/// Category 3 DCT coefficient token probabilities.
pub let prob_dct_cat3 : ReadOnlyArray[Int32] = [173, 148, 140]

///|
/// Category 4 DCT coefficient token probabilities.
pub let prob_dct_cat4 : ReadOnlyArray[Int32] = [176, 155, 140, 135]

///|
/// Category 5 DCT coefficient token probabilities.
pub let prob_dct_cat5 : ReadOnlyArray[Int32] = [180, 157, 141, 134, 130]

///|
/// Category 6 DCT coefficient token probabilities.
pub let prob_dct_cat6 : ReadOnlyArray[Int32] = [
  254, 254, 243, 230, 196, 177, 153, 140, 133, 130, 129,
]

///|
/// Frequency sharpening weights applied to Y1 AC coefficients.
pub let vp8_freq_sharpening : ReadOnlyArray[Int32] = [
  0, 30, 60, 90, 30, 60, 90, 90, 60, 90, 90, 90, 90, 90, 90, 90,
]

///|
/// Block workspace row stride (`32` bytes).
pub const BPS : Int32 = 32

///|
/// Quantization matrix parameters for one coefficient plane (`Y1`, `Y2`, or `UV`).
#unsafe_cycle_free
pub(all) struct QuantMatrix {
  q_dc : Int32
  q_ac : Int32
  iq_dc : Int32
  iq_ac : Int32
  bias_dc : Int32
  bias_ac : Int32
  sharpen : FixedArray[Int32]
}

///|
/// Constructs a `QuantMatrix` for a given DC/AC quantizer step and dead-zone bias.
pub fn QuantMatrix::new(
  q_dc : Int32,
  q_ac : Int32,
  bias_dc_raw : Int32,
  bias_ac_raw : Int32,
  is_y1 : Bool,
) -> QuantMatrix {
  let iq_dc = (1 << 17) / q_dc
  let iq_ac = (1 << 17) / q_ac
  let bias_dc = ((bias_dc_raw << 17) + 128) >> 8
  let bias_ac = ((bias_ac_raw << 17) + 128) >> 8
  let sharpen = FixedArray::make(16, 0)
  if is_y1 {
    for i in 0..<16 {
      let q = if i == 0 { q_dc } else { q_ac }
      sharpen.unsafe_set(i, (vp8_freq_sharpening[i] * q) >> 11)
    }
  }
  { q_dc, q_ac, iq_dc, iq_ac, bias_dc, bias_ac, sharpen, }
}

///|
/// Rounded 2-tap integer average `(a + b + 1) >> 1`.
#inline
pub fn avg2_u8(a : Int32, b : Int32) -> Byte {
  ((a + b + 1) >> 1).to_byte()
}

///|
/// Rounded 3-tap `[1, 2, 1]` integer average `(a + 2*b + c + 2) >> 2`.
#inline
pub fn avg3_u8(a : Int32, b : Int32, c : Int32) -> Byte {
  ((a + 2 * b + c + 2) >> 2).to_byte()
}

///|
/// Applies one of the 10 RFC 6386 4×4 intra prediction modes in-place on `dst[off..]`.
/// Requires valid top row `dst[off - stride - 1 .. off - stride + 7]` and left column `dst[off - 1 + r*stride]`.
pub fn pred4x4(
  mode : Int32,
  dst : FixedArray[Byte],
  off : Int32,
  stride : Int32,
) -> Unit {
  let top_off = off - stride
  let p = dst.unsafe_get(top_off - 1).to_int()
  let a0 = dst.unsafe_get(top_off).to_int()
  let a1 = dst.unsafe_get(top_off + 1).to_int()
  let a2 = dst.unsafe_get(top_off + 2).to_int()
  let a3 = dst.unsafe_get(top_off + 3).to_int()
  let l0 = dst.unsafe_get(off - 1).to_int()
  let l1 = dst.unsafe_get(off + stride - 1).to_int()
  let l2 = dst.unsafe_get(off + stride * 2 - 1).to_int()
  let l3 = dst.unsafe_get(off + stride * 3 - 1).to_int()
  let r0 = off
  let r1 = off + stride
  let r2 = off + stride * 2
  let r3 = off + stride * 3
  match mode {
    0 => {
      // B_DC_PRED
      let dc = ((a0 + a1 + a2 + a3 + l0 + l1 + l2 + l3 + 4) >> 3).to_byte()
      for r in 0..<4 {
        let ro = off + r * stride
        dst.unsafe_set(ro, dc)
        dst.unsafe_set(ro + 1, dc)
        dst.unsafe_set(ro + 2, dc)
        dst.unsafe_set(ro + 3, dc)
      }
    }
    1 => {
      // B_TM_PRED
      let b0 = l0 - p
      let b1 = l1 - p
      let b2 = l2 - p
      let b3 = l3 - p
      dst.unsafe_set(r0, @color.clamp_byte(b0 + a0))
      dst.unsafe_set(r0 + 1, @color.clamp_byte(b0 + a1))
      dst.unsafe_set(r0 + 2, @color.clamp_byte(b0 + a2))
      dst.unsafe_set(r0 + 3, @color.clamp_byte(b0 + a3))
      dst.unsafe_set(r1, @color.clamp_byte(b1 + a0))
      dst.unsafe_set(r1 + 1, @color.clamp_byte(b1 + a1))
      dst.unsafe_set(r1 + 2, @color.clamp_byte(b1 + a2))
      dst.unsafe_set(r1 + 3, @color.clamp_byte(b1 + a3))
      dst.unsafe_set(r2, @color.clamp_byte(b2 + a0))
      dst.unsafe_set(r2 + 1, @color.clamp_byte(b2 + a1))
      dst.unsafe_set(r2 + 2, @color.clamp_byte(b2 + a2))
      dst.unsafe_set(r2 + 3, @color.clamp_byte(b2 + a3))
      dst.unsafe_set(r3, @color.clamp_byte(b3 + a0))
      dst.unsafe_set(r3 + 1, @color.clamp_byte(b3 + a1))
      dst.unsafe_set(r3 + 2, @color.clamp_byte(b3 + a2))
      dst.unsafe_set(r3 + 3, @color.clamp_byte(b3 + a3))
    }
    2 => {
      // B_VE_PRED
      let a4 = dst.unsafe_get(top_off + 4).to_int()
      let v0 = avg3_u8(p, a0, a1)
      let v1 = avg3_u8(a0, a1, a2)
      let v2 = avg3_u8(a1, a2, a3)
      let v3 = avg3_u8(a2, a3, a4)
      for r in 0..<4 {
        let ro = off + r * stride
        dst.unsafe_set(ro, v0)
        dst.unsafe_set(ro + 1, v1)
        dst.unsafe_set(ro + 2, v2)
        dst.unsafe_set(ro + 3, v3)
      }
    }
    3 => {
      // B_HE_PRED
      let h0 = avg3_u8(p, l0, l1)
      let h1 = avg3_u8(l0, l1, l2)
      let h2 = avg3_u8(l1, l2, l3)
      let h3 = avg3_u8(l2, l3, l3)
      dst.unsafe_set(r0, h0)
      dst.unsafe_set(r0 + 1, h0)
      dst.unsafe_set(r0 + 2, h0)
      dst.unsafe_set(r0 + 3, h0)
      dst.unsafe_set(r1, h1)
      dst.unsafe_set(r1 + 1, h1)
      dst.unsafe_set(r1 + 2, h1)
      dst.unsafe_set(r1 + 3, h1)
      dst.unsafe_set(r2, h2)
      dst.unsafe_set(r2 + 1, h2)
      dst.unsafe_set(r2 + 2, h2)
      dst.unsafe_set(r2 + 3, h2)
      dst.unsafe_set(r3, h3)
      dst.unsafe_set(r3 + 1, h3)
      dst.unsafe_set(r3 + 2, h3)
      dst.unsafe_set(r3 + 3, h3)
    }
    4 => {
      // B_LD_PRED
      let a4 = dst.unsafe_get(top_off + 4).to_int()
      let a5 = dst.unsafe_get(top_off + 5).to_int()
      let a6 = dst.unsafe_get(top_off + 6).to_int()
      let a7 = dst.unsafe_get(top_off + 7).to_int()
      let d0 = avg3_u8(a0, a1, a2)
      let d1 = avg3_u8(a1, a2, a3)
      let d2 = avg3_u8(a2, a3, a4)
      let d3 = avg3_u8(a3, a4, a5)
      let d4 = avg3_u8(a4, a5, a6)
      let d5 = avg3_u8(a5, a6, a7)
      let d6 = avg3_u8(a6, a7, a7)
      dst.unsafe_set(r0, d0)
      dst.unsafe_set(r0 + 1, d1)
      dst.unsafe_set(r0 + 2, d2)
      dst.unsafe_set(r0 + 3, d3)
      dst.unsafe_set(r1, d1)
      dst.unsafe_set(r1 + 1, d2)
      dst.unsafe_set(r1 + 2, d3)
      dst.unsafe_set(r1 + 3, d4)
      dst.unsafe_set(r2, d2)
      dst.unsafe_set(r2 + 1, d3)
      dst.unsafe_set(r2 + 2, d4)
      dst.unsafe_set(r2 + 3, d5)
      dst.unsafe_set(r3, d3)
      dst.unsafe_set(r3 + 1, d4)
      dst.unsafe_set(r3 + 2, d5)
      dst.unsafe_set(r3 + 3, d6)
    }
    5 => {
      // B_RD_PRED
      let d0 = avg3_u8(l3, l2, l1)
      let d1 = avg3_u8(l2, l1, l0)
      let d2 = avg3_u8(l1, l0, p)
      let d3 = avg3_u8(l0, p, a0)
      let d4 = avg3_u8(p, a0, a1)
      let d5 = avg3_u8(a0, a1, a2)
      let d6 = avg3_u8(a1, a2, a3)
      dst.unsafe_set(r0, d3)
      dst.unsafe_set(r0 + 1, d4)
      dst.unsafe_set(r0 + 2, d5)
      dst.unsafe_set(r0 + 3, d6)
      dst.unsafe_set(r1, d2)
      dst.unsafe_set(r1 + 1, d3)
      dst.unsafe_set(r1 + 2, d4)
      dst.unsafe_set(r1 + 3, d5)
      dst.unsafe_set(r2, d1)
      dst.unsafe_set(r2 + 1, d2)
      dst.unsafe_set(r2 + 2, d3)
      dst.unsafe_set(r2 + 3, d4)
      dst.unsafe_set(r3, d0)
      dst.unsafe_set(r3 + 1, d1)
      dst.unsafe_set(r3 + 2, d2)
      dst.unsafe_set(r3 + 3, d3)
    }
    6 => {
      // B_VR_PRED
      let v00 = avg2_u8(p, a0)
      let v01 = avg2_u8(a0, a1)
      let v02 = avg2_u8(a1, a2)
      let v03 = avg2_u8(a2, a3)
      let v10 = avg3_u8(l0, p, a0)
      let v11 = avg3_u8(p, a0, a1)
      let v12 = avg3_u8(a0, a1, a2)
      let v13 = avg3_u8(a1, a2, a3)
      let v20 = avg3_u8(l1, l0, p)
      let v30 = avg3_u8(l2, l1, l0)
      dst.unsafe_set(r0, v00)
      dst.unsafe_set(r0 + 1, v01)
      dst.unsafe_set(r0 + 2, v02)
      dst.unsafe_set(r0 + 3, v03)
      dst.unsafe_set(r1, v10)
      dst.unsafe_set(r1 + 1, v11)
      dst.unsafe_set(r1 + 2, v12)
      dst.unsafe_set(r1 + 3, v13)
      dst.unsafe_set(r2, v20)
      dst.unsafe_set(r2 + 1, v00)
      dst.unsafe_set(r2 + 2, v01)
      dst.unsafe_set(r2 + 3, v02)
      dst.unsafe_set(r3, v30)
      dst.unsafe_set(r3 + 1, v10)
      dst.unsafe_set(r3 + 2, v11)
      dst.unsafe_set(r3 + 3, v12)
    }
    7 => {
      // B_VL_PRED
      let a4 = dst.unsafe_get(top_off + 4).to_int()
      let a5 = dst.unsafe_get(top_off + 5).to_int()
      let a6 = dst.unsafe_get(top_off + 6).to_int()
      let a7 = dst.unsafe_get(top_off + 7).to_int()
      let v00 = avg2_u8(a0, a1)
      let v01 = avg2_u8(a1, a2)
      let v02 = avg2_u8(a2, a3)
      let v03 = avg2_u8(a3, a4)
      let v10 = avg3_u8(a0, a1, a2)
      let v11 = avg3_u8(a1, a2, a3)
      let v12 = avg3_u8(a2, a3, a4)
      let v13 = avg3_u8(a3, a4, a5)
      dst.unsafe_set(r0, v00)
      dst.unsafe_set(r0 + 1, v01)
      dst.unsafe_set(r0 + 2, v02)
      dst.unsafe_set(r0 + 3, v03)
      dst.unsafe_set(r1, v10)
      dst.unsafe_set(r1 + 1, v11)
      dst.unsafe_set(r1 + 2, v12)
      dst.unsafe_set(r1 + 3, v13)
      dst.unsafe_set(r2, v01)
      dst.unsafe_set(r2 + 1, v02)
      dst.unsafe_set(r2 + 2, v03)
      dst.unsafe_set(r2 + 3, avg3_u8(a4, a5, a6))
      dst.unsafe_set(r3, v11)
      dst.unsafe_set(r3 + 1, v12)
      dst.unsafe_set(r3 + 2, v13)
      dst.unsafe_set(r3 + 3, avg3_u8(a5, a6, a7))
    }
    8 => {
      // B_HD_PRED
      let v00 = avg2_u8(l0, p)
      let v01 = avg3_u8(l0, p, a0)
      let v02 = avg3_u8(p, a0, a1)
      let v03 = avg3_u8(a0, a1, a2)
      let v10 = avg2_u8(l1, l0)
      let v11 = avg3_u8(l1, l0, p)
      let v20 = avg2_u8(l2, l1)
      let v21 = avg3_u8(l2, l1, l0)
      let v30 = avg2_u8(l3, l2)
      let v31 = avg3_u8(l3, l2, l1)
      dst.unsafe_set(r0, v00)
      dst.unsafe_set(r0 + 1, v01)
      dst.unsafe_set(r0 + 2, v02)
      dst.unsafe_set(r0 + 3, v03)
      dst.unsafe_set(r1, v10)
      dst.unsafe_set(r1 + 1, v11)
      dst.unsafe_set(r1 + 2, v00)
      dst.unsafe_set(r1 + 3, v01)
      dst.unsafe_set(r2, v20)
      dst.unsafe_set(r2 + 1, v21)
      dst.unsafe_set(r2 + 2, v10)
      dst.unsafe_set(r2 + 3, v11)
      dst.unsafe_set(r3, v30)
      dst.unsafe_set(r3 + 1, v31)
      dst.unsafe_set(r3 + 2, v20)
      dst.unsafe_set(r3 + 3, v21)
    }
    _ => {
      // B_HU_PRED
      let v00 = avg2_u8(l0, l1)
      let v01 = avg3_u8(l0, l1, l2)
      let v10 = avg2_u8(l1, l2)
      let v11 = avg3_u8(l1, l2, l3)
      let v20 = avg2_u8(l2, l3)
      let v21 = avg3_u8(l2, l3, l3)
      let l3b = l3.to_byte()
      dst.unsafe_set(r0, v00)
      dst.unsafe_set(r0 + 1, v01)
      dst.unsafe_set(r0 + 2, v10)
      dst.unsafe_set(r0 + 3, v11)
      dst.unsafe_set(r1, v10)
      dst.unsafe_set(r1 + 1, v11)
      dst.unsafe_set(r1 + 2, v20)
      dst.unsafe_set(r1 + 3, v21)
      dst.unsafe_set(r2, v20)
      dst.unsafe_set(r2 + 1, v21)
      dst.unsafe_set(r2 + 2, l3b)
      dst.unsafe_set(r2 + 3, l3b)
      dst.unsafe_set(r3, l3b)
      dst.unsafe_set(r3 + 1, l3b)
      dst.unsafe_set(r3 + 2, l3b)
      dst.unsafe_set(r3 + 3, l3b)
    }
  }
}

///|
/// Forward 4×4 Walsh-Hadamard Transform matching `libwebp` `FTransformWHT`.
pub fn fwht4x4(in_dc : FixedArray[Int32], out_dc : FixedArray[Int32]) -> Unit {
  let d0 = in_dc.unsafe_get(0)
  let d1 = in_dc.unsafe_get(1)
  let d2 = in_dc.unsafe_get(2)
  let d3 = in_dc.unsafe_get(3)
  let a0 = d0 + d3
  let b0 = d1 + d2
  let c0 = d1 - d2
  let e0 = d0 - d3
  let m0 = a0 + b0
  let m1 = c0 + e0
  let m2 = a0 - b0
  let m3 = e0 - c0

  let d4 = in_dc.unsafe_get(4)
  let d5 = in_dc.unsafe_get(5)
  let d6 = in_dc.unsafe_get(6)
  let d7 = in_dc.unsafe_get(7)
  let a1 = d4 + d7
  let b1 = d5 + d6
  let c1 = d5 - d6
  let e1 = d4 - d7
  let m4 = a1 + b1
  let m5 = c1 + e1
  let m6 = a1 - b1
  let m7 = e1 - c1

  let d8 = in_dc.unsafe_get(8)
  let d9 = in_dc.unsafe_get(9)
  let d10 = in_dc.unsafe_get(10)
  let d11 = in_dc.unsafe_get(11)
  let a2 = d8 + d11
  let b2 = d9 + d10
  let c2 = d9 - d10
  let e2 = d8 - d11
  let m8 = a2 + b2
  let m9 = c2 + e2
  let m10 = a2 - b2
  let m11 = e2 - c2

  let d12 = in_dc.unsafe_get(12)
  let d13 = in_dc.unsafe_get(13)
  let d14 = in_dc.unsafe_get(14)
  let d15 = in_dc.unsafe_get(15)
  let a3 = d12 + d15
  let b3 = d13 + d14
  let c3 = d13 - d14
  let e3 = d12 - d15
  let m12 = a3 + b3
  let m13 = c3 + e3
  let m14 = a3 - b3
  let m15 = e3 - c3

  // Column pass
  let ca0 = m0 + m12
  let cb0 = m4 + m8
  let cc0 = m4 - m8
  let cd0 = m0 - m12
  out_dc.unsafe_set(0, (ca0 + cb0) >> 1)
  out_dc.unsafe_set(4, (cc0 + cd0) >> 1)
  out_dc.unsafe_set(8, (ca0 - cb0) >> 1)
  out_dc.unsafe_set(12, (cd0 - cc0) >> 1)

  let ca1 = m1 + m13
  let cb1 = m5 + m9
  let cc1 = m5 - m9
  let cd1 = m1 - m13
  out_dc.unsafe_set(1, (ca1 + cb1) >> 1)
  out_dc.unsafe_set(5, (cc1 + cd1) >> 1)
  out_dc.unsafe_set(9, (ca1 - cb1) >> 1)
  out_dc.unsafe_set(13, (cd1 - cc1) >> 1)

  let ca2 = m2 + m14
  let cb2 = m6 + m10
  let cc2 = m6 - m10
  let cd2 = m2 - m14
  out_dc.unsafe_set(2, (ca2 + cb2) >> 1)
  out_dc.unsafe_set(6, (cc2 + cd2) >> 1)
  out_dc.unsafe_set(10, (ca2 - cb2) >> 1)
  out_dc.unsafe_set(14, (cd2 - cc2) >> 1)

  let ca3 = m3 + m15
  let cb3 = m7 + m11
  let cc3 = m7 - m11
  let cd3 = m3 - m15
  out_dc.unsafe_set(3, (ca3 + cb3) >> 1)
  out_dc.unsafe_set(7, (cc3 + cd3) >> 1)
  out_dc.unsafe_set(11, (ca3 - cb3) >> 1)
  out_dc.unsafe_set(15, (cd3 - cc3) >> 1)
}

///|
/// Inverse 4×4 Walsh-Hadamard Transform writing into `out_dc[k * 16]`.
pub fn iwht4x4(
  in_dc : FixedArray[Int32],
  out_blocks : FixedArray[Int32],
) -> Unit {
  let d0 = in_dc.unsafe_get(0)
  let d4 = in_dc.unsafe_get(4)
  let d8 = in_dc.unsafe_get(8)
  let d12 = in_dc.unsafe_get(12)
  let a0 = d0 + d12
  let b0 = d4 + d8
  let c0 = d4 - d8
  let e0 = d0 - d12
  let m0 = a0 + b0
  let m4 = c0 + e0
  let m8 = a0 - b0
  let m12 = e0 - c0

  let d1 = in_dc.unsafe_get(1)
  let d5 = in_dc.unsafe_get(5)
  let d9 = in_dc.unsafe_get(9)
  let d13 = in_dc.unsafe_get(13)
  let a1 = d1 + d13
  let b1 = d5 + d9
  let c1 = d5 - d9
  let e1 = d1 - d13
  let m1 = a1 + b1
  let m5 = c1 + e1
  let m9 = a1 - b1
  let m13 = e1 - c1

  let d2 = in_dc.unsafe_get(2)
  let d6 = in_dc.unsafe_get(6)
  let d10 = in_dc.unsafe_get(10)
  let d14 = in_dc.unsafe_get(14)
  let a2 = d2 + d14
  let b2 = d6 + d10
  let c2 = d6 - d10
  let e2 = d2 - d14
  let m2 = a2 + b2
  let m6 = c2 + e2
  let m10 = a2 - b2
  let m14 = e2 - c2

  let d3 = in_dc.unsafe_get(3)
  let d7 = in_dc.unsafe_get(7)
  let d11 = in_dc.unsafe_get(11)
  let d15 = in_dc.unsafe_get(15)
  let a3 = d3 + d15
  let b3 = d7 + d11
  let c3 = d7 - d11
  let e3 = d3 - d15
  let m3 = a3 + b3
  let m7 = c3 + e3
  let m11 = a3 - b3
  let m15 = e3 - c3

  // Row pass
  let ra0 = m0 + m3
  let rb0 = m1 + m2
  let rc0 = m1 - m2
  let rd0 = m0 - m3
  out_blocks.unsafe_set(0, (ra0 + rb0 + 3) >> 3)
  out_blocks.unsafe_set(16, (rc0 + rd0 + 3) >> 3)
  out_blocks.unsafe_set(32, (ra0 - rb0 + 3) >> 3)
  out_blocks.unsafe_set(48, (rd0 - rc0 + 3) >> 3)

  let ra1 = m4 + m7
  let rb1 = m5 + m6
  let rc1 = m5 - m6
  let rd1 = m4 - m7
  out_blocks.unsafe_set(64, (ra1 + rb1 + 3) >> 3)
  out_blocks.unsafe_set(80, (rc1 + rd1 + 3) >> 3)
  out_blocks.unsafe_set(96, (ra1 - rb1 + 3) >> 3)
  out_blocks.unsafe_set(112, (rd1 - rc1 + 3) >> 3)

  let ra2 = m8 + m11
  let rb2 = m9 + m10
  let rc2 = m9 - m10
  let rd2 = m8 - m11
  out_blocks.unsafe_set(128, (ra2 + rb2 + 3) >> 3)
  out_blocks.unsafe_set(144, (rc2 + rd2 + 3) >> 3)
  out_blocks.unsafe_set(160, (ra2 - rb2 + 3) >> 3)
  out_blocks.unsafe_set(176, (rd2 - rc2 + 3) >> 3)

  let ra3 = m12 + m15
  let rb3 = m13 + m14
  let rc3 = m13 - m14
  let rd3 = m12 - m15
  out_blocks.unsafe_set(192, (ra3 + rb3 + 3) >> 3)
  out_blocks.unsafe_set(208, (rc3 + rd3 + 3) >> 3)
  out_blocks.unsafe_set(224, (ra3 - rb3 + 3) >> 3)
  out_blocks.unsafe_set(240, (rd3 - rc3 + 3) >> 3)
}

///|
/// 4×4 SSE between `a` and `b`.
pub fn sse4x4(
  a : FixedArray[Byte],
  a_off : Int32,
  a_stride : Int32,
  b : FixedArray[Byte],
  b_off : Int32,
  b_stride : Int32,
) -> Int32 {
  let mut sum = 0
  for r in 0..<4 {
    let ao = a_off + r * a_stride
    let bo = b_off + r * b_stride
    let d0 = a.unsafe_get(ao).to_int() - b.unsafe_get(bo).to_int()
    let d1 = a.unsafe_get(ao + 1).to_int() - b.unsafe_get(bo + 1).to_int()
    let d2 = a.unsafe_get(ao + 2).to_int() - b.unsafe_get(bo + 2).to_int()
    let d3 = a.unsafe_get(ao + 3).to_int() - b.unsafe_get(bo + 3).to_int()
    sum += d0 * d0 + d1 * d1 + d2 * d2 + d3 * d3
  }
  sum
}
