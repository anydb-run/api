///|
/// Applies inverse VP8L subtract-green across a span of ARGB pixels.
pub fn vp8l_apply_subtract_green_span(
  pixels : FixedArray[UInt32],
  total : Int32,
) -> Unit {
  for i = 0; i < total; i = i + 1 {
    let argb = pixels.unsafe_get(i)
    let g = (argb >> 8) & 0xffU
    let r = (((argb >> 16) & 0xffU) + g) & 0xffU
    let b = ((argb & 0xffU) + g) & 0xffU
    pixels.unsafe_set(i, (argb & 0xff00_ff00U) | (r << 16) | b)
  }
}

///|
/// Applies forward VP8L subtract-green across a span of ARGB pixels.
pub fn vp8l_apply_subtract_green_fwd_span(
  pixels : FixedArray[UInt32],
  total : Int32,
) -> Unit {
  for i = 0; i < total; i = i + 1 {
    let argb = pixels.unsafe_get(i)
    let g = (argb >> 8) & 0xffU
    let r = (((argb >> 16) & 0xffU) - g) & 0xffU
    let b = ((argb & 0xffU) - g) & 0xffU
    pixels.unsafe_set(i, (argb & 0xff00_ff00U) | (r << 16) | b)
  }
}

///|
fn vp8l_pred_mode0_span(
  pixels : FixedArray[UInt32],
  row_off : Int32,
  x_start : Int32,
  block_end : Int32,
) -> Unit {
  let mut x = x_start
  while x < block_end {
    let off = row_off + x
    pixels.unsafe_set(off, pixels.unsafe_get(off) + 0xff00_0000U)
    x = x + 1
  }
}

///|
fn vp8l_pred_mode2_span(
  pixels : FixedArray[UInt32],
  row_off : Int32,
  prev_off : Int32,
  x_start : Int32,
  block_end : Int32,
) -> Unit {
  let mut x = x_start
  while x < block_end {
    let ro = row_off + x
    let cur = @core.vp8l_add_pixels(
      pixels.unsafe_get(ro),
      pixels.unsafe_get(prev_off + x),
    )
    pixels.unsafe_set(ro, cur)
    x = x + 1
  }
}

///|
fn vp8l_pred_mode1_span(
  pixels : FixedArray[UInt32],
  row_off : Int32,
  x_start : Int32,
  block_end : Int32,
  init_left : UInt32,
) -> Unit {
  let mut left = init_left
  let mut x = x_start
  while x < block_end {
    let off = row_off + x
    let cur = @core.vp8l_add_pixels(pixels.unsafe_get(off), left)
    pixels.unsafe_set(off, cur)
    left = cur
    x += 1
  }
}

///|
fn vp8l_pred_mode3_span(
  pixels : FixedArray[UInt32],
  row_off : Int32,
  prev_off : Int32,
  x_start : Int32,
  block_end : Int32,
  width : Int32,
) -> Unit {
  let mut x = x_start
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
fn vp8l_pred_mode4_span(
  pixels : FixedArray[UInt32],
  row_off : Int32,
  prev_off : Int32,
  x_start : Int32,
  block_end : Int32,
) -> Unit {
  let mut x = x_start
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
/// Accumulates VP8L spatial predictor mode bit-cost estimates over a tile.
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
  let mut c0 = 0
  let mut c1 = 0
  let mut c2 = 0
  let mut c7 = 0
  let mut c11 = 0
  let mut c12 = 0
  let mut y = ys
  while y < y1 {
    let row = y * width
    let prev = (y - 1) * width
    let mut x = xs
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
  costs.unsafe_set(0, c0)
  costs.unsafe_set(1, c1)
  costs.unsafe_set(2, c2)
  costs.unsafe_set(3, c7)
  costs.unsafe_set(4, c11)
  costs.unsafe_set(5, c12)
}

///|
/// Computes forward VP8L predictor mode 0 residuals for `[start..end)`.
pub fn vp8l_enc_pred_mode0_span(
  src : FixedArray[UInt32],
  dst : FixedArray[UInt32],
  row : Int32,
  x_start : Int32,
  block_end : Int32,
) -> Unit {
  let mut x = x_start
  while x < block_end {
    dst.unsafe_set(
      row + x,
      @core.vp8l_sub_pixels(src.unsafe_get(row + x), 0xff00_0000U),
    )
    x += 1
  }
}

///|
/// Computes forward VP8L predictor mode 1 residuals for `[start..end)`.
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
  let mut left = src.unsafe_get(row + x - 1)
  while x < block_end {
    let cur = src.unsafe_get(row + x)
    dst.unsafe_set(row + x, @core.vp8l_sub_pixels(cur, left))
    left = cur
    x += 1
  }
}

///|
/// Computes forward VP8L predictor mode 2 residuals for `[start..end)`.
pub fn vp8l_enc_pred_mode2_span(
  src : FixedArray[UInt32],
  dst : FixedArray[UInt32],
  row : Int32,
  prev : Int32,
  x_start : Int32,
  block_end : Int32,
) -> Unit {
  let mut x = x_start
  while x < block_end {
    dst.unsafe_set(
      row + x,
      @core.vp8l_sub_pixels(src.unsafe_get(row + x), src.unsafe_get(prev + x)),
    )
    x += 1
  }
}

///|
/// Computes forward VP8L predictor mode 7 residuals for `[start..end)`.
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
/// Computes forward VP8L predictor mode 11 residuals for `[start..end)`.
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
  let left0 = src.unsafe_get(row + x - 1)
  let mut left = left0
  let mut l_a = (left0 >> 24).reinterpret_as_int()
  let mut l_r = ((left0 >> 16) & 0xffU).reinterpret_as_int()
  let mut l_g = ((left0 >> 8) & 0xffU).reinterpret_as_int()
  let mut l_b = (left0 & 0xffU).reinterpret_as_int()
  let tl0 = src.unsafe_get(prev + x - 1)
  let mut tl_a = (tl0 >> 24).reinterpret_as_int()
  let mut tl_r = ((tl0 >> 16) & 0xffU).reinterpret_as_int()
  let mut tl_g = ((tl0 >> 8) & 0xffU).reinterpret_as_int()
  let mut tl_b = (tl0 & 0xffU).reinterpret_as_int()
  while x < block_end {
    let cur = src.unsafe_get(row + x)
    let top = src.unsafe_get(prev + x)
    let t_a = (top >> 24).reinterpret_as_int()
    let t_r = ((top >> 16) & 0xffU).reinterpret_as_int()
    let t_g = ((top >> 8) & 0xffU).reinterpret_as_int()
    let t_b = (top & 0xffU).reinterpret_as_int()
    let sum_t = @core.vp8l_abs_i32(t_a - tl_a) +
      @core.vp8l_abs_i32(t_r - tl_r) +
      @core.vp8l_abs_i32(t_g - tl_g) +
      @core.vp8l_abs_i32(t_b - tl_b)
    let sum_l = @core.vp8l_abs_i32(l_a - tl_a) +
      @core.vp8l_abs_i32(l_r - tl_r) +
      @core.vp8l_abs_i32(l_g - tl_g) +
      @core.vp8l_abs_i32(l_b - tl_b)
    let sel = ((sum_t - sum_l) >> 31).reinterpret_as_uint()
    let pred = top ^ ((left ^ top) & sel)
    dst.unsafe_set(row + x, @core.vp8l_sub_pixels(cur, pred))
    left = cur
    l_a = (cur >> 24).reinterpret_as_int()
    l_r = ((cur >> 16) & 0xffU).reinterpret_as_int()
    l_g = ((cur >> 8) & 0xffU).reinterpret_as_int()
    l_b = (cur & 0xffU).reinterpret_as_int()
    tl_a = t_a
    tl_r = t_r
    tl_g = t_g
    tl_b = t_b
    x += 1
  }
}

///|
/// Computes forward VP8L predictor mode 12 residuals for `[start..end)`.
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
  let l0 = src.unsafe_get(row + x - 1)
  let mut l_a = (l0 >> 24).reinterpret_as_int()
  let mut l_r = ((l0 >> 16) & 0xffU).reinterpret_as_int()
  let mut l_g = ((l0 >> 8) & 0xffU).reinterpret_as_int()
  let mut l_b = (l0 & 0xffU).reinterpret_as_int()
  let tl0 = src.unsafe_get(prev + x - 1)
  let mut tl_a = (tl0 >> 24).reinterpret_as_int()
  let mut tl_r = ((tl0 >> 16) & 0xffU).reinterpret_as_int()
  let mut tl_g = ((tl0 >> 8) & 0xffU).reinterpret_as_int()
  let mut tl_b = (tl0 & 0xffU).reinterpret_as_int()
  while x < block_end {
    let cur = src.unsafe_get(row + x)
    let top = src.unsafe_get(prev + x)
    let t_a = (top >> 24).reinterpret_as_int()
    let t_r = ((top >> 16) & 0xffU).reinterpret_as_int()
    let t_g = ((top >> 8) & 0xffU).reinterpret_as_int()
    let t_b = (top & 0xffU).reinterpret_as_int()
    let pred = (@core.vp8l_clamp_u8_i32(l_a + t_a - tl_a) << 24) |
      (@core.vp8l_clamp_u8_i32(l_r + t_r - tl_r) << 16) |
      (@core.vp8l_clamp_u8_i32(l_g + t_g - tl_g) << 8) |
      @core.vp8l_clamp_u8_i32(l_b + t_b - tl_b)
    dst.unsafe_set(row + x, @core.vp8l_sub_pixels(cur, pred))
    l_a = (cur >> 24).reinterpret_as_int()
    l_r = ((cur >> 16) & 0xffU).reinterpret_as_int()
    l_g = ((cur >> 8) & 0xffU).reinterpret_as_int()
    l_b = (cur & 0xffU).reinterpret_as_int()
    tl_a = t_a
    tl_r = t_r
    tl_g = t_g
    tl_b = t_b
    x += 1
  }
}
