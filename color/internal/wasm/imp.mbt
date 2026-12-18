///|
#warnings("-alert_experimental")
#inline
fn simd_y_8(
  r16 : V128,
  g16 : V128,
  b16 : V128,
  cy_r : V128,
  cy_g : V128,
  cy_b : V128,
  cy_bias : V128,
) -> V128 {
  let lo = @simd.i32x4_shr_u(
    @simd.i32x4_add(
      @simd.i32x4_add(
        @simd.i32x4_extmul_low_i16x8_u(r16, cy_r),
        @simd.i32x4_extmul_low_i16x8_u(g16, cy_g),
      ),
      @simd.i32x4_add(@simd.i32x4_extmul_low_i16x8_u(b16, cy_b), cy_bias),
    ),
    16,
  )
  let hi = @simd.i32x4_shr_u(
    @simd.i32x4_add(
      @simd.i32x4_add(
        @simd.i32x4_extmul_high_i16x8_u(r16, cy_r),
        @simd.i32x4_extmul_high_i16x8_u(g16, cy_g),
      ),
      @simd.i32x4_add(@simd.i32x4_extmul_high_i16x8_u(b16, cy_b), cy_bias),
    ),
    16,
  )
  @simd.i16x8_narrow_i32x4_u(lo, hi)
}

///|
/// SIMD RGB/RGBA -> Y conversion for 16 pixels using exact BT.601 fixed-point constants.
#warnings("-alert_experimental")
#inline
fn simd_y_16(
  r : V128,
  g : V128,
  b : V128,
  cy_r : V128,
  cy_g : V128,
  cy_b : V128,
  cy_bias : V128,
) -> V128 {
  let y_lo = simd_y_8(
    @simd.i16x8_extend_low_i8x16_u(r),
    @simd.i16x8_extend_low_i8x16_u(g),
    @simd.i16x8_extend_low_i8x16_u(b),
    cy_r,
    cy_g,
    cy_b,
    cy_bias,
  )
  let y_hi = simd_y_8(
    @simd.i16x8_extend_high_i8x16_u(r),
    @simd.i16x8_extend_high_i8x16_u(g),
    @simd.i16x8_extend_high_i8x16_u(b),
    cy_r,
    cy_g,
    cy_b,
    cy_bias,
  )
  @simd.i8x16_narrow_i16x8_u(y_lo, y_hi)
}

///|
/// Computes 8 UV chroma samples from two 16-pixel rows and stores them directly.
#warnings("-alert_experimental")
#inline
fn simd_store_uv_8(
  r0 : V128,
  g0 : V128,
  b0 : V128,
  r1 : V128,
  g1 : V128,
  b1 : V128,
  u_plane : FixedArray[Byte],
  v_plane : FixedArray[Byte],
  uv_off : Int32,
  cu_r : V128,
  cu_g : V128,
  c28800 : V128,
  cv_g : V128,
  cv_b : V128,
  cuv_bias : V128,
) -> Unit {
  let r4 = @simd.i16x8_add(
    @simd.i16x8_extadd_pairwise_i8x16_u(r0),
    @simd.i16x8_extadd_pairwise_i8x16_u(r1),
  )
  let g4 = @simd.i16x8_add(
    @simd.i16x8_extadd_pairwise_i8x16_u(g0),
    @simd.i16x8_extadd_pairwise_i8x16_u(g1),
  )
  let b4 = @simd.i16x8_add(
    @simd.i16x8_extadd_pairwise_i8x16_u(b0),
    @simd.i16x8_extadd_pairwise_i8x16_u(b1),
  )
  let u_lo = @simd.i32x4_shr_s(
    @simd.i32x4_add(
      @simd.i32x4_add(
        @simd.i32x4_extmul_low_i16x8_s(r4, cu_r),
        @simd.i32x4_extmul_low_i16x8_s(g4, cu_g),
      ),
      @simd.i32x4_add(@simd.i32x4_extmul_low_i16x8_s(b4, c28800), cuv_bias),
    ),
    18,
  )
  let u_hi = @simd.i32x4_shr_s(
    @simd.i32x4_add(
      @simd.i32x4_add(
        @simd.i32x4_extmul_high_i16x8_s(r4, cu_r),
        @simd.i32x4_extmul_high_i16x8_s(g4, cu_g),
      ),
      @simd.i32x4_add(@simd.i32x4_extmul_high_i16x8_s(b4, c28800), cuv_bias),
    ),
    18,
  )
  let v_lo = @simd.i32x4_shr_s(
    @simd.i32x4_add(
      @simd.i32x4_extmul_low_i16x8_s(r4, c28800),
      @simd.i32x4_add(
        @simd.i32x4_add(
          @simd.i32x4_extmul_low_i16x8_s(g4, cv_g),
          @simd.i32x4_extmul_low_i16x8_s(b4, cv_b),
        ),
        cuv_bias,
      ),
    ),
    18,
  )
  let v_hi = @simd.i32x4_shr_s(
    @simd.i32x4_add(
      @simd.i32x4_extmul_high_i16x8_s(r4, c28800),
      @simd.i32x4_add(
        @simd.i32x4_add(
          @simd.i32x4_extmul_high_i16x8_s(g4, cv_g),
          @simd.i32x4_extmul_high_i16x8_s(b4, cv_b),
        ),
        cuv_bias,
      ),
    ),
    18,
  )
  let u16 = @simd.i16x8_narrow_i32x4_s(u_lo, u_hi)
  let v16 = @simd.i16x8_narrow_i32x4_s(v_lo, v_hi)
  let uv_vec = @simd.i8x16_narrow_i16x8_u(u16, v16)
  @simd.v128_store64_lane(u_plane, uv_off, uv_vec, 0)
  @simd.v128_store64_lane(v_plane, uv_off, uv_vec, 1)
}

///|
#warnings("-alert_experimental")
let zero_v128 : V128 = @simd.i32x4_const(0U, 0U, 0U, 0U)

///|
/// Converts RGB8/RGBA8 input into MB-padded YUV420 planes using V128 SIMD.
#warnings("-alert_experimental")
pub fn rgb_or_rgba_to_yuv420_impl(
  src : FixedArray[Byte],
  src_stride : Int32,
  is_rgba : Bool,
  w : Int32,
  h : Int32,
  y_plane : FixedArray[Byte],
  y_stride : Int32,
  u_plane : FixedArray[Byte],
  v_plane : FixedArray[Byte],
  uv_stride : Int32,
) -> Unit {
  let cy_r = @simd.i16x8_splat((16839 : UInt16))
  let cy_g = @simd.i16x8_splat((33059 : UInt16))
  let cy_b = @simd.i16x8_splat((6420 : UInt16))
  let cy_bias = @simd.i32x4_splat((16U << 16) + (1U << 15))
  let cu_r = @simd.i16x8_splat((55817 : UInt16))
  let cu_g = @simd.i16x8_splat((46455 : UInt16))
  let c28800 = @simd.i16x8_splat((28800 : UInt16))
  let cv_g = @simd.i16x8_splat((41420 : UInt16))
  let cv_b = @simd.i16x8_splat((60852 : UInt16))
  let cuv_bias = @simd.i32x4_splat((128U << 18) + (1U << 17))

  let pair_rows = h / 2
  let src_row2 = src_stride * 2
  let y_row2 = y_stride * 2
  let mut row_pair = 0
  let mut row_off0 = 0
  let mut row_off1 = src_stride
  let mut y_off0 = 0
  let mut y_off1 = y_stride
  let mut uv_off = 0

  if is_rgba {
    while row_pair < pair_rows {
      let mut x = 0
      let mut off0 = row_off0
      let mut off1 = row_off1
      let mut uv_x = uv_off
      while x + 16 <= w {
        let p00 = @simd.v128_load(src, off0)
        let p01 = @simd.v128_load(src, off0 + 16)
        let p02 = @simd.v128_load(src, off0 + 32)
        let p03 = @simd.v128_load(src, off0 + 48)
        let rg00 = @simd.i8x16_shuffle(
          p00, p01, 0, 4, 8, 12, 16, 20, 24, 28, 1, 5, 9, 13, 17, 21, 25, 29,
        )
        let rg01 = @simd.i8x16_shuffle(
          p02, p03, 0, 4, 8, 12, 16, 20, 24, 28, 1, 5, 9, 13, 17, 21, 25, 29,
        )
        let b00 = @simd.i8x16_shuffle(
          p00, p01, 2, 6, 10, 14, 18, 22, 26, 30, 3, 7, 11, 15, 19, 23, 27, 31,
        )
        let b01 = @simd.i8x16_shuffle(
          p02, p03, 2, 6, 10, 14, 18, 22, 26, 30, 3, 7, 11, 15, 19, 23, 27, 31,
        )
        let r0 = @simd.i8x16_shuffle(
          rg00, rg01, 0, 1, 2, 3, 4, 5, 6, 7, 16, 17, 18, 19, 20, 21, 22, 23,
        )
        let g0 = @simd.i8x16_shuffle(
          rg00, rg01, 8, 9, 10, 11, 12, 13, 14, 15, 24, 25, 26, 27, 28, 29, 30, 31,
        )
        let b0 = @simd.i8x16_shuffle(
          b00, b01, 0, 1, 2, 3, 4, 5, 6, 7, 16, 17, 18, 19, 20, 21, 22, 23,
        )

        let p10 = @simd.v128_load(src, off1)
        let p11 = @simd.v128_load(src, off1 + 16)
        let p12 = @simd.v128_load(src, off1 + 32)
        let p13 = @simd.v128_load(src, off1 + 48)
        let rg10 = @simd.i8x16_shuffle(
          p10, p11, 0, 4, 8, 12, 16, 20, 24, 28, 1, 5, 9, 13, 17, 21, 25, 29,
        )
        let rg11 = @simd.i8x16_shuffle(
          p12, p13, 0, 4, 8, 12, 16, 20, 24, 28, 1, 5, 9, 13, 17, 21, 25, 29,
        )
        let b10 = @simd.i8x16_shuffle(
          p10, p11, 2, 6, 10, 14, 18, 22, 26, 30, 3, 7, 11, 15, 19, 23, 27, 31,
        )
        let b11 = @simd.i8x16_shuffle(
          p12, p13, 2, 6, 10, 14, 18, 22, 26, 30, 3, 7, 11, 15, 19, 23, 27, 31,
        )
        let r1 = @simd.i8x16_shuffle(
          rg10, rg11, 0, 1, 2, 3, 4, 5, 6, 7, 16, 17, 18, 19, 20, 21, 22, 23,
        )
        let g1 = @simd.i8x16_shuffle(
          rg10, rg11, 8, 9, 10, 11, 12, 13, 14, 15, 24, 25, 26, 27, 28, 29, 30, 31,
        )
        let b1 = @simd.i8x16_shuffle(
          b10, b11, 0, 1, 2, 3, 4, 5, 6, 7, 16, 17, 18, 19, 20, 21, 22, 23,
        )

        @simd.v128_store(
          y_plane,
          y_off0 + x,
          simd_y_16(r0, g0, b0, cy_r, cy_g, cy_b, cy_bias),
        )
        @simd.v128_store(
          y_plane,
          y_off1 + x,
          simd_y_16(r1, g1, b1, cy_r, cy_g, cy_b, cy_bias),
        )
        simd_store_uv_8(
          r0, g0, b0, r1, g1, b1, u_plane, v_plane, uv_x, cu_r, cu_g, c28800, cv_g,
          cv_b, cuv_bias,
        )
        off0 += 64
        off1 += 64
        uv_x += 8
        x += 16
      }
      @portable.rgb_to_yuv420_pair_tail(
        src, row_off0, row_off1, 4, x, w, y_plane, y_off0, y_off1, u_plane, v_plane,
        uv_off,
      )
      row_off0 += src_row2
      row_off1 += src_row2
      y_off0 += y_row2
      y_off1 += y_row2
      uv_off += uv_stride
      row_pair += 1
    }
  } else {
    while row_pair < pair_rows {
      let mut x = 0
      let mut off0 = row_off0
      let mut off1 = row_off1
      let mut uv_x = uv_off
      while x + 16 <= w {
        let v00 = @simd.v128_load(src, off0)
        let v01 = @simd.v128_load(src, off0 + 16)
        let v02 = @simd.v128_load(src, off0 + 32)
        let r01_0 = @simd.i8x16_shuffle(
          v00, v01, 0, 3, 6, 9, 12, 15, 18, 21, 24, 27, 30, 0, 0, 0, 0, 0,
        )
        let r0 = @simd.i8x16_shuffle(
          r01_0, v02, 0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 17, 20, 23, 26, 29,
        )
        let g01_0 = @simd.i8x16_shuffle(
          v00, v01, 1, 4, 7, 10, 13, 16, 19, 22, 25, 28, 31, 0, 0, 0, 0, 0,
        )
        let g0 = @simd.i8x16_shuffle(
          g01_0, v02, 0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 18, 21, 24, 27, 30,
        )
        let b01_0 = @simd.i8x16_shuffle(
          v00, v01, 2, 5, 8, 11, 14, 17, 20, 23, 26, 29, 0, 0, 0, 0, 0, 0,
        )
        let b0 = @simd.i8x16_shuffle(
          b01_0, v02, 0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 16, 19, 22, 25, 28, 31,
        )

        let v10 = @simd.v128_load(src, off1)
        let v11 = @simd.v128_load(src, off1 + 16)
        let v12 = @simd.v128_load(src, off1 + 32)
        let r01_1 = @simd.i8x16_shuffle(
          v10, v11, 0, 3, 6, 9, 12, 15, 18, 21, 24, 27, 30, 0, 0, 0, 0, 0,
        )
        let r1 = @simd.i8x16_shuffle(
          r01_1, v12, 0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 17, 20, 23, 26, 29,
        )
        let g01_1 = @simd.i8x16_shuffle(
          v10, v11, 1, 4, 7, 10, 13, 16, 19, 22, 25, 28, 31, 0, 0, 0, 0, 0,
        )
        let g1 = @simd.i8x16_shuffle(
          g01_1, v12, 0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 18, 21, 24, 27, 30,
        )
        let b01_1 = @simd.i8x16_shuffle(
          v10, v11, 2, 5, 8, 11, 14, 17, 20, 23, 26, 29, 0, 0, 0, 0, 0, 0,
        )
        let b1 = @simd.i8x16_shuffle(
          b01_1, v12, 0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 16, 19, 22, 25, 28, 31,
        )

        @simd.v128_store(
          y_plane,
          y_off0 + x,
          simd_y_16(r0, g0, b0, cy_r, cy_g, cy_b, cy_bias),
        )
        @simd.v128_store(
          y_plane,
          y_off1 + x,
          simd_y_16(r1, g1, b1, cy_r, cy_g, cy_b, cy_bias),
        )
        simd_store_uv_8(
          r0, g0, b0, r1, g1, b1, u_plane, v_plane, uv_x, cu_r, cu_g, c28800, cv_g,
          cv_b, cuv_bias,
        )
        off0 += 48
        off1 += 48
        uv_x += 8
        x += 16
      }
      @portable.rgb_to_yuv420_pair_tail(
        src, row_off0, row_off1, 3, x, w, y_plane, y_off0, y_off1, u_plane, v_plane,
        uv_off,
      )
      row_off0 += src_row2
      row_off1 += src_row2
      y_off0 += y_row2
      y_off1 += y_row2
      uv_off += uv_stride
      row_pair += 1
    }
  }

  @portable.rgb_to_yuv420_tail_rows(
    src, src_stride, is_rgba, w, h, pair_rows, y_plane, y_stride, u_plane, v_plane,
    uv_stride,
  )
}

///|
/// Converts 8 YUV pixels (`y16`/`u16`/`v16` as unsigned `i16x8`) to RGB/RGBA using exact V128 SIMD.
#warnings("-alert_experimental")
#inline
fn simd_yuv16_to_rgb8(
  y16 : V128,
  u16 : V128,
  v16 : V128,
  dst : FixedArray[Byte],
  off : Int32,
  is_rgba : Bool,
  c14234 : V128,
  c8708 : V128,
  c17685 : V128,
  c255 : V128,
  c_y : V128,
  c_rv : V128,
  c_gu : V128,
  c_gv : V128,
  c_bu : V128,
) -> Unit {
  let y0_lo = @simd.i32x4_shr_u(@simd.i32x4_extmul_low_i16x8_u(y16, c_y), 8)
  let y0_hi = @simd.i32x4_shr_u(@simd.i32x4_extmul_high_i16x8_u(y16, c_y), 8)
  let rv_lo = @simd.i32x4_shr_u(@simd.i32x4_extmul_low_i16x8_u(v16, c_rv), 8)
  let rv_hi = @simd.i32x4_shr_u(@simd.i32x4_extmul_high_i16x8_u(v16, c_rv), 8)
  let gu_lo = @simd.i32x4_shr_u(@simd.i32x4_extmul_low_i16x8_u(u16, c_gu), 8)
  let gu_hi = @simd.i32x4_shr_u(@simd.i32x4_extmul_high_i16x8_u(u16, c_gu), 8)
  let gv_lo = @simd.i32x4_shr_u(@simd.i32x4_extmul_low_i16x8_u(v16, c_gv), 8)
  let gv_hi = @simd.i32x4_shr_u(@simd.i32x4_extmul_high_i16x8_u(v16, c_gv), 8)
  let bu_lo = @simd.i32x4_shr_u(@simd.i32x4_extmul_low_i16x8_u(u16, c_bu), 8)
  let bu_hi = @simd.i32x4_shr_u(@simd.i32x4_extmul_high_i16x8_u(u16, c_bu), 8)

  let r16 = @simd.i16x8_narrow_i32x4_s(
    @simd.i32x4_shr_s(@simd.i32x4_sub(@simd.i32x4_add(y0_lo, rv_lo), c14234), 6),
    @simd.i32x4_shr_s(@simd.i32x4_sub(@simd.i32x4_add(y0_hi, rv_hi), c14234), 6),
  )
  let g16 = @simd.i16x8_narrow_i32x4_s(
    @simd.i32x4_shr_s(
      @simd.i32x4_add(
        @simd.i32x4_sub(@simd.i32x4_sub(y0_lo, gu_lo), gv_lo),
        c8708,
      ),
      6,
    ),
    @simd.i32x4_shr_s(
      @simd.i32x4_add(
        @simd.i32x4_sub(@simd.i32x4_sub(y0_hi, gu_hi), gv_hi),
        c8708,
      ),
      6,
    ),
  )
  let b16 = @simd.i16x8_narrow_i32x4_s(
    @simd.i32x4_shr_s(@simd.i32x4_sub(@simd.i32x4_add(y0_lo, bu_lo), c17685), 6),
    @simd.i32x4_shr_s(@simd.i32x4_sub(@simd.i32x4_add(y0_hi, bu_hi), c17685), 6),
  )

  let rg8 = @simd.i8x16_narrow_i16x8_u(r16, g16)
  let rg = @simd.i8x16_shuffle(
    rg8, rg8, 0, 8, 1, 9, 2, 10, 3, 11, 4, 12, 5, 13, 6, 14, 7, 15,
  )
  if is_rgba {
    let ba8 = @simd.i8x16_narrow_i16x8_u(b16, c255)
    let ba = @simd.i8x16_shuffle(
      ba8, ba8, 0, 8, 1, 9, 2, 10, 3, 11, 4, 12, 5, 13, 6, 14, 7, 15,
    )
    let out0 = @simd.i8x16_shuffle(
      rg, ba, 0, 1, 16, 17, 2, 3, 18, 19, 4, 5, 20, 21, 6, 7, 22, 23,
    )
    let out1 = @simd.i8x16_shuffle(
      rg, ba, 8, 9, 24, 25, 10, 11, 26, 27, 12, 13, 28, 29, 14, 15, 30, 31,
    )
    @simd.v128_store(dst, off, out0)
    @simd.v128_store(dst, off + 16, out1)
  } else {
    let b8 = @simd.i8x16_narrow_i16x8_u(b16, zero_v128)
    let out0 = @simd.i8x16_shuffle(
      rg, b8, 0, 1, 16, 2, 3, 17, 4, 5, 18, 6, 7, 19, 8, 9, 20, 10,
    )
    @simd.v128_store(dst, off, out0)
    let rem = @simd.i8x16_shuffle(
      rg, b8, 11, 21, 12, 13, 22, 14, 15, 23, 0, 0, 0, 0, 0, 0, 0, 0,
    )
    @simd.v128_store64_lane(dst, off + 16, rem, 0)
  }
}

///|
#warnings("-alert_experimental")
#inline
fn simd_fancy_chroma_8(
  buf : FixedArray[Byte],
  off_main : Int32,
  off_other : Int32,
  c3 : V128,
  c8 : V128,
) -> V128 {
  let um_a = @simd.i16x8_extend_low_i8x16_u(
    @simd.v128_load32_zero(buf, off_main),
  )
  let um_b = @simd.i16x8_extend_low_i8x16_u(
    @simd.v128_load32_zero(buf, off_main + 1),
  )
  let uo_a = @simd.i16x8_extend_low_i8x16_u(
    @simd.v128_load32_zero(buf, off_other),
  )
  let uo_b = @simd.i16x8_extend_low_i8x16_u(
    @simd.v128_load32_zero(buf, off_other + 1),
  )
  let sum_a = @simd.i16x8_add(@simd.i16x8_mul(um_a, c3), uo_a)
  let sum_b = @simd.i16x8_add(@simd.i16x8_mul(um_b, c3), uo_b)
  let even16 = @simd.i16x8_shr_u(
    @simd.i16x8_add(@simd.i16x8_add(@simd.i16x8_mul(sum_a, c3), sum_b), c8),
    4,
  )
  let odd16 = @simd.i16x8_shr_u(
    @simd.i16x8_add(@simd.i16x8_add(@simd.i16x8_mul(sum_b, c3), sum_a), c8),
    4,
  )
  @simd.i8x16_shuffle(
    even16, odd16, 0, 1, 16, 17, 2, 3, 18, 19, 4, 5, 20, 21, 6, 7, 22, 23,
  )
}

///|
#warnings("-alert_experimental")
#inline
fn simd_fancy_chroma_16(
  buf : FixedArray[Byte],
  off_main : Int32,
  off_other : Int32,
  c3 : V128,
  c8 : V128,
) -> V128 {
  let um_a = @simd.v128_load8x8_u(buf, off_main)
  let um_b = @simd.v128_load8x8_u(buf, off_main + 1)
  let uo_a = @simd.v128_load8x8_u(buf, off_other)
  let uo_b = @simd.v128_load8x8_u(buf, off_other + 1)
  let sum_a = @simd.i16x8_add(@simd.i16x8_mul(um_a, c3), uo_a)
  let sum_b = @simd.i16x8_add(@simd.i16x8_mul(um_b, c3), uo_b)
  let even16 = @simd.i16x8_shr_u(
    @simd.i16x8_add(@simd.i16x8_add(@simd.i16x8_mul(sum_a, c3), sum_b), c8),
    4,
  )
  let odd16 = @simd.i16x8_shr_u(
    @simd.i16x8_add(@simd.i16x8_add(@simd.i16x8_mul(sum_b, c3), sum_a), c8),
    4,
  )
  let e8 = @simd.i8x16_narrow_i16x8_u(even16, zero_v128)
  let o8 = @simd.i8x16_narrow_i16x8_u(odd16, zero_v128)
  @simd.i8x16_shuffle(
    e8, o8, 0, 16, 1, 17, 2, 18, 3, 19, 4, 20, 5, 21, 6, 22, 7, 23,
  )
}

///|
#warnings("-alert_experimental")
#inline
fn yuv420_fancy_row_impl(
  y_buf : FixedArray[Byte],
  y_off : Int32,
  u_buf : FixedArray[Byte],
  u_off_main : Int32,
  u_off_other : Int32,
  v_buf : FixedArray[Byte],
  v_off_main : Int32,
  v_off_other : Int32,
  dst : FixedArray[Byte],
  dst_off : Int32,
  w : Int32,
  is_rgba : Bool,
) -> Unit {
  let bpp = if is_rgba { 4 } else { 3 }
  let step8 = bpp * 8
  let step16 = bpp * 16
  let uv_w = (w + 1) >> 1
  @portable.yuv420_fancy_edge_px(
    y_buf, y_off, u_buf, u_off_main, u_off_other, v_buf, v_off_main, v_off_other,
    0, dst, dst_off, is_rgba,
  )
  let mut x = 1
  let mut cx = 0
  let mut out_off = dst_off + bpp
  if x + 8 <= w - 1 {
    let c3 = @simd.i16x8_splat((3 : UInt16))
    let c8 = @simd.i16x8_splat((8 : UInt16))
    let c14234 = @simd.i32x4_splat(14234U)
    let c8708 = @simd.i32x4_splat(8708U)
    let c17685 = @simd.i32x4_splat(17685U)
    let c255 = @simd.i16x8_splat((255 : UInt16))
    let c_y = @simd.i16x8_splat((19077 : UInt16))
    let c_rv = @simd.i16x8_splat((26149 : UInt16))
    let c_gu = @simd.i16x8_splat((6419 : UInt16))
    let c_gv = @simd.i16x8_splat((13320 : UInt16))
    let c_bu = @simd.i16x8_splat((33050 : UInt16))
    while x + 16 <= w - 1 {
      let y_vec = @simd.v128_load(y_buf, y_off + x)
      let u_vec = simd_fancy_chroma_16(
        u_buf,
        u_off_main + cx,
        u_off_other + cx,
        c3,
        c8,
      )
      let v_vec = simd_fancy_chroma_16(
        v_buf,
        v_off_main + cx,
        v_off_other + cx,
        c3,
        c8,
      )
      simd_yuv16_to_rgb8(
        @simd.i16x8_extend_low_i8x16_u(y_vec),
        @simd.i16x8_extend_low_i8x16_u(u_vec),
        @simd.i16x8_extend_low_i8x16_u(v_vec),
        dst,
        out_off,
        is_rgba,
        c14234,
        c8708,
        c17685,
        c255,
        c_y,
        c_rv,
        c_gu,
        c_gv,
        c_bu,
      )
      simd_yuv16_to_rgb8(
        @simd.i16x8_extend_high_i8x16_u(y_vec),
        @simd.i16x8_extend_high_i8x16_u(u_vec),
        @simd.i16x8_extend_high_i8x16_u(v_vec),
        dst,
        out_off + step8,
        is_rgba,
        c14234,
        c8708,
        c17685,
        c255,
        c_y,
        c_rv,
        c_gu,
        c_gv,
        c_bu,
      )
      cx += 8
      out_off += step16
      x += 16
    }
    while x + 8 <= w - 1 {
      let y16 = @simd.v128_load8x8_u(y_buf, y_off + x)
      let u16 = simd_fancy_chroma_8(
        u_buf,
        u_off_main + cx,
        u_off_other + cx,
        c3,
        c8,
      )
      let v16 = simd_fancy_chroma_8(
        v_buf,
        v_off_main + cx,
        v_off_other + cx,
        c3,
        c8,
      )
      simd_yuv16_to_rgb8(
        y16, u16, v16, dst, out_off, is_rgba, c14234, c8708, c17685, c255, c_y, c_rv,
        c_gu, c_gv, c_bu,
      )
      cx += 4
      out_off += step8
      x += 8
    }
  }
  @portable.yuv420_fancy_row_tail(
    y_buf, y_off, u_buf, u_off_main, u_off_other, v_buf, v_off_main, v_off_other,
    dst, dst_off, x, w, bpp, uv_w, is_rgba,
  )
}

///|
/// Fancy bilinear chroma upsampled YUV420 row conversion matching `libwebp` `WebPUpsampleLinePair`.
pub fn yuv420_fancy_row_impl_dispatch(
  y_buf : FixedArray[Byte],
  y_off : Int32,
  u_buf : FixedArray[Byte],
  u_off_main : Int32,
  u_off_other : Int32,
  v_buf : FixedArray[Byte],
  v_off_main : Int32,
  v_off_other : Int32,
  dst : FixedArray[Byte],
  dst_off : Int32,
  w : Int32,
  is_rgba : Bool,
) -> Unit {
  if w <= 0 {
    return
  }
  if is_rgba {
    yuv420_fancy_row_impl(
      y_buf, y_off, u_buf, u_off_main, u_off_other, v_buf, v_off_main, v_off_other,
      dst, dst_off, w, true,
    )
  } else {
    yuv420_fancy_row_impl(
      y_buf, y_off, u_buf, u_off_main, u_off_other, v_buf, v_off_main, v_off_other,
      dst, dst_off, w, false,
    )
  }
}

///|
/// Wasm V128 SIMD full-frame YUV420 to RGB/RGBA conversion.
pub fn yuv420_to_rgb_full_impl(
  y_plane : FixedArray[Byte],
  y_stride : Int32,
  u_plane : FixedArray[Byte],
  v_plane : FixedArray[Byte],
  uv_stride : Int32,
  dst : FixedArray[Byte],
  dst_stride : Int32,
  w : Int32,
  h : Int32,
  is_rgba : Bool,
) -> Unit {
  @portable.yuv420_to_rgb_full(
    y_plane, y_stride, u_plane, v_plane, uv_stride, dst, dst_stride, w, h, is_rgba,
    yuv420_fancy_row_impl_dispatch,
  )
}
