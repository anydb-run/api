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
#warnings("-alert_experimental")
#inline
fn vp8l_average2_v128(a : V128, b : V128) -> V128 {
  @simd.i8x16_add(
    @simd.i8x16_shr_u(@simd.v128_xor(a, b), 1),
    @simd.v128_and_(a, b),
  )
}

///|
#warnings("-alert_experimental")
#inline
fn vp8l_pred11_sel_mask_v128(left : V128, top : V128, tl : V128) -> V128 {
  let diff_t = @simd.v128_or_(
    @simd.i8x16_sub_sat_u(top, tl),
    @simd.i8x16_sub_sat_u(tl, top),
  )
  let diff_l = @simd.v128_or_(
    @simd.i8x16_sub_sat_u(left, tl),
    @simd.i8x16_sub_sat_u(tl, left),
  )
  let sum_t = @simd.i32x4_extadd_pairwise_i16x8_u(
    @simd.i16x8_extadd_pairwise_i8x16_u(diff_t),
  )
  let sum_l = @simd.i32x4_extadd_pairwise_i16x8_u(
    @simd.i16x8_extadd_pairwise_i8x16_u(diff_l),
  )
  @simd.i32x4_lt_s(sum_t, sum_l)
}

///|
#warnings("-alert_experimental")
#inline
fn vp8l_pred12_v128(left : V128, top : V128, tl : V128) -> V128 {
  let l_lo = @simd.i16x8_extend_low_i8x16_u(left)
  let l_hi = @simd.i16x8_extend_high_i8x16_u(left)
  let t_lo = @simd.i16x8_extend_low_i8x16_u(top)
  let t_hi = @simd.i16x8_extend_high_i8x16_u(top)
  let tl_lo = @simd.i16x8_extend_low_i8x16_u(tl)
  let tl_hi = @simd.i16x8_extend_high_i8x16_u(tl)
  @simd.i8x16_narrow_i16x8_u(
    @simd.i16x8_sub(@simd.i16x8_add(l_lo, t_lo), tl_lo),
    @simd.i16x8_sub(@simd.i16x8_add(l_hi, t_hi), tl_hi),
  )
}

///|
#warnings("-alert_experimental")
#inline
fn vp8l_sad4_v128(cur : V128, pred : V128) -> V128 {
  let diff = @simd.i8x16_sub(cur, pred)
  let p16 = @simd.i16x8_extadd_pairwise_i8x16_u(@simd.i8x16_abs(diff))
  @simd.i32x4_extadd_pairwise_i16x8_u(p16)
}

///|
#warnings("-alert_experimental")
#inline
fn vp8l_hsum_i32x4(v : V128) -> Int32 {
  @simd.i32x4_extract_lane(v, 0).reinterpret_as_int() +
  @simd.i32x4_extract_lane(v, 1).reinterpret_as_int() +
  @simd.i32x4_extract_lane(v, 2).reinterpret_as_int() +
  @simd.i32x4_extract_lane(v, 3).reinterpret_as_int()
}

///|
/// V128 SIMD inverse VP8L subtract-green across a span of ARGB pixels.
#warnings("-alert_experimental")
pub fn vp8l_apply_subtract_green_span(
  pixels : FixedArray[UInt32],
  total : Int32,
) -> Unit {
  let rb_mask = @simd.i32x4_splat(0x00ff_00ffU)
  let mut i = 0
  while i + 4 <= total {
    let v = v128_load_u32x4(pixels, i)
    let g = @simd.i8x16_shuffle(
      v, v, 1, 1, 1, 1, 5, 5, 5, 5, 9, 9, 9, 9, 13, 13, 13, 13,
    )
    let g_rb = @simd.v128_and_(g, rb_mask)
    v128_store_u32x4(pixels, i, @simd.i8x16_add(v, g_rb))
    i += 4
  }
  while i < total {
    let argb = pixels.unsafe_get(i)
    let g = (argb >> 8) & 0xffU
    let r = (((argb >> 16) & 0xffU) + g) & 0xffU
    let b = ((argb & 0xffU) + g) & 0xffU
    pixels.unsafe_set(i, (argb & 0xff00_ff00U) | (r << 16) | b)
    i += 1
  }
}

///|
/// V128 SIMD forward VP8L subtract-green across a span of ARGB pixels.
#warnings("-alert_experimental")
pub fn vp8l_apply_subtract_green_fwd_span(
  pixels : FixedArray[UInt32],
  total : Int32,
) -> Unit {
  let rb_mask = @simd.i32x4_splat(0x00ff_00ffU)
  let mut i = 0
  while i + 4 <= total {
    let v = v128_load_u32x4(pixels, i)
    let g = @simd.i8x16_shuffle(
      v, v, 1, 1, 1, 1, 5, 5, 5, 5, 9, 9, 9, 9, 13, 13, 13, 13,
    )
    let g_rb = @simd.v128_and_(g, rb_mask)
    v128_store_u32x4(pixels, i, @simd.i8x16_sub(v, g_rb))
    i += 4
  }
  while i < total {
    let argb = pixels.unsafe_get(i)
    let g = (argb >> 8) & 0xffU
    let r = (((argb >> 16) & 0xffU) - g) & 0xffU
    let b = ((argb & 0xffU) - g) & 0xffU
    pixels.unsafe_set(i, (argb & 0xff00_ff00U) | (r << 16) | b)
    i += 1
  }
}

///|
#warnings("-alert_experimental")
fn vp8l_pred_mode0_span(
  pixels : FixedArray[UInt32],
  row_off : Int32,
  x_start : Int32,
  block_end : Int32,
) -> Unit {
  let alpha_ff = @simd.i32x4_splat(0xff00_0000U)
  let mut x = x_start
  while x + 4 <= block_end {
    let off = row_off + x
    let v = v128_load_u32x4(pixels, off)
    v128_store_u32x4(pixels, off, @simd.i8x16_add(v, alpha_ff))
    x += 4
  }
  while x < block_end {
    let off = row_off + x
    pixels.unsafe_set(off, pixels.unsafe_get(off) + 0xff00_0000U)
    x += 1
  }
}

///|
#warnings("-alert_experimental")
fn vp8l_pred_mode2_span(
  pixels : FixedArray[UInt32],
  row_off : Int32,
  prev_off : Int32,
  x_start : Int32,
  block_end : Int32,
) -> Unit {
  let mut x = x_start
  while x + 4 <= block_end {
    let ro = row_off + x
    let po = prev_off + x
    let cur = v128_load_u32x4(pixels, ro)
    let top = v128_load_u32x4(pixels, po)
    v128_store_u32x4(pixels, ro, @simd.i8x16_add(cur, top))
    x += 4
  }
  while x < block_end {
    let ro = row_off + x
    let cur = @core.vp8l_add_pixels(
      pixels.unsafe_get(ro),
      pixels.unsafe_get(prev_off + x),
    )
    pixels.unsafe_set(ro, cur)
    x += 1
  }
}

///|
/// V128 Hillis-Steele byte-wise prefix sum for VP8L predictor mode 1 (Left).
#warnings("-alert_experimental")
fn vp8l_pred_mode1_span(
  pixels : FixedArray[UInt32],
  row_off : Int32,
  x_start : Int32,
  block_end : Int32,
  init_left : UInt32,
) -> Unit {
  let mut left = init_left
  let mut x = x_start
  while x + 4 <= block_end {
    let off = row_off + x
    let v = v128_load_u32x4(pixels, off)
    let sh1 = @simd.i8x16_shuffle(
      zero_v128, v, 0, 0, 0, 0, 16, 17, 18, 19, 20, 21, 22, 23, 24, 25, 26, 27,
    )
    let s1 = @simd.i8x16_add(v, sh1)
    let sh2 = @simd.i8x16_shuffle(
      zero_v128, s1, 0, 0, 0, 0, 0, 0, 0, 0, 16, 17, 18, 19, 20, 21, 22, 23,
    )
    let s2 = @simd.i8x16_add(s1, sh2)
    let out = @simd.i8x16_add(s2, @simd.i32x4_splat(left))
    v128_store_u32x4(pixels, off, out)
    left = @simd.i32x4_extract_lane(out, 3)
    x += 4
  }
  while x < block_end {
    let off = row_off + x
    let cur = @core.vp8l_add_pixels(pixels.unsafe_get(off), left)
    pixels.unsafe_set(off, cur)
    left = cur
    x += 1
  }
}

///|
/// V128 span kernel for VP8L predictor mode 3 (Top-Right).
#warnings("-alert_experimental")
fn vp8l_pred_mode3_span(
  pixels : FixedArray[UInt32],
  row_off : Int32,
  prev_off : Int32,
  x_start : Int32,
  block_end : Int32,
  width : Int32,
) -> Unit {
  let vec_end = if block_end == width { width - 1 } else { block_end }
  let mut x = x_start
  while x + 4 <= vec_end {
    let ro = row_off + x
    let po = prev_off + x + 1
    let cur = v128_load_u32x4(pixels, ro)
    let tr = v128_load_u32x4(pixels, po)
    v128_store_u32x4(pixels, ro, @simd.i8x16_add(cur, tr))
    x += 4
  }
  while x < block_end {
    let ro = row_off + x
    let tr = if x + 1 < width {
      pixels.unsafe_get(prev_off + x + 1)
    } else {
      pixels.unsafe_get(row_off)
    }
    pixels.unsafe_set(ro, @core.vp8l_add_pixels(pixels.unsafe_get(ro), tr))
    x += 1
  }
}

///|
/// V128 span kernel for VP8L predictor mode 4 (Top-Left).
#warnings("-alert_experimental")
fn vp8l_pred_mode4_span(
  pixels : FixedArray[UInt32],
  row_off : Int32,
  prev_off : Int32,
  x_start : Int32,
  block_end : Int32,
) -> Unit {
  let mut x = x_start
  while x + 4 <= block_end {
    let ro = row_off + x
    let po = prev_off + x - 1
    let cur = v128_load_u32x4(pixels, ro)
    let tl = v128_load_u32x4(pixels, po)
    v128_store_u32x4(pixels, ro, @simd.i8x16_add(cur, tl))
    x += 4
  }
  while x < block_end {
    let ro = row_off + x
    pixels.unsafe_set(
      ro,
      @core.vp8l_add_pixels(
        pixels.unsafe_get(ro),
        pixels.unsafe_get(prev_off + x - 1),
      ),
    )
    x += 1
  }
}

///|
/// V128 SIMD VP8L spatial predictor mode bit-cost estimation over a tile.
#warnings("-alert_experimental")
pub fn vp8l_eval_pred_tile_costs(
  src : FixedArray[UInt32],
  width : Int32,
  ys : Int32,
  y1 : Int32,
  xs : Int32,
  x1 : Int32,
  step : Int32,
  effort : Int32,
  costs : FixedArray[Int32],
) -> Unit {
  if ys >= y1 || xs >= x1 {
    for i = 0; i < 6; i = i + 1 {
      costs.unsafe_set(i, 0)
    }
    return
  }
  let alpha_ff = @simd.i32x4_splat(0xff00_0000U)
  let mut acc0 = zero_v128
  let mut acc1 = zero_v128
  let mut acc2 = zero_v128
  let mut acc7 = zero_v128
  let mut acc11 = zero_v128
  let mut acc12 = zero_v128
  let mut c0 = 0
  let mut c1 = 0
  let mut c2 = 0
  let mut c7 = 0
  let mut c11 = 0
  let mut c12 = 0
  let limit4 = x1 - 3 * step
  let step4 = step * 4
  let mut y = ys
  while y < y1 {
    let row = y * width
    let prev = (y - 1) * width
    let mut x = xs
    let mut left_v = @simd.i32x4_const(0U, 0U, 0U, src.unsafe_get(row + x - 1))
    let mut tl_v = @simd.i32x4_const(0U, 0U, 0U, src.unsafe_get(prev + x - 1))
    while x < limit4 {
      let cur = if step == 1 {
        v128_load_u32x4(src, row + x)
      } else {
        @simd.i32x4_const(
          src.unsafe_get(row + x),
          src.unsafe_get(row + x + 2),
          src.unsafe_get(row + x + 4),
          src.unsafe_get(row + x + 6),
        )
      }
      let top = if step == 1 {
        v128_load_u32x4(src, prev + x)
      } else {
        @simd.i32x4_const(
          src.unsafe_get(prev + x),
          src.unsafe_get(prev + x + 2),
          src.unsafe_get(prev + x + 4),
          src.unsafe_get(prev + x + 6),
        )
      }
      let left = if step == 1 {
        let l = @simd.i8x16_shuffle(
          left_v, cur, 12, 13, 14, 15, 16, 17, 18, 19, 20, 21, 22, 23, 24, 25, 26,
          27,
        )
        left_v = cur
        l
      } else {
        @simd.i32x4_const(
          src.unsafe_get(row + x - 1),
          src.unsafe_get(row + x + 1),
          src.unsafe_get(row + x + 3),
          src.unsafe_get(row + x + 5),
        )
      }
      let tl = if step == 1 {
        let t = @simd.i8x16_shuffle(
          tl_v, top, 12, 13, 14, 15, 16, 17, 18, 19, 20, 21, 22, 23, 24, 25, 26,
          27,
        )
        tl_v = top
        t
      } else {
        @simd.i32x4_const(
          src.unsafe_get(prev + x - 1),
          src.unsafe_get(prev + x + 1),
          src.unsafe_get(prev + x + 3),
          src.unsafe_get(prev + x + 5),
        )
      }
      let d1_32 = vp8l_sad4_v128(cur, left)
      let d2_32 = vp8l_sad4_v128(cur, top)
      acc0 = @simd.i32x4_add(acc0, vp8l_sad4_v128(cur, alpha_ff))
      acc1 = @simd.i32x4_add(acc1, d1_32)
      acc2 = @simd.i32x4_add(acc2, d2_32)
      if effort >= 2 {
        acc7 = @simd.i32x4_add(
          acc7,
          vp8l_sad4_v128(cur, vp8l_average2_v128(left, top)),
        )
      }
      let sel_mask = vp8l_pred11_sel_mask_v128(left, top, tl)
      acc11 = @simd.i32x4_add(
        acc11,
        @simd.v128_bitselect(d1_32, d2_32, sel_mask),
      )
      acc12 = @simd.i32x4_add(
        acc12,
        vp8l_sad4_v128(cur, vp8l_pred12_v128(left, top, tl)),
      )
      x += step4
    }
    while x < x1 {
      let cur = src.unsafe_get(row + x)
      let left = src.unsafe_get(row + x - 1)
      let top = src.unsafe_get(prev + x)
      let tl = src.unsafe_get(prev + x - 1)
      let d0 = @core.vp8l_abs_byte_cost(
        @core.vp8l_sub_pixels(cur, 0xff00_0000U),
      )
      let d1 = @core.vp8l_abs_byte_cost(@core.vp8l_sub_pixels(cur, left))
      let d2 = @core.vp8l_abs_byte_cost(@core.vp8l_sub_pixels(cur, top))
      c0 += d0
      c1 += d1
      c2 += d2
      if effort >= 2 {
        c7 += @core.vp8l_abs_byte_cost(
          @core.vp8l_sub_pixels(cur, @core.vp8l_average2(left, top)),
        )
      }
      c11 += if @core.vp8l_select_is_left(left, top, tl) { d1 } else { d2 }
      c12 += @core.vp8l_abs_byte_cost(
        @core.vp8l_sub_pixels(cur, @core.vp8l_clamp_add_sub_full(left, top, tl)),
      )
      x += step
    }
    y += step
  }
  costs.unsafe_set(0, c0 + vp8l_hsum_i32x4(acc0))
  costs.unsafe_set(1, c1 + vp8l_hsum_i32x4(acc1))
  costs.unsafe_set(2, c2 + vp8l_hsum_i32x4(acc2))
  costs.unsafe_set(3, if effort >= 2 { c7 + vp8l_hsum_i32x4(acc7) } else { 0 })
  costs.unsafe_set(4, c11 + vp8l_hsum_i32x4(acc11))
  costs.unsafe_set(5, c12 + vp8l_hsum_i32x4(acc12))
}

///|
/// V128 SIMD forward VP8L predictor mode 0 residuals for `[start..end)`.
#warnings("-alert_experimental")
pub fn vp8l_enc_pred_mode0_span(
  src : FixedArray[UInt32],
  dst : FixedArray[UInt32],
  row : Int32,
  x_start : Int32,
  block_end : Int32,
) -> Unit {
  let alpha_ff = @simd.i32x4_splat(0xff00_0000U)
  let mut x = x_start
  while x + 4 <= block_end {
    let off = row + x
    v128_store_u32x4(
      dst,
      off,
      @simd.i8x16_sub(v128_load_u32x4(src, off), alpha_ff),
    )
    x += 4
  }
  while x < block_end {
    let off = row + x
    dst.unsafe_set(
      off,
      @core.vp8l_sub_pixels(src.unsafe_get(off), 0xff00_0000U),
    )
    x += 1
  }
}

///|
/// V128 SIMD forward VP8L predictor mode 1 residuals for `[start..end)`.
#warnings("-alert_experimental")
pub fn vp8l_enc_pred_mode1_span(
  src : FixedArray[UInt32],
  dst : FixedArray[UInt32],
  row : Int32,
  x_start : Int32,
  block_end : Int32,
) -> Unit {
  if x_start >= block_end {
    return
  }
  let mut x = x_start
  let mut left_v = @simd.i32x4_const(0U, 0U, 0U, src.unsafe_get(row + x - 1))
  while x + 4 <= block_end {
    let off = row + x
    let cur = v128_load_u32x4(src, off)
    let left = @simd.i8x16_shuffle(
      left_v, cur, 12, 13, 14, 15, 16, 17, 18, 19, 20, 21, 22, 23, 24, 25, 26, 27,
    )
    left_v = cur
    v128_store_u32x4(dst, off, @simd.i8x16_sub(cur, left))
    x += 4
  }
  let mut left = src.unsafe_get(row + x - 1)
  while x < block_end {
    let cur = src.unsafe_get(row + x)
    dst.unsafe_set(row + x, @core.vp8l_sub_pixels(cur, left))
    left = cur
    x += 1
  }
}

///|
/// V128 SIMD forward VP8L predictor mode 2 residuals for `[start..end)`.
#warnings("-alert_experimental")
pub fn vp8l_enc_pred_mode2_span(
  src : FixedArray[UInt32],
  dst : FixedArray[UInt32],
  row : Int32,
  prev : Int32,
  x_start : Int32,
  block_end : Int32,
) -> Unit {
  let mut x = x_start
  while x + 4 <= block_end {
    let ro = row + x
    let po = prev + x
    v128_store_u32x4(
      dst,
      ro,
      @simd.i8x16_sub(v128_load_u32x4(src, ro), v128_load_u32x4(src, po)),
    )
    x += 4
  }
  while x < block_end {
    dst.unsafe_set(
      row + x,
      @core.vp8l_sub_pixels(src.unsafe_get(row + x), src.unsafe_get(prev + x)),
    )
    x += 1
  }
}

///|
/// V128 SIMD forward VP8L predictor mode 7 residuals for `[start..end)`.
#warnings("-alert_experimental")
pub fn vp8l_enc_pred_mode7_span(
  src : FixedArray[UInt32],
  dst : FixedArray[UInt32],
  row : Int32,
  prev : Int32,
  x_start : Int32,
  block_end : Int32,
) -> Unit {
  if x_start >= block_end {
    return
  }
  let mut x = x_start
  let mut left_v = @simd.i32x4_const(0U, 0U, 0U, src.unsafe_get(row + x - 1))
  while x + 4 <= block_end {
    let ro = row + x
    let cur = v128_load_u32x4(src, ro)
    let top = v128_load_u32x4(src, prev + x)
    let left = @simd.i8x16_shuffle(
      left_v, cur, 12, 13, 14, 15, 16, 17, 18, 19, 20, 21, 22, 23, 24, 25, 26, 27,
    )
    left_v = cur
    v128_store_u32x4(
      dst,
      ro,
      @simd.i8x16_sub(cur, vp8l_average2_v128(left, top)),
    )
    x += 4
  }
  let mut left = src.unsafe_get(row + x - 1)
  while x < block_end {
    let cur = src.unsafe_get(row + x)
    let top = src.unsafe_get(prev + x)
    dst.unsafe_set(
      row + x,
      @core.vp8l_sub_pixels(cur, @core.vp8l_average2(left, top)),
    )
    left = cur
    x += 1
  }
}

///|
/// V128 SIMD forward VP8L predictor mode 11 residuals for `[start..end)`.
#warnings("-alert_experimental")
pub fn vp8l_enc_pred_mode11_span(
  src : FixedArray[UInt32],
  dst : FixedArray[UInt32],
  row : Int32,
  prev : Int32,
  x_start : Int32,
  block_end : Int32,
) -> Unit {
  if x_start >= block_end {
    return
  }
  let mut x = x_start
  let mut left_v = @simd.i32x4_const(0U, 0U, 0U, src.unsafe_get(row + x - 1))
  let mut tl_v = @simd.i32x4_const(0U, 0U, 0U, src.unsafe_get(prev + x - 1))
  while x + 4 <= block_end {
    let ro = row + x
    let cur = v128_load_u32x4(src, ro)
    let top = v128_load_u32x4(src, prev + x)
    let left = @simd.i8x16_shuffle(
      left_v, cur, 12, 13, 14, 15, 16, 17, 18, 19, 20, 21, 22, 23, 24, 25, 26, 27,
    )
    let tl = @simd.i8x16_shuffle(
      tl_v, top, 12, 13, 14, 15, 16, 17, 18, 19, 20, 21, 22, 23, 24, 25, 26, 27,
    )
    left_v = cur
    tl_v = top
    let sel_mask = vp8l_pred11_sel_mask_v128(left, top, tl)
    let pred = @simd.v128_bitselect(left, top, sel_mask)
    v128_store_u32x4(dst, ro, @simd.i8x16_sub(cur, pred))
    x += 4
  }
  let mut left = src.unsafe_get(row + x - 1)
  let mut tl = src.unsafe_get(prev + x - 1)
  while x < block_end {
    let cur = src.unsafe_get(row + x)
    let top = src.unsafe_get(prev + x)
    let pred = if @core.vp8l_select_is_left(left, top, tl) { left } else { top }
    dst.unsafe_set(row + x, @core.vp8l_sub_pixels(cur, pred))
    left = cur
    tl = top
    x += 1
  }
}

///|
/// V128 SIMD forward VP8L predictor mode 12 residuals for `[start..end)`.
#warnings("-alert_experimental")
pub fn vp8l_enc_pred_mode12_span(
  src : FixedArray[UInt32],
  dst : FixedArray[UInt32],
  row : Int32,
  prev : Int32,
  x_start : Int32,
  block_end : Int32,
) -> Unit {
  if x_start >= block_end {
    return
  }
  let mut x = x_start
  let mut left_v = @simd.i32x4_const(0U, 0U, 0U, src.unsafe_get(row + x - 1))
  let mut tl_v = @simd.i32x4_const(0U, 0U, 0U, src.unsafe_get(prev + x - 1))
  while x + 4 <= block_end {
    let ro = row + x
    let cur = v128_load_u32x4(src, ro)
    let top = v128_load_u32x4(src, prev + x)
    let left = @simd.i8x16_shuffle(
      left_v, cur, 12, 13, 14, 15, 16, 17, 18, 19, 20, 21, 22, 23, 24, 25, 26, 27,
    )
    let tl = @simd.i8x16_shuffle(
      tl_v, top, 12, 13, 14, 15, 16, 17, 18, 19, 20, 21, 22, 23, 24, 25, 26, 27,
    )
    left_v = cur
    tl_v = top
    v128_store_u32x4(
      dst,
      ro,
      @simd.i8x16_sub(cur, vp8l_pred12_v128(left, top, tl)),
    )
    x += 4
  }
  let mut left = src.unsafe_get(row + x - 1)
  let mut tl = src.unsafe_get(prev + x - 1)
  while x < block_end {
    let cur = src.unsafe_get(row + x)
    let top = src.unsafe_get(prev + x)
    dst.unsafe_set(
      row + x,
      @core.vp8l_sub_pixels(cur, @core.vp8l_clamp_add_sub_full(left, top, tl)),
    )
    left = cur
    tl = top
    x += 1
  }
}
