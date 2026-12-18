///|
/// Extracts the alpha channel of RGBA `pixels` into `alpha` and reports whether any pixel is translucent.
pub fn extract_alpha_plane(
  pixels : FixedArray[Byte],
  total : Int32,
  alpha : FixedArray[Byte],
) -> Bool {
  let mut alpha_and = 0xff
  for i = 0; i < total; i = i + 1 {
    let a = pixels.unsafe_get(i * 4 + 3)
    alpha_and = alpha_and & a.to_int()
    alpha.unsafe_set(i, a)
  }
  alpha_and != 0xff
}

///|
#inline(never)
fn vp8_read_large_coeff(
  dec : @core.BoolDecoder,
  probs : FixedArray[Int32],
  p_off : Int32,
) -> Int32 {
  if dec.read_bit(probs.unsafe_get(p_off + 6)) == 0 {
    if dec.read_bit(probs.unsafe_get(p_off + 7)) == 0 {
      5 + dec.read_bit(159)
    } else {
      7 + 2 * dec.read_bit(165) + dec.read_bit(145)
    }
  } else {
    let b1 = dec.read_bit(probs.unsafe_get(p_off + 8))
    let b0 = dec.read_bit(probs.unsafe_get(p_off + 9 + b1))
    let cat = (b1 << 1) | b0
    let mut extra = 0
    match cat {
      0 =>
        for i in 0..<3 {
          extra = (extra << 1) | dec.read_bit(@core.prob_dct_cat3.unsafe_get(i))
        }
      1 =>
        for i in 0..<4 {
          extra = (extra << 1) | dec.read_bit(@core.prob_dct_cat4.unsafe_get(i))
        }
      2 =>
        for i in 0..<5 {
          extra = (extra << 1) | dec.read_bit(@core.prob_dct_cat5.unsafe_get(i))
        }
      _ =>
        for i in 0..<11 {
          extra = (extra << 1) | dec.read_bit(@core.prob_dct_cat6.unsafe_get(i))
        }
    }
    3 + (8 << cat) + extra
  }
}

///|
/// Decodes and dequantizes coefficients for one 4×4 block into `out[out_off..out_off+16]`.
/// Returns position after last non-zero coefficient (`first..=16`).
pub fn vp8_read_coeffs(
  dec : @core.BoolDecoder,
  probs : FixedArray[Int32],
  plane_base : Int32,
  first : Int32,
  complexity : Int32,
  dq_dc : Int32,
  dq_ac : Int32,
  out : FixedArray[Int32],
  out_off : Int32,
) -> Int32 {
  let mut value = dec.value
  let mut range = dec.range
  let mut bits = dec.bits
  let mut n = first
  let mut p_off = plane_base + (n * 3 + complexity) * 11
  let mut ret = 16
  while n < 16 {
    if bits < 0 {
      dec.value = value
      dec.bits = bits
      dec.refill()
      value = dec.value
      bits = dec.bits
    }
    let split0 = (range * probs.unsafe_get(p_off)) >> 8
    let big0 = (split0 + 1).to_uint64() << 56
    if value < big0 {
      let r = split0 + 1
      if r < 128 {
        let shift = r.clz() - 24
        value = value << shift
        bits -= shift
        range = (r << shift) - 1
      } else {
        range = split0
      }
      ret = n
      break
    }
    let r0 = range - split0
    value -= big0
    if r0 < 128 {
      let sh0 = r0.clz() - 24
      value = value << sh0
      bits -= sh0
      range = (r0 << sh0) - 1
    } else {
      range = r0 - 1
    }
    let mut hit_end = false
    while true {
      if bits < 0 {
        dec.value = value
        dec.bits = bits
        dec.refill()
        value = dec.value
        bits = dec.bits
      }
      let split1 = (range * probs.unsafe_get(p_off + 1)) >> 8
      let big1 = (split1 + 1).to_uint64() << 56
      if value >= big1 {
        let r1 = range - split1
        value -= big1
        if r1 < 128 {
          let sh1 = r1.clz() - 24
          value = value << sh1
          bits -= sh1
          range = (r1 << sh1) - 1
        } else {
          range = r1 - 1
        }
        break
      }
      let r1 = split1 + 1
      if r1 < 128 {
        let sh1 = r1.clz() - 24
        value = value << sh1
        bits -= sh1
        range = (r1 << sh1) - 1
      } else {
        range = split1
      }
      n += 1
      if n >= 16 {
        hit_end = true
        break
      }
      p_off = plane_base + n * 33
    }
    if hit_end {
      break
    }
    if bits < 0 {
      dec.value = value
      dec.bits = bits
      dec.refill()
      value = dec.value
      bits = dec.bits
    }
    let split2 = (range * probs.unsafe_get(p_off + 2)) >> 8
    let big2 = (split2 + 1).to_uint64() << 56
    let v : Int32 = if value < big2 {
      let r2 = split2 + 1
      if r2 < 128 {
        let sh2 = r2.clz() - 24
        value = value << sh2
        bits -= sh2
        range = (r2 << sh2) - 1
      } else {
        range = split2
      }
      1
    } else {
      let r2 = range - split2
      value -= big2
      if r2 < 128 {
        let sh2 = r2.clz() - 24
        value = value << sh2
        bits -= sh2
        range = (r2 << sh2) - 1
      } else {
        range = r2 - 1
      }
      if bits < 0 {
        dec.value = value
        dec.bits = bits
        dec.refill()
        value = dec.value
        bits = dec.bits
      }
      let split3 = (range * probs.unsafe_get(p_off + 3)) >> 8
      let big3 = (split3 + 1).to_uint64() << 56
      if value < big3 {
        let r3 = split3 + 1
        if r3 < 128 {
          let sh3 = r3.clz() - 24
          value = value << sh3
          bits -= sh3
          range = (r3 << sh3) - 1
        } else {
          range = split3
        }
        if bits < 0 {
          dec.value = value
          dec.bits = bits
          dec.refill()
          value = dec.value
          bits = dec.bits
        }
        let split4 = (range * probs.unsafe_get(p_off + 4)) >> 8
        let big4 = (split4 + 1).to_uint64() << 56
        if value < big4 {
          let r4 = split4 + 1
          if r4 < 128 {
            let sh4 = r4.clz() - 24
            value = value << sh4
            bits -= sh4
            range = (r4 << sh4) - 1
          } else {
            range = split4
          }
          2
        } else {
          let r4 = range - split4
          value -= big4
          if r4 < 128 {
            let sh4 = r4.clz() - 24
            value = value << sh4
            bits -= sh4
            range = (r4 << sh4) - 1
          } else {
            range = r4 - 1
          }
          if bits < 0 {
            dec.value = value
            dec.bits = bits
            dec.refill()
            value = dec.value
            bits = dec.bits
          }
          let split5 = (range * probs.unsafe_get(p_off + 5)) >> 8
          let big5 = (split5 + 1).to_uint64() << 56
          if value >= big5 {
            let r5 = range - split5
            value -= big5
            if r5 < 128 {
              let sh5 = r5.clz() - 24
              value = value << sh5
              bits -= sh5
              range = (r5 << sh5) - 1
            } else {
              range = r5 - 1
            }
            4
          } else {
            let r5 = split5 + 1
            if r5 < 128 {
              let sh5 = r5.clz() - 24
              value = value << sh5
              bits -= sh5
              range = (r5 << sh5) - 1
            } else {
              range = split5
            }
            3
          }
        }
      } else {
        let r3 = range - split3
        value -= big3
        if r3 < 128 {
          let sh3 = r3.clz() - 24
          value = value << sh3
          bits -= sh3
          range = (r3 << sh3) - 1
        } else {
          range = r3 - 1
        }
        dec.value = value
        dec.range = range
        dec.bits = bits
        let lv = vp8_read_large_coeff(dec, probs, p_off)
        value = dec.value
        range = dec.range
        bits = dec.bits
        lv
      }
    }
    let next_ctx = if v == 1 { 1 } else { 2 }
    let dq = if n == 0 { dq_dc } else { dq_ac }
    if bits < 0 {
      dec.value = value
      dec.bits = bits
      dec.refill()
      value = dec.value
      bits = dec.bits
    }
    let s_split = range >> 1
    let s_big = (s_split + 1).to_uint64() << 56
    let mut signed_v = v * dq
    if value >= s_big {
      let s_r = range - s_split
      value = (value - s_big) << 1
      bits -= 1
      range = (s_r << 1) - 1
      signed_v = -signed_v
    } else {
      let s_r = s_split + 1
      if s_r < 128 {
        value = value << 1
        bits -= 1
        range = (s_r << 1) - 1
      } else {
        range = 127
      }
    }
    out.unsafe_set(out_off + @core.zigzag.unsafe_get(n), signed_v)
    n += 1
    if n < 16 {
      p_off = plane_base + (n * 3 + next_ctx) * 11
    }
  }
  dec.value = value
  dec.range = range
  dec.bits = bits
  ret
}

///|
/// Applies inverse VP8L predictor transforms across image rows using backend span callbacks.
pub fn vp8l_apply_predictor_with(
  pixels : FixedArray[UInt32],
  width : Int32,
  height : Int32,
  bits : Int32,
  txsize : Int32,
  tdata : FixedArray[UInt32],
  p0 : (FixedArray[UInt32], Int32, Int32, Int32) -> Unit,
  p1 : (FixedArray[UInt32], Int32, Int32, Int32, UInt32) -> Unit,
  p2 : (FixedArray[UInt32], Int32, Int32, Int32, Int32) -> Unit,
  p3 : (FixedArray[UInt32], Int32, Int32, Int32, Int32, Int32) -> Unit,
  p4 : (FixedArray[UInt32], Int32, Int32, Int32, Int32) -> Unit,
) -> Unit {
  // Row 0: pixel 0 predicts 0xff000000; pixel 1..width-1 predicts left
  if width <= 0 || height <= 0 {
    return
  }
  let mut left0 = @core.vp8l_add_pixels(pixels.unsafe_get(0), 0xff00_0000U)
  pixels.unsafe_set(0, left0)
  for x = 1; x < width; x = x + 1 {
    left0 = @core.vp8l_add_pixels(pixels.unsafe_get(x), left0)
    pixels.unsafe_set(x, left0)
  }
  // Remaining rows
  for y = 1; y < height; y = y + 1 {
    let row_off = y * width
    let prev_off = (y - 1) * width
    let trow_off = (y >> bits) * txsize
    // x == 0 always predicts top
    pixels.unsafe_set(
      row_off,
      @core.vp8l_add_pixels(
        pixels.unsafe_get(row_off),
        pixels.unsafe_get(prev_off),
      ),
    )
    let mut left = pixels.unsafe_get(row_off)
    let mut top_left = pixels.unsafe_get(prev_off)
    let tile_w = 1 << bits
    let mut x = 1
    while x < width {
      let mode = ((tdata.unsafe_get(trow_off + (x >> bits)) >> 8) & 0x0fU).reinterpret_as_int()
      let block_end = if ((x >> bits) + 1) * tile_w < width {
        ((x >> bits) + 1) * tile_w
      } else {
        width
      }
      if mode == 1 {
        p1(pixels, row_off, x, block_end, left)
        x = block_end
        left = pixels.unsafe_get(row_off + block_end - 1)
        top_left = pixels.unsafe_get(prev_off + block_end - 1)
      } else if mode == 2 {
        p2(pixels, row_off, prev_off, x, block_end)
        x = block_end
        left = pixels.unsafe_get(row_off + block_end - 1)
        top_left = pixels.unsafe_get(prev_off + block_end - 1)
      } else if mode == 0 {
        p0(pixels, row_off, x, block_end)
        x = block_end
        left = pixels.unsafe_get(row_off + block_end - 1)
        top_left = pixels.unsafe_get(prev_off + block_end - 1)
      } else if mode == 3 {
        p3(pixels, row_off, prev_off, x, block_end, width)
        x = block_end
        left = pixels.unsafe_get(row_off + block_end - 1)
        top_left = pixels.unsafe_get(prev_off + block_end - 1)
      } else if mode == 4 {
        p4(pixels, row_off, prev_off, x, block_end)
        x = block_end
        left = pixels.unsafe_get(row_off + block_end - 1)
        top_left = pixels.unsafe_get(prev_off + block_end - 1)
      } else if mode == 7 {
        while x < block_end {
          let top = pixels.unsafe_get(prev_off + x)
          let cur = @core.vp8l_add_pixels(
            pixels.unsafe_get(row_off + x),
            @core.vp8l_average2(left, top),
          )
          pixels.unsafe_set(row_off + x, cur)
          left = cur
          x = x + 1
        }
        top_left = pixels.unsafe_get(prev_off + block_end - 1)
      } else if mode == 11 {
        let mut l_a = (left >> 24).reinterpret_as_int()
        let mut l_r = ((left >> 16) & 0xffU).reinterpret_as_int()
        let mut l_g = ((left >> 8) & 0xffU).reinterpret_as_int()
        let mut l_b = (left & 0xffU).reinterpret_as_int()
        let mut tl_a = (top_left >> 24).reinterpret_as_int()
        let mut tl_r = ((top_left >> 16) & 0xffU).reinterpret_as_int()
        let mut tl_g = ((top_left >> 8) & 0xffU).reinterpret_as_int()
        let mut tl_b = (top_left & 0xffU).reinterpret_as_int()
        while x < block_end {
          let idx = row_off + x
          let top = pixels.unsafe_get(prev_off + x)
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
          let res = pixels.unsafe_get(idx)
          let lo = ((res & 0x00ff_00ffU) + (pred & 0x00ff_00ffU)) & 0x00ff_00ffU
          let hi = (((res >> 8) & 0x00ff_00ffU) + ((pred >> 8) & 0x00ff_00ffU)) &
            0x00ff_00ffU
          let cur = lo | (hi << 8)
          pixels.unsafe_set(idx, cur)
          left = cur
          top_left = top
          l_a = (hi >> 16).reinterpret_as_int()
          l_r = (lo >> 16).reinterpret_as_int()
          l_g = (hi & 0xffU).reinterpret_as_int()
          l_b = (lo & 0xffU).reinterpret_as_int()
          tl_a = t_a
          tl_r = t_r
          tl_g = t_g
          tl_b = t_b
          x = x + 1
        }
      } else if mode == 12 {
        let mut l_a = (left >> 24).reinterpret_as_int()
        let mut l_r = ((left >> 16) & 0xffU).reinterpret_as_int()
        let mut l_g = ((left >> 8) & 0xffU).reinterpret_as_int()
        let mut l_b = (left & 0xffU).reinterpret_as_int()
        let mut tl_a = (top_left >> 24).reinterpret_as_int()
        let mut tl_r = ((top_left >> 16) & 0xffU).reinterpret_as_int()
        let mut tl_g = ((top_left >> 8) & 0xffU).reinterpret_as_int()
        let mut tl_b = (top_left & 0xffU).reinterpret_as_int()
        while x < block_end {
          let idx = row_off + x
          let top = pixels.unsafe_get(prev_off + x)
          let t_a = (top >> 24).reinterpret_as_int()
          let t_r = ((top >> 16) & 0xffU).reinterpret_as_int()
          let t_g = ((top >> 8) & 0xffU).reinterpret_as_int()
          let t_b = (top & 0xffU).reinterpret_as_int()
          let ao = @core.vp8l_clamp_u8_i32(l_a + t_a - tl_a)
          let ro = @core.vp8l_clamp_u8_i32(l_r + t_r - tl_r)
          let go = @core.vp8l_clamp_u8_i32(l_g + t_g - tl_g)
          let bo = @core.vp8l_clamp_u8_i32(l_b + t_b - tl_b)
          let pred = (ao << 24) | (ro << 16) | (go << 8) | bo
          let res = pixels.unsafe_get(idx)
          let lo = ((res & 0x00ff_00ffU) + (pred & 0x00ff_00ffU)) & 0x00ff_00ffU
          let hi = (((res >> 8) & 0x00ff_00ffU) + ((pred >> 8) & 0x00ff_00ffU)) &
            0x00ff_00ffU
          let cur = lo | (hi << 8)
          pixels.unsafe_set(idx, cur)
          left = cur
          top_left = top
          l_a = (hi >> 16).reinterpret_as_int()
          l_r = (lo >> 16).reinterpret_as_int()
          l_g = (hi & 0xffU).reinterpret_as_int()
          l_b = (lo & 0xffU).reinterpret_as_int()
          tl_a = t_a
          tl_r = t_r
          tl_g = t_g
          tl_b = t_b
          x = x + 1
        }
      } else {
        while x < block_end {
          let idx = row_off + x
          let top = pixels.unsafe_get(prev_off + x)
          let top_right = if x + 1 < width {
            pixels.unsafe_get(prev_off + x + 1)
          } else {
            pixels.unsafe_get(row_off)
          }
          let pred = @core.vp8l_predictor(mode, left, top, top_left, top_right)
          let cur = @core.vp8l_add_pixels(pixels.unsafe_get(idx), pred)
          pixels.unsafe_set(idx, cur)
          left = cur
          top_left = top
          x = x + 1
        }
      }
    }
  }
}

///|
/// Applies the inverse VP8L cross-color transform in place across `pixels`.
pub fn vp8l_apply_cross_color(
  pixels : FixedArray[UInt32],
  width : Int32,
  height : Int32,
  bits : Int32,
  txsize : Int32,
  tdata : FixedArray[UInt32],
) -> Unit {
  let tile_w = 1 << bits
  for y = 0; y < height; y = y + 1 {
    let row_off = y * width
    let trow_off = (y >> bits) * txsize
    let mut x = 0
    while x < width {
      let ctm = tdata.unsafe_get(trow_off + (x >> bits))
      let g2r = (ctm & 0xffU).reinterpret_as_int()
      let g2b = ((ctm >> 8) & 0xffU).reinterpret_as_int()
      let r2b = ((ctm >> 16) & 0xffU).reinterpret_as_int()
      let sg2r = g2r << 24 >> 24
      let sg2b = g2b << 24 >> 24
      let sr2b = r2b << 24 >> 24
      let mut block_end = x + tile_w
      if block_end > width {
        block_end = width
      }
      while x < block_end {
        let argb = pixels.unsafe_get(row_off + x)
        let green = ((argb >> 8) & 0xffU).reinterpret_as_int()
        let sgreen = green << 24 >> 24
        let mut red = ((argb >> 16) & 0xffU).reinterpret_as_int()
        let mut blue = (argb & 0xffU).reinterpret_as_int()
        red = (red + ((sg2r * sgreen) >> 5)) & 0xff
        blue = (blue + ((sg2b * sgreen) >> 5)) & 0xff
        let sred = red << 24 >> 24
        blue = (blue + ((sr2b * sred) >> 5)) & 0xff
        let out = (argb & 0xff00_ff00U) |
          (red.reinterpret_as_uint() << 16) |
          blue.reinterpret_as_uint()
        pixels.unsafe_set(row_off + x, out)
        x = x + 1
      }
    }
  }
}

///|
/// Converts packed ARGB pixels into interleaved RGB or RGBA bytes in `out`.
pub fn vp8l_argb_to_out(
  pixels : FixedArray[UInt32],
  n : Int32,
  out : FixedArray[Byte],
  want_rgba : Bool,
) -> Unit {
  if want_rgba {
    let mut i = 0
    while i + 4 <= n {
      let a0 = pixels.unsafe_get(i)
      let a1 = pixels.unsafe_get(i + 1)
      let a2 = pixels.unsafe_get(i + 2)
      let a3 = pixels.unsafe_get(i + 3)
      let o = i * 4
      out.unsafe_set(o, ((a0 >> 16) & 0xffU).to_byte())
      out.unsafe_set(o + 1, ((a0 >> 8) & 0xffU).to_byte())
      out.unsafe_set(o + 2, (a0 & 0xffU).to_byte())
      out.unsafe_set(o + 3, (a0 >> 24).to_byte())
      out.unsafe_set(o + 4, ((a1 >> 16) & 0xffU).to_byte())
      out.unsafe_set(o + 5, ((a1 >> 8) & 0xffU).to_byte())
      out.unsafe_set(o + 6, (a1 & 0xffU).to_byte())
      out.unsafe_set(o + 7, (a1 >> 24).to_byte())
      out.unsafe_set(o + 8, ((a2 >> 16) & 0xffU).to_byte())
      out.unsafe_set(o + 9, ((a2 >> 8) & 0xffU).to_byte())
      out.unsafe_set(o + 10, (a2 & 0xffU).to_byte())
      out.unsafe_set(o + 11, (a2 >> 24).to_byte())
      out.unsafe_set(o + 12, ((a3 >> 16) & 0xffU).to_byte())
      out.unsafe_set(o + 13, ((a3 >> 8) & 0xffU).to_byte())
      out.unsafe_set(o + 14, (a3 & 0xffU).to_byte())
      out.unsafe_set(o + 15, (a3 >> 24).to_byte())
      i += 4
    }
    while i < n {
      let argb = pixels.unsafe_get(i)
      let o = i * 4
      out.unsafe_set(o, ((argb >> 16) & 0xffU).to_byte())
      out.unsafe_set(o + 1, ((argb >> 8) & 0xffU).to_byte())
      out.unsafe_set(o + 2, (argb & 0xffU).to_byte())
      out.unsafe_set(o + 3, (argb >> 24).to_byte())
      i += 1
    }
  } else {
    let mut i = 0
    while i + 4 <= n {
      let a0 = pixels.unsafe_get(i)
      let a1 = pixels.unsafe_get(i + 1)
      let a2 = pixels.unsafe_get(i + 2)
      let a3 = pixels.unsafe_get(i + 3)
      let o = i * 3
      out.unsafe_set(o, ((a0 >> 16) & 0xffU).to_byte())
      out.unsafe_set(o + 1, ((a0 >> 8) & 0xffU).to_byte())
      out.unsafe_set(o + 2, (a0 & 0xffU).to_byte())
      out.unsafe_set(o + 3, ((a1 >> 16) & 0xffU).to_byte())
      out.unsafe_set(o + 4, ((a1 >> 8) & 0xffU).to_byte())
      out.unsafe_set(o + 5, (a1 & 0xffU).to_byte())
      out.unsafe_set(o + 6, ((a2 >> 16) & 0xffU).to_byte())
      out.unsafe_set(o + 7, ((a2 >> 8) & 0xffU).to_byte())
      out.unsafe_set(o + 8, (a2 & 0xffU).to_byte())
      out.unsafe_set(o + 9, ((a3 >> 16) & 0xffU).to_byte())
      out.unsafe_set(o + 10, ((a3 >> 8) & 0xffU).to_byte())
      out.unsafe_set(o + 11, (a3 & 0xffU).to_byte())
      i += 4
    }
    while i < n {
      let argb = pixels.unsafe_get(i)
      let o = i * 3
      out.unsafe_set(o, ((argb >> 16) & 0xffU).to_byte())
      out.unsafe_set(o + 1, ((argb >> 8) & 0xffU).to_byte())
      out.unsafe_set(o + 2, (argb & 0xffU).to_byte())
      i += 1
    }
  }
}

///|
/// Decodes a single-Huffman-group VP8L pixel stream into `pixels`. Returns 0 on success or an error code.
pub fn vp8l_decode_single_group(
  br : @core.Vp8lBitReader,
  cur_width : Int32,
  packed_total : Int32,
  use_color_cache : Bool,
  cache_shift : Int32,
  color_cache_size : Int32,
  color_cache : FixedArray[UInt32],
  pixels : FixedArray[UInt32],
  tbl_g : @core.HuffTable,
  tbl_r : @core.HuffTable,
  tbl_b : @core.HuffTable,
  tbl_a : @core.HuffTable,
  tbl_d : @core.HuffTable,
) -> Int32 {
  let mut pos = 0
  let tg_triv = tbl_g.is_trivial
  let tg_sym = tbl_g.trivial_sym
  let tg_tbl = tbl_g.table
  let tr_triv = tbl_r.is_trivial
  let tr_sym = tbl_r.trivial_sym
  let tr_tbl = tbl_r.table
  let tb_triv = tbl_b.is_trivial
  let tb_sym = tbl_b.trivial_sym
  let tb_tbl = tbl_b.table
  let ta_triv = tbl_a.is_trivial
  let ta_sym = tbl_a.trivial_sym
  let ta_tbl = tbl_a.table
  let td_triv = tbl_d.is_trivial
  let td_sym = tbl_d.trivial_sym
  let td_tbl = tbl_d.table
  let br_data = br.data
  let br_end = br.end
  let mut br_buf = br.buf
  let mut br_bits = br.bits
  let mut br_pos = br.pos
  while pos < packed_total {
    let sym = if tg_triv {
      tg_sym
    } else {
      if br_bits < 15 {
        if br_pos + 4 <= br_end {
          br_buf = br_buf |
            (@buf.read_uint32_le(br_data, br_pos).to_uint64() << br_bits)
          br_pos += 4
          br_bits += 32
        } else {
          br.buf = br_buf
          br.bits = br_bits
          br.pos = br_pos
          @core.vp8l_br_fill_slow(br)
          br_buf = br.buf
          br_bits = br.bits
          br_pos = br.pos
        }
      }
      let mut entry = tg_tbl.unsafe_get((br_buf & 0x1FFUL).to_int())
      if entry < 0 {
        let s_bits = (entry >> 16) & 0xFF
        let base = entry & 0xFFFF
        let sub_idx = (br_buf >> @core.HUFF_ROOT_BITS).to_int() &
          ((1 << s_bits) - 1)
        entry = tg_tbl.unsafe_get(base + sub_idx)
      }
      let len = entry >> 16
      if len == 0 {
        return 2
      }
      if br_bits < len {
        return 1
      }
      br_buf = br_buf >> len
      br_bits -= len
      entry & 0xFFFF
    }
    if sym < 256 {
      let r = if tr_triv {
        tr_sym.reinterpret_as_uint()
      } else {
        if br_bits < 15 {
          if br_pos + 4 <= br_end {
            br_buf = br_buf |
              (@buf.read_uint32_le(br_data, br_pos).to_uint64() << br_bits)
            br_pos += 4
            br_bits += 32
          } else {
            br.buf = br_buf
            br.bits = br_bits
            br.pos = br_pos
            @core.vp8l_br_fill_slow(br)
            br_buf = br.buf
            br_bits = br.bits
            br_pos = br.pos
          }
        }
        let mut entry = tr_tbl.unsafe_get((br_buf & 0x1FFUL).to_int())
        if entry < 0 {
          let s_bits = (entry >> 16) & 0xFF
          let base = entry & 0xFFFF
          let sub_idx = (br_buf >> @core.HUFF_ROOT_BITS).to_int() &
            ((1 << s_bits) - 1)
          entry = tr_tbl.unsafe_get(base + sub_idx)
        }
        let len = entry >> 16
        if len == 0 {
          return 2
        }
        if br_bits < len {
          return 1
        }
        br_buf = br_buf >> len
        br_bits -= len
        (entry & 0xFFFF).reinterpret_as_uint()
      }
      let b = if tb_triv {
        tb_sym.reinterpret_as_uint()
      } else {
        if br_bits < 15 {
          if br_pos + 4 <= br_end {
            br_buf = br_buf |
              (@buf.read_uint32_le(br_data, br_pos).to_uint64() << br_bits)
            br_pos += 4
            br_bits += 32
          } else {
            br.buf = br_buf
            br.bits = br_bits
            br.pos = br_pos
            @core.vp8l_br_fill_slow(br)
            br_buf = br.buf
            br_bits = br.bits
            br_pos = br.pos
          }
        }
        let mut entry = tb_tbl.unsafe_get((br_buf & 0x1FFUL).to_int())
        if entry < 0 {
          let s_bits = (entry >> 16) & 0xFF
          let base = entry & 0xFFFF
          let sub_idx = (br_buf >> @core.HUFF_ROOT_BITS).to_int() &
            ((1 << s_bits) - 1)
          entry = tb_tbl.unsafe_get(base + sub_idx)
        }
        let len = entry >> 16
        if len == 0 {
          return 2
        }
        if br_bits < len {
          return 1
        }
        br_buf = br_buf >> len
        br_bits -= len
        (entry & 0xFFFF).reinterpret_as_uint()
      }
      let a = if ta_triv {
        ta_sym.reinterpret_as_uint()
      } else {
        if br_bits < 15 {
          if br_pos + 4 <= br_end {
            br_buf = br_buf |
              (@buf.read_uint32_le(br_data, br_pos).to_uint64() << br_bits)
            br_pos += 4
            br_bits += 32
          } else {
            br.buf = br_buf
            br.bits = br_bits
            br.pos = br_pos
            @core.vp8l_br_fill_slow(br)
            br_buf = br.buf
            br_bits = br.bits
            br_pos = br.pos
          }
        }
        let mut entry = ta_tbl.unsafe_get((br_buf & 0x1FFUL).to_int())
        if entry < 0 {
          let s_bits = (entry >> 16) & 0xFF
          let base = entry & 0xFFFF
          let sub_idx = (br_buf >> @core.HUFF_ROOT_BITS).to_int() &
            ((1 << s_bits) - 1)
          entry = ta_tbl.unsafe_get(base + sub_idx)
        }
        let len = entry >> 16
        if len == 0 {
          return 2
        }
        if br_bits < len {
          return 1
        }
        br_buf = br_buf >> len
        br_bits -= len
        (entry & 0xFFFF).reinterpret_as_uint()
      }
      let g = sym.reinterpret_as_uint()
      let argb = (a << 24) | (r << 16) | (g << 8) | b
      pixels.unsafe_set(pos, argb)
      if use_color_cache {
        let h = ((@core.VP8L_CACHE_HASH_MUL * argb) >> cache_shift).reinterpret_as_int()
        color_cache.unsafe_set(h, argb)
      }
      pos = pos + 1
    } else if sym < 280 {
      let lcode = sym - 256
      let length = if lcode < 4 {
        lcode + 1
      } else {
        let eb = (lcode - 2) >> 1
        if eb > 24 {
          return 2
        }
        if br_bits < eb {
          if br_pos + 4 <= br_end {
            br_buf = br_buf |
              (@buf.read_uint32_le(br_data, br_pos).to_uint64() << br_bits)
            br_pos += 4
            br_bits += 32
          } else {
            br.buf = br_buf
            br.bits = br_bits
            br.pos = br_pos
            @core.vp8l_br_fill_slow(br)
            br_buf = br.buf
            br_bits = br.bits
            br_pos = br.pos
          }
        }
        if br_bits < eb {
          return 1
        }
        let extra = (br_buf & ((1UL << eb) - 1UL)).to_int()
        br_buf = br_buf >> eb
        br_bits -= eb
        ((2 + (lcode & 1)) << eb) + extra + 1
      }
      let dist_sym = if td_triv {
        td_sym
      } else {
        if br_bits < 15 {
          if br_pos + 4 <= br_end {
            br_buf = br_buf |
              (@buf.read_uint32_le(br_data, br_pos).to_uint64() << br_bits)
            br_pos += 4
            br_bits += 32
          } else {
            br.buf = br_buf
            br.bits = br_bits
            br.pos = br_pos
            @core.vp8l_br_fill_slow(br)
            br_buf = br.buf
            br_bits = br.bits
            br_pos = br.pos
          }
        }
        let mut entry = td_tbl.unsafe_get((br_buf & 0x1FFUL).to_int())
        if entry < 0 {
          let s_bits = (entry >> 16) & 0xFF
          let base = entry & 0xFFFF
          let sub_idx = (br_buf >> @core.HUFF_ROOT_BITS).to_int() &
            ((1 << s_bits) - 1)
          entry = td_tbl.unsafe_get(base + sub_idx)
        }
        let len = entry >> 16
        if len == 0 {
          return 2
        }
        if br_bits < len {
          return 1
        }
        br_buf = br_buf >> len
        br_bits -= len
        entry & 0xFFFF
      }
      let dist_code = if dist_sym < 4 {
        dist_sym + 1
      } else {
        let eb = (dist_sym - 2) >> 1
        if eb > 24 {
          return 2
        }
        if br_bits < eb {
          if br_pos + 4 <= br_end {
            br_buf = br_buf |
              (@buf.read_uint32_le(br_data, br_pos).to_uint64() << br_bits)
            br_pos += 4
            br_bits += 32
          } else {
            br.buf = br_buf
            br.bits = br_bits
            br.pos = br_pos
            @core.vp8l_br_fill_slow(br)
            br_buf = br.buf
            br_bits = br.bits
            br_pos = br.pos
          }
        }
        if br_bits < eb {
          return 1
        }
        let extra = (br_buf & ((1UL << eb) - 1UL)).to_int()
        br_buf = br_buf >> eb
        br_bits -= eb
        ((2 + (dist_sym & 1)) << eb) + extra + 1
      }
      let dist = @core.vp8l_plane_code_to_dist(cur_width, dist_code)
      if pos + length > packed_total || dist > pos {
        return 2
      }
      let src_base = pos - dist
      if dist == 1 {
        let v = pixels.unsafe_get(src_base)
        let end_pos = pos + length
        while pos < end_pos {
          pixels.unsafe_set(pos, v)
          pos = pos + 1
        }
        if use_color_cache {
          let h = ((@core.VP8L_CACHE_HASH_MUL * v) >> cache_shift).reinterpret_as_int()
          color_cache.unsafe_set(h, v)
        }
      } else if use_color_cache {
        for k = 0; k < length; k = k + 1 {
          let v = pixels.unsafe_get(src_base + k)
          pixels.unsafe_set(pos + k, v)
          let h = ((@core.VP8L_CACHE_HASH_MUL * v) >> cache_shift).reinterpret_as_int()
          color_cache.unsafe_set(h, v)
        }
        pos = pos + length
      } else if dist >= length {
        pixels.unsafe_blit(pos, pixels, src_base, length)
        pos = pos + length
      } else {
        for k = 0; k < length; k = k + 1 {
          pixels.unsafe_set(pos + k, pixels.unsafe_get(src_base + k))
        }
        pos = pos + length
      }
    } else {
      let cidx = sym - 280
      if cidx >= color_cache_size {
        return 2
      }
      pixels.unsafe_set(pos, color_cache.unsafe_get(cidx))
      pos = pos + 1
    }
  }
  br.buf = br_buf
  br.bits = br_bits
  br.pos = br_pos
  0
}

///|
/// Decodes a WebP ALPH sub-bitstream into `alpha`. Returns 0 on success or an error code.
pub fn vp8l_decode_alpha_fast(
  br : @core.Vp8lBitReader,
  tbl_g : @core.HuffTable,
  tbl_d : @core.HuffTable,
  width : Int32,
  total : Int32,
  alpha : FixedArray[Byte],
) -> Int32 {
  let tg_triv = tbl_g.is_trivial
  let tg_sym = tbl_g.trivial_sym
  let tg_tbl = tbl_g.table
  let td_triv = tbl_d.is_trivial
  let td_sym = tbl_d.trivial_sym
  let td_tbl = tbl_d.table
  let br_data = br.data
  let br_end = br.end
  let mut br_buf = br.buf
  let mut br_bits = br.bits
  let mut br_pos = br.pos
  let mut pos = 0
  while pos < total {
    let sym = if tg_triv {
      tg_sym
    } else {
      if br_bits < 15 {
        if br_pos + 4 <= br_end {
          br_buf = br_buf |
            (@buf.read_uint32_le(br_data, br_pos).to_uint64() << br_bits)
          br_pos += 4
          br_bits += 32
        } else {
          br.buf = br_buf
          br.bits = br_bits
          br.pos = br_pos
          @core.vp8l_br_fill_slow(br)
          br_buf = br.buf
          br_bits = br.bits
          br_pos = br.pos
        }
      }
      let mut entry = tg_tbl.unsafe_get((br_buf & 0x1FFUL).to_int())
      if entry < 0 {
        let s_bits = (entry >> 16) & 0xFF
        let base = entry & 0xFFFF
        let sub_idx = (br_buf >> @core.HUFF_ROOT_BITS).to_int() &
          ((1 << s_bits) - 1)
        entry = tg_tbl.unsafe_get(base + sub_idx)
      }
      let len = entry >> 16
      if len == 0 {
        return 2
      }
      if br_bits < len {
        return 1
      }
      br_buf = br_buf >> len
      br_bits -= len
      entry & 0xFFFF
    }
    if sym < 256 {
      alpha.unsafe_set(pos, sym.to_byte())
      pos += 1
    } else if sym < 280 {
      let lcode = sym - 256
      let length = if lcode < 4 {
        lcode + 1
      } else {
        let eb = (lcode - 2) >> 1
        if eb > 24 {
          return 2
        }
        if br_bits < eb {
          if br_pos + 4 <= br_end {
            br_buf = br_buf |
              (@buf.read_uint32_le(br_data, br_pos).to_uint64() << br_bits)
            br_pos += 4
            br_bits += 32
          } else {
            br.buf = br_buf
            br.bits = br_bits
            br.pos = br_pos
            @core.vp8l_br_fill_slow(br)
            br_buf = br.buf
            br_bits = br.bits
            br_pos = br.pos
          }
        }
        if br_bits < eb {
          return 1
        }
        let extra = (br_buf & ((1UL << eb) - 1UL)).to_int()
        br_buf = br_buf >> eb
        br_bits -= eb
        ((2 + (lcode & 1)) << eb) + extra + 1
      }
      let dist_sym = if td_triv {
        td_sym
      } else {
        if br_bits < 15 {
          if br_pos + 4 <= br_end {
            br_buf = br_buf |
              (@buf.read_uint32_le(br_data, br_pos).to_uint64() << br_bits)
            br_pos += 4
            br_bits += 32
          } else {
            br.buf = br_buf
            br.bits = br_bits
            br.pos = br_pos
            @core.vp8l_br_fill_slow(br)
            br_buf = br.buf
            br_bits = br.bits
            br_pos = br.pos
          }
        }
        let mut entry = td_tbl.unsafe_get((br_buf & 0x1FFUL).to_int())
        if entry < 0 {
          let s_bits = (entry >> 16) & 0xFF
          let base = entry & 0xFFFF
          let sub_idx = (br_buf >> @core.HUFF_ROOT_BITS).to_int() &
            ((1 << s_bits) - 1)
          entry = td_tbl.unsafe_get(base + sub_idx)
        }
        let len = entry >> 16
        if len == 0 {
          return 2
        }
        if br_bits < len {
          return 1
        }
        br_buf = br_buf >> len
        br_bits -= len
        entry & 0xFFFF
      }
      let dist_code = if dist_sym < 4 {
        dist_sym + 1
      } else {
        let eb = (dist_sym - 2) >> 1
        if eb > 24 {
          return 2
        }
        if br_bits < eb {
          if br_pos + 4 <= br_end {
            br_buf = br_buf |
              (@buf.read_uint32_le(br_data, br_pos).to_uint64() << br_bits)
            br_pos += 4
            br_bits += 32
          } else {
            br.buf = br_buf
            br.bits = br_bits
            br.pos = br_pos
            @core.vp8l_br_fill_slow(br)
            br_buf = br.buf
            br_bits = br.bits
            br_pos = br.pos
          }
        }
        if br_bits < eb {
          return 1
        }
        let extra = (br_buf & ((1UL << eb) - 1UL)).to_int()
        br_buf = br_buf >> eb
        br_bits -= eb
        ((2 + (dist_sym & 1)) << eb) + extra + 1
      }
      let dist = @core.vp8l_plane_code_to_dist(width, dist_code)
      if pos + length > total || dist > pos {
        return 2
      }
      let src_base = pos - dist
      if dist == 1 {
        let v = alpha.unsafe_get(src_base)
        let end_pos = pos + length
        while pos < end_pos {
          alpha.unsafe_set(pos, v)
          pos += 1
        }
      } else if dist >= length {
        alpha.unsafe_blit(pos, alpha, src_base, length)
        pos += length
      } else {
        for k = 0; k < length; k = k + 1 {
          alpha.unsafe_set(pos + k, alpha.unsafe_get(src_base + k))
        }
        pos += length
      }
    } else {
      return 2
    }
  }
  br.buf = br_buf
  br.bits = br_bits
  br.pos = br_pos
  0
}

///|
/// Applies in-place ALPH predictor filtering (`0..3`) to the decoded `alpha` plane.
pub fn vp8l_apply_alpha_filter(
  alpha : FixedArray[Byte],
  width : Int32,
  height : Int32,
  filter : Int32,
) -> Unit {
  let total = width * height
  if width > 0 && height > 0 && filter >= 1 && filter <= 3 {
    let mut prev_x = alpha.unsafe_get(0).to_int()
    for x = 1; x < width; x = x + 1 {
      prev_x = (alpha.unsafe_get(x).to_int() + prev_x) & 0xff
      alpha.unsafe_set(x, prev_x.to_byte())
    }
    match filter {
      1 =>
        // Horizontal filter
        for y = 1; y < height; y = y + 1 {
          let row = y * width
          let mut px = (
              alpha.unsafe_get(row).to_int() +
              alpha.unsafe_get(row - width).to_int()
            ) &
            0xff
          alpha.unsafe_set(row, px.to_byte())
          for x = 1; x < width; x = x + 1 {
            px = (alpha.unsafe_get(row + x).to_int() + px) & 0xff
            alpha.unsafe_set(row + x, px.to_byte())
          }
        }
      2 =>
        // Vertical filter
        for idx = width; idx < total; idx = idx + 1 {
          alpha.unsafe_set(
            idx,
            ((
              alpha.unsafe_get(idx).to_int() +
              alpha.unsafe_get(idx - width).to_int()
            ) &
            0xff).to_byte(),
          )
        }
      _ =>
        // Gradient filter
        for y = 1; y < height; y = y + 1 {
          let row = y * width
          let prev = row - width
          let mut tl = alpha.unsafe_get(prev).to_int()
          let mut l = (alpha.unsafe_get(row).to_int() + tl) & 0xff
          alpha.unsafe_set(row, l.to_byte())
          for x = 1; x < width; x = x + 1 {
            let t = alpha.unsafe_get(prev + x).to_int()
            let pred = @core.vp8l_clamp_u8_i32(l + t - tl).reinterpret_as_int()
            let cur = (alpha.unsafe_get(row + x).to_int() + pred) & 0xff
            alpha.unsafe_set(row + x, cur.to_byte())
            l = cur
            tl = t
          }
        }
    }
  }
}

///|
/// Collects VP8L LZ77 literals, color-cache hits, and backward matches along with symbol histograms.
pub fn vp8l_lz77_collect(
  pixels : FixedArray[UInt32],
  width : Int32,
  height : Int32,
  effort : Int32,
  use_cache : Bool,
  cache_bits : Int32,
  head : FixedArray[Int32],
  hbase : Int32,
  chain : FixedArray[Int32],
  color_cache : FixedArray[UInt32],
  cache_valid : FixedArray[Byte],
  tok_sym : FixedArray[Int32],
  tok_val : FixedArray[UInt32],
  tok_ds : FixedArray[Int32],
  tok_de : FixedArray[Int32],
  freq_g : FixedArray[Int32],
  freq_r : FixedArray[Int32],
  freq_b : FixedArray[Int32],
  freq_a : FixedArray[Int32],
  freq_d : FixedArray[Int32],
) -> Int32 {
  let total = width * height
  let cache_size = if use_cache { 1 << cache_bits } else { 0 }
  let cache_shift = 32 - cache_bits
  if use_cache {
    for i = 0; i < cache_size; i = i + 1 {
      cache_valid.unsafe_set(i, b'\x00')
    }
  }
  let max_chain = match effort {
    0 => 0
    1 => 4
    2 => 8
    3 => 16
    4 => 32
    _ => 64
  }
  let mut num_toks = 0
  let mut pos = 0
  while pos < total {
    let mut best_len = 1
    let mut best_dist = 0
    if max_chain > 0 && pos + 2 < total {
      let p0 = pixels.unsafe_get(pos)
      let p1 = pixels.unsafe_get(pos + 1)
      let h = @core.vp8l_hash_pair(p0, p1)
      let max_l = if pos + @core.VP8L_MAX_MATCH < total {
        @core.VP8L_MAX_MATCH
      } else {
        total - pos
      }
      if pos > 0 && pixels.unsafe_get(pos - 1) == p0 {
        let mut rlen = 1
        while rlen < max_l && pixels.unsafe_get(pos + rlen) == p0 {
          rlen += 1
        }
        if rlen >= 2 {
          best_len = rlen
          best_dist = 1
        }
      }
      if width > 1 && pos >= width && best_len < @core.VP8L_MAX_MATCH {
        let up = pos - width
        if pixels.unsafe_get(up) == p0 && pixels.unsafe_get(up + 1) == p1 {
          let mut rlen2 = 2
          while rlen2 < max_l &&
                pixels.unsafe_get(up + rlen2) == pixels.unsafe_get(pos + rlen2) {
            rlen2 += 1
          }
          if rlen2 > best_len {
            best_len = rlen2
            best_dist = width
          }
        }
      }
      if width > 2 && pos >= width - 1 && best_len < @core.VP8L_MAX_MATCH {
        let up_r = pos - width + 1
        if pixels.unsafe_get(up_r) == p0 && pixels.unsafe_get(up_r + 1) == p1 {
          let mut rlen_r = 2
          while rlen_r < max_l &&
                pixels.unsafe_get(up_r + rlen_r) ==
                pixels.unsafe_get(pos + rlen_r) {
            rlen_r += 1
          }
          if rlen_r > best_len {
            best_len = rlen_r
            best_dist = width - 1
          }
        }
      }
      if width > 1 && pos >= width + 1 && best_len < @core.VP8L_MAX_MATCH {
        let up_l = pos - width - 1
        if pixels.unsafe_get(up_l) == p0 && pixels.unsafe_get(up_l + 1) == p1 {
          let mut rlen_l = 2
          while rlen_l < max_l &&
                pixels.unsafe_get(up_l + rlen_l) ==
                pixels.unsafe_get(pos + rlen_l) {
            rlen_l += 1
          }
          if rlen_l > best_len {
            best_len = rlen_l
            best_dist = width + 1
          }
        }
      }
      if best_len < 64 && best_len < max_l {
        let mut mpos = head.unsafe_get(h) - hbase
        let mut steps = 0
        let min_pos = if pos >= @core.VP8L_WINDOW_SIZE {
          pos - (@core.VP8L_WINDOW_SIZE - 1)
        } else {
          0
        }
        while mpos >= min_pos && steps < max_chain {
          let dist = pos - mpos
          if dist > 0 &&
            pixels.unsafe_get(mpos + best_len) ==
            pixels.unsafe_get(pos + best_len) &&
            pixels.unsafe_get(mpos) == p0 &&
            pixels.unsafe_get(mpos + 1) == p1 {
            let mut mlen = 2
            while mlen < max_l &&
                  pixels.unsafe_get(mpos + mlen) ==
                  pixels.unsafe_get(pos + mlen) {
              mlen += 1
            }
            if mlen > best_len && (mlen >= 3 || (mlen == 2 && dist <= 120)) {
              best_len = mlen
              best_dist = dist
              if best_len >= 128 || best_len >= max_l {
                break
              }
            }
          }
          mpos = chain.unsafe_get(mpos & @core.VP8L_WINDOW_MASK) - hbase
          steps += 1
        }
      }
      chain.unsafe_set(pos & @core.VP8L_WINDOW_MASK, head.unsafe_get(h))
      head.unsafe_set(h, hbase + pos)
    }
    if best_len >= 2 && best_dist > 0 {
      let lcode = @core.vp8l_prefix_code_of(best_len)
      let l_eb = @core.vp8l_prefix_eb_of(lcode)
      let l_ex = @core.vp8l_prefix_extra_of(best_len, lcode, l_eb)
      let pcode = @core.vp8l_dist_to_plane_code(width, best_dist)
      let dcode = @core.vp8l_prefix_code_of(pcode)
      let d_eb = @core.vp8l_prefix_eb_of(dcode)
      let d_ex = @core.vp8l_prefix_extra_of(pcode, dcode, d_eb)
      let sym = 256 + lcode
      tok_sym.unsafe_set(num_toks, sym)
      tok_val.unsafe_set(num_toks, l_ex.reinterpret_as_uint())
      tok_ds.unsafe_set(num_toks, dcode)
      tok_de.unsafe_set(num_toks, d_ex)
      freq_g.unsafe_set(sym, freq_g.unsafe_get(sym) + 1)
      freq_d.unsafe_set(dcode, freq_d.unsafe_get(dcode) + 1)
      num_toks += 1
      if use_cache {
        if best_dist == 1 {
          let v = pixels.unsafe_get(pos)
          let ch = ((@core.VP8L_CACHE_HASH_MUL * v) >> cache_shift).reinterpret_as_int()
          color_cache.unsafe_set(ch, v)
          cache_valid.unsafe_set(ch, b'\x01')
        } else {
          for k = 0; k < best_len; k = k + 1 {
            let v = pixels.unsafe_get(pos + k)
            let ch = ((@core.VP8L_CACHE_HASH_MUL * v) >> cache_shift).reinterpret_as_int()
            color_cache.unsafe_set(ch, v)
            cache_valid.unsafe_set(ch, b'\x01')
          }
        }
      }
      let advance = best_len
      if max_chain > 8 && advance <= 8 {
        let mut k = 1
        while k < advance && pos + k + 2 < total {
          let h = @core.vp8l_hash_pair(
            pixels.unsafe_get(pos + k),
            pixels.unsafe_get(pos + k + 1),
          )
          chain.unsafe_set(
            (pos + k) & @core.VP8L_WINDOW_MASK,
            head.unsafe_get(h),
          )
          head.unsafe_set(h, hbase + pos + k)
          k += 1
        }
      }
      pos += advance
    } else {
      let argb = pixels.unsafe_get(pos)
      let mut emitted_cache = false
      if use_cache {
        let ch = ((@core.VP8L_CACHE_HASH_MUL * argb) >> cache_shift).reinterpret_as_int()
        if cache_valid.unsafe_get(ch) != b'\x00' &&
          color_cache.unsafe_get(ch) == argb {
          let sym = 280 + ch
          tok_sym.unsafe_set(num_toks, sym)
          freq_g.unsafe_set(sym, freq_g.unsafe_get(sym) + 1)
          num_toks += 1
          emitted_cache = true
        } else {
          color_cache.unsafe_set(ch, argb)
          cache_valid.unsafe_set(ch, b'\x01')
        }
      }
      if !emitted_cache {
        let a = (argb >> 24).reinterpret_as_int()
        let r = ((argb >> 16) & 0xffU).reinterpret_as_int()
        let g = ((argb >> 8) & 0xffU).reinterpret_as_int()
        let b = (argb & 0xffU).reinterpret_as_int()
        tok_sym.unsafe_set(num_toks, g)
        tok_val.unsafe_set(num_toks, argb)
        freq_g.unsafe_set(g, freq_g.unsafe_get(g) + 1)
        freq_r.unsafe_set(r, freq_r.unsafe_get(r) + 1)
        freq_b.unsafe_set(b, freq_b.unsafe_get(b) + 1)
        freq_a.unsafe_set(a, freq_a.unsafe_get(a) + 1)
        num_toks += 1
      }
      pos += 1
    }
  }
  num_toks
}

///|
/// Packs interleaved RGB or RGBA input rows into ARGB words and returns whether alpha is non-opaque.
pub fn vp8l_rgb_to_argb(
  pixels : FixedArray[Byte],
  src_stride : Int32,
  is_rgba : Bool,
  width : Int32,
  height : Int32,
  argb : FixedArray[UInt32],
) -> Bool {
  let mut has_alpha = false
  if is_rgba {
    for y = 0; y < height; y = y + 1 {
      let srow = y * src_stride
      let drow = y * width
      for x = 0; x < width; x = x + 1 {
        let o = srow + x * 4
        let r = pixels.unsafe_get(o).to_uint()
        let g = pixels.unsafe_get(o + 1).to_uint()
        let b = pixels.unsafe_get(o + 2).to_uint()
        let a = pixels.unsafe_get(o + 3).to_uint()
        if a != 0xffU {
          has_alpha = true
        }
        argb.unsafe_set(drow + x, (a << 24) | (r << 16) | (g << 8) | b)
      }
    }
  } else {
    for y = 0; y < height; y = y + 1 {
      let srow = y * src_stride
      let drow = y * width
      for x = 0; x < width; x = x + 1 {
        let o = srow + x * 3
        let r = pixels.unsafe_get(o).to_uint()
        let g = pixels.unsafe_get(o + 1).to_uint()
        let b = pixels.unsafe_get(o + 2).to_uint()
        argb.unsafe_set(drow + x, 0xff00_0000U | (r << 16) | (g << 8) | b)
      }
    }
  }
  has_alpha
}

///|
/// Applies the VP8 loop filter across one macroblock row in `y_cache`, `u_cache`, and `v_cache`.
pub fn vp8_filter_mb_row_with(
  y_cache : FixedArray[Byte],
  u_cache : FixedArray[Byte],
  v_cache : FixedArray[Byte],
  row_lf : FixedArray[Int32],
  lf_params : FixedArray[Int32],
  mb_w : Int32,
  mby : Int32,
  y_stride : Int32,
  uv_stride : Int32,
  simple : Bool,
  filter_h_edge : (
    FixedArray[Byte],
    Int32,
    Int32,
    Int32,
    Bool,
    Int32,
    Int32,
    Int32,
  ) -> Unit,
  filter_v_edge : (
    FixedArray[Byte],
    Int32,
    Int32,
    Int32,
    Bool,
    Int32,
    Int32,
    Int32,
  ) -> Unit,
  simple_filter_h_edge : (FixedArray[Byte], Int32, Int32, Int32) -> Unit,
  simple_filter_v_edge : (FixedArray[Byte], Int32, Int32, Int32) -> Unit,
) -> Unit {
  let extra_y = 8
  let extra_uv = 5
  for mbx in 0..<mb_w {
    let meta = row_lf.unsafe_get(mbx * 2)
    let seg = meta & 3
    let is_b = (meta >> 2) & 1
    let do_sub = row_lf.unsafe_get(mbx * 2 + 1) != 0
    let p_off = (seg * 2 + is_b) * 5
    let fl = lf_params.unsafe_get(p_off)
    if fl == 0 {
      continue
    }
    let interior = lf_params.unsafe_get(p_off + 1)
    let hev = lf_params.unsafe_get(p_off + 2)
    let mb_edge = lf_params.unsafe_get(p_off + 3)
    let sub_edge = lf_params.unsafe_get(p_off + 4)
    let x_y = mbx * 16 + 8
    let x_uv = mbx * 8 + 8
    if mbx > 0 {
      if simple {
        simple_filter_h_edge(
          y_cache,
          extra_y * y_stride + x_y,
          y_stride,
          mb_edge,
        )
      } else {
        filter_h_edge(
          y_cache,
          extra_y * y_stride + x_y,
          y_stride,
          16,
          true,
          hev,
          interior,
          mb_edge,
        )
        filter_h_edge(
          u_cache,
          extra_uv * uv_stride + x_uv,
          uv_stride,
          8,
          true,
          hev,
          interior,
          mb_edge,
        )
        filter_h_edge(
          v_cache,
          extra_uv * uv_stride + x_uv,
          uv_stride,
          8,
          true,
          hev,
          interior,
          mb_edge,
        )
      }
    }
    if do_sub {
      if simple {
        for sx in 1..<4 {
          simple_filter_h_edge(
            y_cache,
            extra_y * y_stride + x_y + sx * 4,
            y_stride,
            sub_edge,
          )
        }
      } else {
        for sx in 1..<4 {
          filter_h_edge(
            y_cache,
            extra_y * y_stride + x_y + sx * 4,
            y_stride,
            16,
            false,
            hev,
            interior,
            sub_edge,
          )
        }
        filter_h_edge(
          u_cache,
          extra_uv * uv_stride + x_uv + 4,
          uv_stride,
          8,
          false,
          hev,
          interior,
          sub_edge,
        )
        filter_h_edge(
          v_cache,
          extra_uv * uv_stride + x_uv + 4,
          uv_stride,
          8,
          false,
          hev,
          interior,
          sub_edge,
        )
      }
    }
    if mby > 0 {
      if simple {
        simple_filter_v_edge(
          y_cache,
          extra_y * y_stride + x_y,
          y_stride,
          mb_edge,
        )
      } else {
        filter_v_edge(
          y_cache,
          extra_y * y_stride + x_y,
          y_stride,
          16,
          true,
          hev,
          interior,
          mb_edge,
        )
        filter_v_edge(
          u_cache,
          extra_uv * uv_stride + x_uv,
          uv_stride,
          8,
          true,
          hev,
          interior,
          mb_edge,
        )
        filter_v_edge(
          v_cache,
          extra_uv * uv_stride + x_uv,
          uv_stride,
          8,
          true,
          hev,
          interior,
          mb_edge,
        )
      }
    }
    if do_sub {
      if simple {
        for sy in 1..<4 {
          simple_filter_v_edge(
            y_cache,
            (extra_y + sy * 4) * y_stride + x_y,
            y_stride,
            sub_edge,
          )
        }
      } else {
        for sy in 1..<4 {
          filter_v_edge(
            y_cache,
            (extra_y + sy * 4) * y_stride + x_y,
            y_stride,
            16,
            false,
            hev,
            interior,
            sub_edge,
          )
        }
        filter_v_edge(
          u_cache,
          (extra_uv + 4) * uv_stride + x_uv,
          uv_stride,
          8,
          false,
          hev,
          interior,
          sub_edge,
        )
        filter_v_edge(
          v_cache,
          (extra_uv + 4) * uv_stride + x_uv,
          uv_stride,
          8,
          false,
          hev,
          interior,
          sub_edge,
        )
      }
    }
  }
}

///|
fn load_y_border(
  y_work : FixedArray[Byte],
  y_top : FixedArray[Byte],
  y_left : FixedArray[Byte],
  mbx : Int32,
  mby : Int32,
  mb_w : Int32,
) -> Unit {
  if mby == 0 {
    y_work.fill(b'\x7f', start=0, end=@core.BPS)
  } else {
    let top_off = mbx * 16
    y_work.unsafe_blit(1, y_top, top_off, 16)
    if mbx + 1 == mb_w {
      y_work.fill(y_top.unsafe_get(top_off + 15), start=17, end=@core.BPS)
    } else {
      let rem = y_top.length() - (top_off + 16)
      let copy_n = if rem < 15 { rem } else { 15 }
      if copy_n > 0 {
        y_work.unsafe_blit(17, y_top, top_off + 16, copy_n)
      }
    }
  }
  for k in 17..<21 {
    let v = y_work.unsafe_get(k)
    y_work.unsafe_set(4 * @core.BPS + k, v)
    y_work.unsafe_set(8 * @core.BPS + k, v)
    y_work.unsafe_set(12 * @core.BPS + k, v)
  }
  if mbx == 0 {
    for r in 0..<16 {
      y_work.unsafe_set((r + 1) * @core.BPS, b'\x81')
    }
    y_work.unsafe_set(0, if mby == 0 { b'\x7f' } else { b'\x81' })
  } else {
    for r in 0..<16 {
      y_work.unsafe_set((r + 1) * @core.BPS, y_left.unsafe_get(r + 1))
    }
    y_work.unsafe_set(0, if mby == 0 { b'\x7f' } else { y_left.unsafe_get(0) })
  }
}

///|
fn load_uv_border(
  work : FixedArray[Byte],
  top : FixedArray[Byte],
  left : FixedArray[Byte],
  mbx : Int32,
  mby : Int32,
) -> Unit {
  if mby == 0 {
    work.fill(b'\x7f', start=0, end=@core.BPS)
  } else {
    work.unsafe_blit(1, top, mbx * 8, 8)
  }
  if mbx == 0 {
    for r in 0..<8 {
      work.unsafe_set((r + 1) * @core.BPS, b'\x81')
    }
    work.unsafe_set(0, if mby == 0 { b'\x7f' } else { b'\x81' })
  } else {
    for r in 0..<8 {
      work.unsafe_set((r + 1) * @core.BPS, left.unsafe_get(r + 1))
    }
    work.unsafe_set(0, if mby == 0 { b'\x7f' } else { left.unsafe_get(0) })
  }
}

///|
let k_fixed_i16 : ReadOnlyArray[Int32] = [663, 872, 919, 919]

///|
let k_fixed_uv : ReadOnlyArray[Int32] = [302, 439, 642, 984]

///|
/// Encodes one VP8 macroblock using caller-supplied scratch arrays and DSP callbacks.
pub fn vp8_encode_mb_with(
  mbx : Int32,
  mby : Int32,
  mb_w : Int32,
  try_i4 : Bool,
  effort : Int32,
  lambda_i16 : Int32,
  lambda_i4 : Int32,
  y_in : FixedArray[Byte],
  u_in : FixedArray[Byte],
  v_in : FixedArray[Byte],
  y_stride : Int32,
  uv_stride : Int32,
  y_top : FixedArray[Byte],
  u_top : FixedArray[Byte],
  v_top : FixedArray[Byte],
  y_left : FixedArray[Byte],
  u_left : FixedArray[Byte],
  v_left : FixedArray[Byte],
  m_y1 : @core.QuantMatrix,
  m_y2 : @core.QuantMatrix,
  m_uv : @core.QuantMatrix,
  y2_q : FixedArray[Int32],
  y_q_blocks : FixedArray[Int32],
  y_i4_q_blocks : FixedArray[Int32],
  uv_q_blocks : FixedArray[Int32],
  y1_nz : FixedArray[Int32],
  y_i4_nz : FixedArray[Int32],
  uv_nz : FixedArray[Int32],
  y_i4_bmodes : FixedArray[Int32],
  mb_res : FixedArray[Int32],
  y_work : FixedArray[Byte],
  y_best : FixedArray[Byte],
  y_i4_work : FixedArray[Byte],
  u_work : FixedArray[Byte],
  v_work : FixedArray[Byte],
  dct_tmp : FixedArray[Int32],
  dq_tmp : FixedArray[Int32],
  y_dc_in : FixedArray[Int32],
  y2_dct : FixedArray[Int32],
  y2_dq : FixedArray[Int32],
  y_dq_blocks : FixedArray[Int32],
  uv_dq_blocks : FixedArray[Int32],
  pred16x16 : (Int32, FixedArray[Byte], Int32, Int32, Bool, Bool) -> Unit,
  sse16x16 : (FixedArray[Byte], Int32, Int32, FixedArray[Byte], Int32, Int32) -> Int32,
  pred8x8 : (Int32, FixedArray[Byte], Int32, Int32, Bool, Bool) -> Unit,
  sse8x8 : (FixedArray[Byte], Int32, Int32, FixedArray[Byte], Int32, Int32) -> Int32,
  fdct4x4 : (
    FixedArray[Byte],
    Int32,
    Int32,
    FixedArray[Byte],
    Int32,
    Int32,
    FixedArray[Int32],
    Int32,
  ) -> Unit,
  quantize_block : (
    FixedArray[Int32],
    Int32,
    @core.QuantMatrix,
    FixedArray[Int32],
    Int32,
    FixedArray[Int32],
    Int32,
  ) -> Int32,
  idct4x4_add : (FixedArray[Int32], Int32, FixedArray[Byte], Int32, Int32) -> Unit,
  idct4x4_dc_add : (Int32, FixedArray[Byte], Int32, Int32) -> Unit,
) -> Unit {
  let y_src_off = mby * 16 * y_stride + mbx * 16
  let uv_src_off = mby * 8 * uv_stride + mbx * 8
  let has_top = mby > 0
  let has_left = mbx > 0
  load_y_border(y_work, y_top, y_left, mbx, mby, mb_w)
  let mut best_i16_mode = 0
  let mut best_i16_score = 0x7FFF_FFFF
  let mut last_i16_m = -1
  for m in 0..<4 {
    if (m == 1 && !has_top) ||
      (m == 2 && !has_left) ||
      (m == 3 && (!has_left || !has_top)) {
      continue
    }
    pred16x16(m, y_work, @core.BPS + 1, @core.BPS, has_top, has_left)
    last_i16_m = m
    let d = sse16x16(
      y_in,
      y_src_off,
      y_stride,
      y_work,
      @core.BPS + 1,
      @core.BPS,
    )
    let score = d + ((k_fixed_i16.unsafe_get(m) * lambda_i16) >> 10)
    if score < best_i16_score {
      best_i16_score = score
      best_i16_mode = m
    }
  }
  if best_i16_mode != last_i16_m {
    pred16x16(
      best_i16_mode,
      y_work,
      @core.BPS + 1,
      @core.BPS,
      has_top,
      has_left,
    )
  }
  y_best.unsafe_blit(0, y_work, 0, 17 * @core.BPS)
  let mut y1_ac_mask = 0
  for by in 0..<4 {
    for bx in 0..<4 {
      let i = by * 4 + bx
      let blk_off = @core.BPS + 1 + by * 4 * @core.BPS + bx * 4
      let src_blk = y_src_off + by * 4 * y_stride + bx * 4
      fdct4x4(y_in, src_blk, y_stride, y_work, blk_off, @core.BPS, dct_tmp, 0)
      y_dc_in.unsafe_set(i, dct_tmp.unsafe_get(0))
      dct_tmp.unsafe_set(0, 0)
      let ac_nz = quantize_block(
        dct_tmp,
        0,
        m_y1,
        y_q_blocks,
        i * 16,
        y_dq_blocks,
        i * 16,
      )
      y1_nz.unsafe_set(i, ac_nz)
      if ac_nz > 0 {
        y1_ac_mask = y1_ac_mask | (1 << i)
      }
    }
  }
  @core.fwht4x4(y_dc_in, y2_dct)
  let y2_nz = quantize_block(y2_dct, 0, m_y2, y2_q, 0, y2_dq, 0)
  if y2_nz > 0 {
    @core.iwht4x4(y2_dq, y_dq_blocks)
  }
  if y2_nz > 0 || y1_ac_mask != 0 {
    for by in 0..<4 {
      for bx in 0..<4 {
        let i = by * 4 + bx
        let blk_off = @core.BPS + 1 + by * 4 * @core.BPS + bx * 4
        if ((y1_ac_mask >> i) & 1) != 0 {
          idct4x4_add(y_dq_blocks, i * 16, y_best, blk_off, @core.BPS)
        } else if y2_nz > 0 {
          let dc0 = y_dq_blocks.unsafe_get(i * 16)
          if dc0 != 0 {
            idct4x4_dc_add(dc0, y_best, blk_off, @core.BPS)
          }
        }
      }
    }
  }
  let mut chosen_ymode = best_i16_mode
  if try_i4 {
    let i16_sse = sse16x16(
      y_in,
      y_src_off,
      y_stride,
      y_best,
      @core.BPS + 1,
      @core.BPS,
    )
    let i16_rd = i16_sse + lambda_i16
    y_i4_work.unsafe_blit(0, y_work, 0, 17 * @core.BPS)
    let mut i4_rd_total = 0
    let max_m = if effort >= 4 { 10 } else { 4 }
    for by in 0..<4 {
      for bx in 0..<4 {
        let i = by * 4 + bx
        let blk_off = @core.BPS + 1 + by * 4 * @core.BPS + bx * 4
        let src_blk = y_src_off + by * 4 * y_stride + bx * 4
        let mut bm_best = 0
        let mut bm_best_score = 0x7FFF_FFFF
        for bm in 0..<max_m {
          @core.pred4x4(bm, y_i4_work, blk_off, @core.BPS)
          let d = @core.sse4x4(
            y_in,
            src_blk,
            y_stride,
            y_i4_work,
            blk_off,
            @core.BPS,
          )
          let sc = d + ((120 * lambda_i4) >> 4)
          if sc < bm_best_score {
            bm_best_score = sc
            bm_best = bm
          }
        }
        @core.pred4x4(bm_best, y_i4_work, blk_off, @core.BPS)
        fdct4x4(
          y_in,
          src_blk,
          y_stride,
          y_i4_work,
          blk_off,
          @core.BPS,
          dct_tmp,
          0,
        )
        let nz = quantize_block(
          dct_tmp,
          0,
          m_y1,
          y_i4_q_blocks,
          i * 16,
          dq_tmp,
          0,
        )
        y_i4_nz.unsafe_set(i, nz)
        if nz > 1 {
          idct4x4_add(dq_tmp, 0, y_i4_work, blk_off, @core.BPS)
        } else if nz == 1 {
          let dc0 = dq_tmp.unsafe_get(0)
          if dc0 != 0 {
            idct4x4_dc_add(dc0, y_i4_work, blk_off, @core.BPS)
          }
        }
        y_i4_bmodes.unsafe_set(i, bm_best)
        i4_rd_total += @core.sse4x4(
            y_in,
            src_blk,
            y_stride,
            y_i4_work,
            blk_off,
            @core.BPS,
          ) +
          nz * lambda_i4
      }
    }
    if i4_rd_total < i16_rd {
      chosen_ymode = 4
      y_best.unsafe_blit(0, y_i4_work, 0, 17 * @core.BPS)
    }
  }
  y_left.unsafe_set(0, y_top.unsafe_get(mbx * 16 + 15))
  for r in 0..<16 {
    y_left.unsafe_set(r + 1, y_best.unsafe_get((r + 1) * @core.BPS + 16))
  }
  y_top.unsafe_blit(mbx * 16, y_best, 16 * @core.BPS + 1, 16)
  load_uv_border(u_work, u_top, u_left, mbx, mby)
  load_uv_border(v_work, v_top, v_left, mbx, mby)
  let mut best_uv_mode = 0
  let mut best_uv_score = 0x7FFF_FFFF
  let mut last_uv_m = -1
  for m in 0..<4 {
    if (m == 1 && !has_top) ||
      (m == 2 && !has_left) ||
      (m == 3 && (!has_left || !has_top)) {
      continue
    }
    pred8x8(m, u_work, @core.BPS + 1, @core.BPS, has_top, has_left)
    pred8x8(m, v_work, @core.BPS + 1, @core.BPS, has_top, has_left)
    last_uv_m = m
    let d = sse8x8(
        u_in,
        uv_src_off,
        uv_stride,
        u_work,
        @core.BPS + 1,
        @core.BPS,
      ) +
      sse8x8(v_in, uv_src_off, uv_stride, v_work, @core.BPS + 1, @core.BPS)
    let score = d + ((k_fixed_uv.unsafe_get(m) * lambda_i4) >> 4)
    if score < best_uv_score {
      best_uv_score = score
      best_uv_mode = m
    }
  }
  if best_uv_mode != last_uv_m {
    pred8x8(best_uv_mode, u_work, @core.BPS + 1, @core.BPS, has_top, has_left)
    pred8x8(best_uv_mode, v_work, @core.BPS + 1, @core.BPS, has_top, has_left)
  }
  for sub in 0..<4 {
    let bx = (sub & 1) * 4
    let by = (sub >> 1) * 4
    let blk_off = @core.BPS + 1 + by * @core.BPS + bx
    let src_blk = uv_src_off + by * uv_stride + bx
    let u_off = sub * 16
    let v_off = (4 + sub) * 16
    fdct4x4(u_in, src_blk, uv_stride, u_work, blk_off, @core.BPS, dct_tmp, 0)
    let unz = quantize_block(
      dct_tmp, 0, m_uv, uv_q_blocks, u_off, uv_dq_blocks, u_off,
    )
    uv_nz.unsafe_set(sub, unz)
    if unz > 1 {
      idct4x4_add(uv_dq_blocks, u_off, u_work, blk_off, @core.BPS)
    } else if unz == 1 {
      let dc0 = uv_dq_blocks.unsafe_get(u_off)
      if dc0 != 0 {
        idct4x4_dc_add(dc0, u_work, blk_off, @core.BPS)
      }
    }
    fdct4x4(v_in, src_blk, uv_stride, v_work, blk_off, @core.BPS, dct_tmp, 0)
    let vnz = quantize_block(
      dct_tmp, 0, m_uv, uv_q_blocks, v_off, uv_dq_blocks, v_off,
    )
    uv_nz.unsafe_set(4 + sub, vnz)
    if vnz > 1 {
      idct4x4_add(uv_dq_blocks, v_off, v_work, blk_off, @core.BPS)
    } else if vnz == 1 {
      let dc0 = uv_dq_blocks.unsafe_get(v_off)
      if dc0 != 0 {
        idct4x4_dc_add(dc0, v_work, blk_off, @core.BPS)
      }
    }
  }
  u_left.unsafe_set(0, u_top.unsafe_get(mbx * 8 + 7))
  v_left.unsafe_set(0, v_top.unsafe_get(mbx * 8 + 7))
  for r in 0..<8 {
    u_left.unsafe_set(r + 1, u_work.unsafe_get((r + 1) * @core.BPS + 8))
    v_left.unsafe_set(r + 1, v_work.unsafe_get((r + 1) * @core.BPS + 8))
  }
  u_top.unsafe_blit(mbx * 8, u_work, 8 * @core.BPS + 1, 8)
  v_top.unsafe_blit(mbx * 8, v_work, 8 * @core.BPS + 1, 8)
  mb_res.unsafe_set(0, chosen_ymode)
  mb_res.unsafe_set(1, best_uv_mode)
  mb_res.unsafe_set(2, y2_nz)
  mb_res.unsafe_set(3, y1_ac_mask)
}

///|
/// Decodes and reconstructs one VP8 macroblock, returning 1 if non-zero, 0 if skipped, or -1 on EOF.
pub fn vp8_decode_mb_with(
  dec : @core.BoolDecoder,
  probs : FixedArray[Int32],
  dq_params : FixedArray[Int32],
  y_mode : Int32,
  uv_mode : Int32,
  coeffs_skipped : Bool,
  has_top : Bool,
  has_left : Bool,
  tnz_off : Int32,
  top_nz : FixedArray[Int32],
  left_nz : FixedArray[Int32],
  bmodes : FixedArray[Int32],
  coeffs : FixedArray[Int32],
  y2_dc : FixedArray[Int32],
  y_cache : FixedArray[Byte],
  y_base : Int32,
  y_stride : Int32,
  u_cache : FixedArray[Byte],
  v_cache : FixedArray[Byte],
  uv_base : Int32,
  uv_stride : Int32,
  read_coeffs : (
    @core.BoolDecoder,
    FixedArray[Int32],
    Int32,
    Int32,
    Int32,
    Int32,
    Int32,
    FixedArray[Int32],
    Int32,
  ) -> Int32,
  pred16x16 : (Int32, FixedArray[Byte], Int32, Int32, Bool, Bool) -> Unit,
  pred8x8 : (Int32, FixedArray[Byte], Int32, Int32, Bool, Bool) -> Unit,
  idct4x4_add : (FixedArray[Int32], Int32, FixedArray[Byte], Int32, Int32) -> Unit,
  idct4x4_dc_add : (Int32, FixedArray[Byte], Int32, Int32) -> Unit,
) -> Int32 {
  let mut nz_y = 0
  let mut nz_uv = 0
  if coeffs_skipped {
    for k in 0..<8 {
      top_nz.unsafe_set(tnz_off + k, 0)
      left_nz.unsafe_set(k, 0)
    }
    if y_mode != 4 {
      top_nz.unsafe_set(tnz_off + 8, 0)
      left_nz.unsafe_set(8, 0)
    }
  } else {
    let has_y2 = y_mode != 4
    let (y_plane_base, first_y) = if has_y2 {
      y2_dc.fill(0, start=0, end=16)
      let cplx = top_nz.unsafe_get(tnz_off + 8) + left_nz.unsafe_get(8)
      let y2_nz = read_coeffs(
        dec,
        probs,
        1 * 17 * 33,
        0,
        cplx,
        dq_params.unsafe_get(2),
        dq_params.unsafe_get(3),
        y2_dc,
        0,
      )
      let y2_ctx = if y2_nz > 0 { 1 } else { 0 }
      top_nz.unsafe_set(tnz_off + 8, y2_ctx)
      left_nz.unsafe_set(8, y2_ctx)
      if y2_nz > 1 {
        @core.iwht4x4(y2_dc, coeffs)
      } else if y2_nz == 1 {
        let dc0 = (y2_dc.unsafe_get(0) + 3) >> 3
        if dc0 != 0 {
          for k in 0..<16 {
            coeffs.unsafe_set(k * 16, dc0)
          }
        }
      }
      (0, 1)
    } else {
      (3 * 17 * 33, 0)
    }
    let y_dq_dc = dq_params.unsafe_get(0)
    let y_dq_ac = dq_params.unsafe_get(1)
    for by in 0..<4 {
      let mut lctx = left_nz.unsafe_get(by)
      for bx in 0..<4 {
        let i = by * 4 + bx
        let cplx = top_nz.unsafe_get(tnz_off + bx) + lctx
        let nz = read_coeffs(
          dec,
          probs,
          y_plane_base,
          first_y,
          cplx,
          y_dq_dc,
          y_dq_ac,
          coeffs,
          i * 16,
        )
        let code = if nz > 3 {
          3
        } else if nz > 1 {
          2
        } else if coeffs.unsafe_get(i * 16) != 0 {
          1
        } else {
          0
        }
        nz_y = nz_y | (code << (i * 2))
        let c = if nz > first_y { 1 } else { 0 }
        lctx = c
        top_nz.unsafe_set(tnz_off + bx, c)
      }
      left_nz.unsafe_set(by, lctx)
    }
    let uv_dq_dc = dq_params.unsafe_get(4)
    let uv_dq_ac = dq_params.unsafe_get(5)
    let uv_plane_base = 2 * 17 * 33
    for ch in 0..<2 {
      let t_base = tnz_off + 4 + ch * 2
      let l_base = 4 + ch * 2
      let blk_base = 16 + ch * 4
      let shift_base = ch * 4
      for cy in 0..<2 {
        let mut lctx = left_nz.unsafe_get(l_base + cy)
        for cx in 0..<2 {
          let sub = cy * 2 + cx
          let cplx = top_nz.unsafe_get(t_base + cx) + lctx
          let nz = read_coeffs(
            dec,
            probs,
            uv_plane_base,
            0,
            cplx,
            uv_dq_dc,
            uv_dq_ac,
            coeffs,
            (blk_base + sub) * 16,
          )
          let code = if nz > 3 {
            3
          } else if nz > 1 {
            2
          } else if coeffs.unsafe_get((blk_base + sub) * 16) != 0 {
            1
          } else {
            0
          }
          nz_uv = nz_uv | (code << ((shift_base + sub) * 2))
          let c = if nz > 0 { 1 } else { 0 }
          lctx = c
          top_nz.unsafe_set(t_base + cx, c)
        }
        left_nz.unsafe_set(l_base + cy, lctx)
      }
    }
    if dec.eof {
      return -1
    }
  }
  if y_mode != 4 {
    pred16x16(y_mode, y_cache, y_base, y_stride, has_top, has_left)
    if nz_y != 0 {
      for by in 0..<4 {
        for bx in 0..<4 {
          let i = by * 4 + bx
          let code = (nz_y >> (i * 2)) & 3
          if code == 0 {
            continue
          }
          let dst_off = y_base + by * 4 * y_stride + bx * 4
          if code == 1 {
            idct4x4_dc_add(
              coeffs.unsafe_get(i * 16),
              y_cache,
              dst_off,
              y_stride,
            )
            coeffs.unsafe_set(i * 16, 0)
          } else {
            idct4x4_add(coeffs, i * 16, y_cache, dst_off, y_stride)
            coeffs.fill(0, start=i * 16, end=i * 16 + 16)
          }
        }
      }
    }
  } else {
    for by in 0..<4 {
      for bx in 0..<4 {
        let i = by * 4 + bx
        let dst_off = y_base + by * 4 * y_stride + bx * 4
        @core.pred4x4(bmodes.unsafe_get(i), y_cache, dst_off, y_stride)
        let code = (nz_y >> (i * 2)) & 3
        if code == 1 {
          idct4x4_dc_add(coeffs.unsafe_get(i * 16), y_cache, dst_off, y_stride)
          coeffs.unsafe_set(i * 16, 0)
        } else if code >= 2 {
          idct4x4_add(coeffs, i * 16, y_cache, dst_off, y_stride)
          coeffs.fill(0, start=i * 16, end=i * 16 + 16)
        }
      }
    }
  }
  pred8x8(uv_mode, u_cache, uv_base, uv_stride, has_top, has_left)
  pred8x8(uv_mode, v_cache, uv_base, uv_stride, has_top, has_left)
  if nz_uv != 0 {
    for sub in 0..<4 {
      let bx = (sub & 1) * 4
      let by = (sub >> 1) * 4
      let dst_off = uv_base + by * uv_stride + bx
      let u_code = (nz_uv >> (sub * 2)) & 3
      if u_code == 1 {
        idct4x4_dc_add(
          coeffs.unsafe_get((16 + sub) * 16),
          u_cache,
          dst_off,
          uv_stride,
        )
        coeffs.unsafe_set((16 + sub) * 16, 0)
      } else if u_code >= 2 {
        idct4x4_add(coeffs, (16 + sub) * 16, u_cache, dst_off, uv_stride)
        coeffs.fill(0, start=(16 + sub) * 16, end=(16 + sub) * 16 + 16)
      }
      let v_code = (nz_uv >> ((4 + sub) * 2)) & 3
      if v_code == 1 {
        idct4x4_dc_add(
          coeffs.unsafe_get((20 + sub) * 16),
          v_cache,
          dst_off,
          uv_stride,
        )
        coeffs.unsafe_set((20 + sub) * 16, 0)
      } else if v_code >= 2 {
        idct4x4_add(coeffs, (20 + sub) * 16, v_cache, dst_off, uv_stride)
        coeffs.fill(0, start=(20 + sub) * 16, end=(20 + sub) * 16 + 16)
      }
    }
  }
  if (nz_y | nz_uv) != 0 {
    1
  } else {
    0
  }
}

///|
/// Applies forward VP8L spatial prediction across image rows using span callbacks.
pub fn vp8l_enc_apply_predictor_with(
  src : FixedArray[UInt32],
  dst : FixedArray[UInt32],
  width : Int32,
  height : Int32,
  bits : Int32,
  txsize : Int32,
  modes : FixedArray[UInt32],
  mode0_span : (FixedArray[UInt32], FixedArray[UInt32], Int32, Int32, Int32) -> Unit,
  mode1_span : (FixedArray[UInt32], FixedArray[UInt32], Int32, Int32, Int32) -> Unit,
  mode2_span : (
    FixedArray[UInt32],
    FixedArray[UInt32],
    Int32,
    Int32,
    Int32,
    Int32,
  ) -> Unit,
  mode7_span : (
    FixedArray[UInt32],
    FixedArray[UInt32],
    Int32,
    Int32,
    Int32,
    Int32,
  ) -> Unit,
  mode11_span : (
    FixedArray[UInt32],
    FixedArray[UInt32],
    Int32,
    Int32,
    Int32,
    Int32,
  ) -> Unit,
  mode12_span : (
    FixedArray[UInt32],
    FixedArray[UInt32],
    Int32,
    Int32,
    Int32,
    Int32,
  ) -> Unit,
) -> Unit {
  if width <= 0 || height <= 0 {
    return
  }
  dst.unsafe_set(0, @core.vp8l_sub_pixels(src.unsafe_get(0), 0xFF00_0000U))
  mode1_span(src, dst, 0, 1, width)
  let tile_w = 1 << bits
  for y = 1; y < height; y = y + 1 {
    let row = y * width
    let prev = (y - 1) * width
    let trow = (y >> bits) * txsize
    dst.unsafe_set(
      row,
      @core.vp8l_sub_pixels(src.unsafe_get(row), src.unsafe_get(prev)),
    )
    let mut x = 1
    while x < width {
      let mode = ((modes.unsafe_get(trow + (x >> bits)) >> 8) & 0x0FU).reinterpret_as_int()
      let raw_end = ((x >> bits) + 1) * tile_w
      let block_end = if raw_end > width { width } else { raw_end }
      match mode {
        0 => {
          mode0_span(src, dst, row, x, block_end)
          x = block_end
        }
        1 => {
          mode1_span(src, dst, row, x, block_end)
          x = block_end
        }
        2 => {
          mode2_span(src, dst, row, prev, x, block_end)
          x = block_end
        }
        7 => {
          mode7_span(src, dst, row, prev, x, block_end)
          x = block_end
        }
        11 => {
          mode11_span(src, dst, row, prev, x, block_end)
          x = block_end
        }
        12 => {
          mode12_span(src, dst, row, prev, x, block_end)
          x = block_end
        }
        _ => {
          let mut left = src.unsafe_get(row + x - 1)
          let mut tl = src.unsafe_get(prev + x - 1)
          while x < block_end {
            let cur = src.unsafe_get(row + x)
            let top = src.unsafe_get(prev + x)
            let tr = if x + 1 < width {
              src.unsafe_get(prev + x + 1)
            } else {
              src.unsafe_get(row)
            }
            let pred = @core.vp8l_predictor(mode, left, top, tl, tr)
            dst.unsafe_set(row + x, @core.vp8l_sub_pixels(cur, pred))
            left = cur
            tl = top
            x += 1
          }
        }
      }
    }
  }
}

///|
/// Serializes collected VP8L entropy tokens into pre-reserved `out_buf`, updating `st_i32` (`[out_pos, used]`) and `st_u64` (`[acc]`).
pub fn vp8l_write_tokens(
  num_toks : Int32,
  tok_sym : FixedArray[Int32],
  tok_val : FixedArray[UInt32],
  tok_ds : FixedArray[Int32],
  tok_de : FixedArray[Int32],
  len_g : FixedArray[Int32],
  code_g : FixedArray[UInt32],
  len_r : FixedArray[Int32],
  code_r : FixedArray[UInt32],
  len_b : FixedArray[Int32],
  code_b : FixedArray[UInt32],
  len_a : FixedArray[Int32],
  code_a : FixedArray[UInt32],
  len_d : FixedArray[Int32],
  code_d : FixedArray[UInt32],
  out_buf : FixedArray[Byte],
  st_i32 : FixedArray[Int32],
  st_u64 : FixedArray[UInt64],
) -> Unit {
  let mut out_pos = st_i32.unsafe_get(0)
  let mut used = st_i32.unsafe_get(1)
  let mut acc = st_u64.unsafe_get(0)
  for t in 0..<num_toks {
    let sym = tok_sym.unsafe_get(t)
    acc = acc | (code_g.unsafe_get(sym).to_uint64() << used)
    used += len_g.unsafe_get(sym)
    if used >= 32 {
      @buf.fixedarray_write_uint32_le(out_buf, out_pos, acc.to_uint())
      out_pos += 4
      acc = acc >> 32
      used -= 32
    }
    if sym < 256 {
      let argb = tok_val.unsafe_get(t)
      let r = ((argb >> 16) & 0xffU).reinterpret_as_int()
      let b = (argb & 0xffU).reinterpret_as_int()
      let a = (argb >> 24).reinterpret_as_int()
      acc = acc | (code_r.unsafe_get(r).to_uint64() << used)
      used += len_r.unsafe_get(r)
      acc = acc | (code_b.unsafe_get(b).to_uint64() << used)
      used += len_b.unsafe_get(b)
      if used >= 32 {
        @buf.fixedarray_write_uint32_le(out_buf, out_pos, acc.to_uint())
        out_pos += 4
        acc = acc >> 32
        used -= 32
      }
      acc = acc | (code_a.unsafe_get(a).to_uint64() << used)
      used += len_a.unsafe_get(a)
      if used >= 32 {
        @buf.fixedarray_write_uint32_le(out_buf, out_pos, acc.to_uint())
        out_pos += 4
        acc = acc >> 32
        used -= 32
      }
    } else if sym < 280 {
      let lcode = sym - 256
      if lcode >= 4 {
        let l_eb = (lcode - 2) >> 1
        acc = acc |
          ((tok_val.unsafe_get(t).to_uint64() & ((1UL << l_eb) - 1UL)) << used)
        used += l_eb
      }
      let dcode = tok_ds.unsafe_get(t)
      acc = acc | (code_d.unsafe_get(dcode).to_uint64() << used)
      used += len_d.unsafe_get(dcode)
      if used >= 32 {
        @buf.fixedarray_write_uint32_le(out_buf, out_pos, acc.to_uint())
        out_pos += 4
        acc = acc >> 32
        used -= 32
      }
      if dcode >= 4 {
        let d_eb = (dcode - 2) >> 1
        acc = acc |
          (
            (
              tok_de.unsafe_get(t).reinterpret_as_uint().to_uint64() &
              ((1UL << d_eb) - 1UL)
            ) <<
            used
          )
        used += d_eb
        if used >= 32 {
          @buf.fixedarray_write_uint32_le(out_buf, out_pos, acc.to_uint())
          out_pos += 4
          acc = acc >> 32
          used -= 32
        }
      }
    }
  }
  st_i32.unsafe_set(0, out_pos)
  st_i32.unsafe_set(1, used)
  st_u64.unsafe_set(0, acc)
}

///|
/// Decodes a multi-Huffman-group VP8L pixel stream using flattened group tables and metadata.
pub fn vp8l_decode_multi_group(
  br : @core.Vp8lBitReader,
  cur_width : Int32,
  packed_total : Int32,
  use_color_cache : Bool,
  cache_shift : Int32,
  color_cache_size : Int32,
  color_cache : FixedArray[UInt32],
  pixels : FixedArray[UInt32],
  huffman_bits : Int32,
  huff_xsize : Int32,
  huff_image : FixedArray[UInt32],
  tbl_flat : FixedArray[Int32],
  grp_meta : FixedArray[Int32],
) -> Int32 {
  let br_data = br.data
  let br_end = br.end
  let mut br_buf = br.buf
  let mut br_bits = br.bits
  let mut br_pos = br.pos
  let mask = (1 << huffman_bits) - 1
  let mut pos = 0
  let mut x = 0
  let mut y = 0
  let mut cur_meta = 0
  while pos < packed_total {
    if (x & mask) == 0 {
      let tid = ((
        huff_image.unsafe_get(
          (y >> huffman_bits) * huff_xsize + (x >> huffman_bits),
        ) >>
        8
      ) &
      0xffffU).reinterpret_as_int()
      cur_meta = tid * 15
    }
    let sym = if grp_meta.unsafe_get(cur_meta + 1) != 0 {
      grp_meta.unsafe_get(cur_meta + 2)
    } else {
      if br_bits < 15 {
        if br_pos + 4 <= br_end {
          br_buf = br_buf |
            (@buf.read_uint32_le(br_data, br_pos).to_uint64() << br_bits)
          br_pos += 4
          br_bits += 32
        } else {
          br.buf = br_buf
          br.bits = br_bits
          br.pos = br_pos
          @core.vp8l_br_fill_slow(br)
          br_buf = br.buf
          br_bits = br.bits
          br_pos = br.pos
        }
      }
      let off = grp_meta.unsafe_get(cur_meta)
      let mut entry = tbl_flat.unsafe_get(off + (br_buf & 0x1FFUL).to_int())
      if entry < 0 {
        let s_bits = (entry >> 16) & 0xFF
        let base = entry & 0xFFFF
        let sub_idx = (br_buf >> @core.HUFF_ROOT_BITS).to_int() &
          ((1 << s_bits) - 1)
        entry = tbl_flat.unsafe_get(off + base + sub_idx)
      }
      let len = entry >> 16
      if len == 0 {
        return 2
      }
      if br_bits < len {
        return 1
      }
      br_buf = br_buf >> len
      br_bits -= len
      entry & 0xFFFF
    }
    if sym < 256 {
      if grp_meta.unsafe_get(cur_meta + 4) == 0 ||
        grp_meta.unsafe_get(cur_meta + 7) == 0 ||
        grp_meta.unsafe_get(cur_meta + 10) == 0 {
        if br_bits < 45 {
          if br_bits < 56 && br_pos + 8 <= br_end {
            br_buf = br_buf | (@buf.read_uint64_le(br_data, br_pos) << br_bits)
            br_pos += (63 - br_bits) >> 3
            br_bits = br_bits | 56
          } else {
            br.buf = br_buf
            br.bits = br_bits
            br.pos = br_pos
            @core.vp8l_br_fill_slow(br)
            br_buf = br.buf
            br_bits = br.bits
            br_pos = br.pos
          }
        }
      }
      let r = if grp_meta.unsafe_get(cur_meta + 4) != 0 {
        grp_meta.unsafe_get(cur_meta + 5).reinterpret_as_uint()
      } else {
        if br_bits < 15 {
          if br_pos + 4 <= br_end {
            br_buf = br_buf |
              (@buf.read_uint32_le(br_data, br_pos).to_uint64() << br_bits)
            br_pos += 4
            br_bits += 32
          } else {
            br.buf = br_buf
            br.bits = br_bits
            br.pos = br_pos
            @core.vp8l_br_fill_slow(br)
            br_buf = br.buf
            br_bits = br.bits
            br_pos = br.pos
          }
        }
        let off = grp_meta.unsafe_get(cur_meta + 3)
        let mut entry = tbl_flat.unsafe_get(off + (br_buf & 0x1FFUL).to_int())
        if entry < 0 {
          let s_bits = (entry >> 16) & 0xFF
          let base = entry & 0xFFFF
          let sub_idx = (br_buf >> @core.HUFF_ROOT_BITS).to_int() &
            ((1 << s_bits) - 1)
          entry = tbl_flat.unsafe_get(off + base + sub_idx)
        }
        let len = entry >> 16
        if len == 0 {
          return 2
        }
        if br_bits < len {
          return 1
        }
        br_buf = br_buf >> len
        br_bits -= len
        (entry & 0xFFFF).reinterpret_as_uint()
      }
      let b = if grp_meta.unsafe_get(cur_meta + 7) != 0 {
        grp_meta.unsafe_get(cur_meta + 8).reinterpret_as_uint()
      } else {
        if br_bits < 15 {
          if br_pos + 4 <= br_end {
            br_buf = br_buf |
              (@buf.read_uint32_le(br_data, br_pos).to_uint64() << br_bits)
            br_pos += 4
            br_bits += 32
          } else {
            br.buf = br_buf
            br.bits = br_bits
            br.pos = br_pos
            @core.vp8l_br_fill_slow(br)
            br_buf = br.buf
            br_bits = br.bits
            br_pos = br.pos
          }
        }
        let off = grp_meta.unsafe_get(cur_meta + 6)
        let mut entry = tbl_flat.unsafe_get(off + (br_buf & 0x1FFUL).to_int())
        if entry < 0 {
          let s_bits = (entry >> 16) & 0xFF
          let base = entry & 0xFFFF
          let sub_idx = (br_buf >> @core.HUFF_ROOT_BITS).to_int() &
            ((1 << s_bits) - 1)
          entry = tbl_flat.unsafe_get(off + base + sub_idx)
        }
        let len = entry >> 16
        if len == 0 {
          return 2
        }
        if br_bits < len {
          return 1
        }
        br_buf = br_buf >> len
        br_bits -= len
        (entry & 0xFFFF).reinterpret_as_uint()
      }
      let a = if grp_meta.unsafe_get(cur_meta + 10) != 0 {
        grp_meta.unsafe_get(cur_meta + 11).reinterpret_as_uint()
      } else {
        if br_bits < 15 {
          if br_pos + 4 <= br_end {
            br_buf = br_buf |
              (@buf.read_uint32_le(br_data, br_pos).to_uint64() << br_bits)
            br_pos += 4
            br_bits += 32
          } else {
            br.buf = br_buf
            br.bits = br_bits
            br.pos = br_pos
            @core.vp8l_br_fill_slow(br)
            br_buf = br.buf
            br_bits = br.bits
            br_pos = br.pos
          }
        }
        let off = grp_meta.unsafe_get(cur_meta + 9)
        let mut entry = tbl_flat.unsafe_get(off + (br_buf & 0x1FFUL).to_int())
        if entry < 0 {
          let s_bits = (entry >> 16) & 0xFF
          let base = entry & 0xFFFF
          let sub_idx = (br_buf >> @core.HUFF_ROOT_BITS).to_int() &
            ((1 << s_bits) - 1)
          entry = tbl_flat.unsafe_get(off + base + sub_idx)
        }
        let len = entry >> 16
        if len == 0 {
          return 2
        }
        if br_bits < len {
          return 1
        }
        br_buf = br_buf >> len
        br_bits -= len
        (entry & 0xFFFF).reinterpret_as_uint()
      }
      let argb = (a << 24) | (r << 16) | (sym.reinterpret_as_uint() << 8) | b
      pixels.unsafe_set(pos, argb)
      pos += 1
      if use_color_cache {
        let ch = ((@core.VP8L_CACHE_HASH_MUL * argb) >> cache_shift).reinterpret_as_int()
        color_cache.unsafe_set(ch, argb)
      }
      x += 1
      if x == cur_width {
        x = 0
        y += 1
      }
    } else if sym < 280 {
      let lcode = sym - 256
      let length = if lcode < 4 {
        lcode + 1
      } else {
        let eb = (lcode - 2) >> 1
        if eb > 24 {
          return 2
        }
        if br_bits < eb {
          if br_pos + 4 <= br_end {
            br_buf = br_buf |
              (@buf.read_uint32_le(br_data, br_pos).to_uint64() << br_bits)
            br_pos += 4
            br_bits += 32
          } else {
            br.buf = br_buf
            br.bits = br_bits
            br.pos = br_pos
            @core.vp8l_br_fill_slow(br)
            br_buf = br.buf
            br_bits = br.bits
            br_pos = br.pos
          }
        }
        if br_bits < eb {
          return 1
        }
        let extra = (br_buf & ((1UL << eb) - 1UL)).to_int()
        br_buf = br_buf >> eb
        br_bits -= eb
        ((2 + (lcode & 1)) << eb) + extra + 1
      }
      let dist_sym = if grp_meta.unsafe_get(cur_meta + 13) != 0 {
        grp_meta.unsafe_get(cur_meta + 14)
      } else {
        if br_bits < 15 {
          if br_pos + 4 <= br_end {
            br_buf = br_buf |
              (@buf.read_uint32_le(br_data, br_pos).to_uint64() << br_bits)
            br_pos += 4
            br_bits += 32
          } else {
            br.buf = br_buf
            br.bits = br_bits
            br.pos = br_pos
            @core.vp8l_br_fill_slow(br)
            br_buf = br.buf
            br_bits = br.bits
            br_pos = br.pos
          }
        }
        let off = grp_meta.unsafe_get(cur_meta + 12)
        let mut entry = tbl_flat.unsafe_get(off + (br_buf & 0x1FFUL).to_int())
        if entry < 0 {
          let s_bits = (entry >> 16) & 0xFF
          let base = entry & 0xFFFF
          let sub_idx = (br_buf >> @core.HUFF_ROOT_BITS).to_int() &
            ((1 << s_bits) - 1)
          entry = tbl_flat.unsafe_get(off + base + sub_idx)
        }
        let len = entry >> 16
        if len == 0 {
          return 2
        }
        if br_bits < len {
          return 1
        }
        br_buf = br_buf >> len
        br_bits -= len
        entry & 0xFFFF
      }
      let dist_code = if dist_sym < 4 {
        dist_sym + 1
      } else {
        let eb = (dist_sym - 2) >> 1
        if eb > 24 {
          return 2
        }
        if br_bits < eb {
          if br_pos + 4 <= br_end {
            br_buf = br_buf |
              (@buf.read_uint32_le(br_data, br_pos).to_uint64() << br_bits)
            br_pos += 4
            br_bits += 32
          } else {
            br.buf = br_buf
            br.bits = br_bits
            br.pos = br_pos
            @core.vp8l_br_fill_slow(br)
            br_buf = br.buf
            br_bits = br.bits
            br_pos = br.pos
          }
        }
        if br_bits < eb {
          return 1
        }
        let extra = (br_buf & ((1UL << eb) - 1UL)).to_int()
        br_buf = br_buf >> eb
        br_bits -= eb
        ((2 + (dist_sym & 1)) << eb) + extra + 1
      }
      let dist = @core.vp8l_plane_code_to_dist(cur_width, dist_code)
      if pos + length > packed_total || dist > pos {
        return 2
      }
      let src_base = pos - dist
      if dist == 1 {
        let v = pixels.unsafe_get(src_base)
        for k = 0; k < length; k = k + 1 {
          pixels.unsafe_set(pos + k, v)
        }
        if use_color_cache {
          let ch = ((@core.VP8L_CACHE_HASH_MUL * v) >> cache_shift).reinterpret_as_int()
          color_cache.unsafe_set(ch, v)
        }
      } else if use_color_cache {
        for k = 0; k < length; k = k + 1 {
          let v = pixels.unsafe_get(src_base + k)
          pixels.unsafe_set(pos + k, v)
          let ch = ((@core.VP8L_CACHE_HASH_MUL * v) >> cache_shift).reinterpret_as_int()
          color_cache.unsafe_set(ch, v)
        }
      } else {
        for k = 0; k < length; k = k + 1 {
          pixels.unsafe_set(pos + k, pixels.unsafe_get(src_base + k))
        }
      }
      pos += length
      if pos < packed_total {
        let old_tx = x >> huffman_bits
        let old_ty = y >> huffman_bits
        if x + length < cur_width {
          x += length
        } else {
          x = pos % cur_width
          y = pos / cur_width
        }
        let new_tx = x >> huffman_bits
        let new_ty = y >> huffman_bits
        if new_ty != old_ty || new_tx != old_tx {
          let tid = ((huff_image.unsafe_get(new_ty * huff_xsize + new_tx) >> 8) &
          0xffffU).reinterpret_as_int()
          cur_meta = tid * 15
        }
      }
    } else {
      let cidx = sym - 280
      if cidx >= color_cache_size {
        return 2
      }
      pixels.unsafe_set(pos, color_cache.unsafe_get(cidx))
      pos += 1
      x += 1
      if x == cur_width {
        x = 0
        y += 1
      }
    }
  }
  br.buf = br_buf
  br.bits = br_bits
  br.pos = br_pos
  0
}

///|
/// Computes the even-aligned dirty RGBA bounding box relative to `prev`, updates `prev` in place, and writes `{fx, fy, fw, fh}` to `res4`.
pub fn anim_diff_bbox_rgba(
  pixels : FixedArray[Byte],
  prev : FixedArray[Byte],
  w : Int32,
  h : Int32,
  res4 : FixedArray[Int32],
) -> Unit {
  let mut min_x = w
  let mut min_y = h
  let mut max_x = -1
  let mut max_y = -1
  let row_bytes = w * 4
  for y = 0; y < h; y = y + 1 {
    let row_off = y * row_bytes
    let mut row_diff = false
    let mut o = row_off
    for x = 0; x < min_x; x = x + 1 {
      if @buf.fixedarray_read_uint32_le(pixels, o) !=
        @buf.fixedarray_read_uint32_le(prev, o) {
        min_x = x
        if x > max_x {
          max_x = x
        }
        row_diff = true
        break
      }
      o += 4
    }
    if max_x < 0 {
      continue
    }
    let mut rx = w - 1
    let mut ro = row_off + rx * 4
    while rx > max_x {
      if @buf.fixedarray_read_uint32_le(pixels, ro) !=
        @buf.fixedarray_read_uint32_le(prev, ro) {
        max_x = rx
        row_diff = true
        break
      }
      rx -= 1
      ro -= 4
    }
    if !row_diff {
      let mut mo = row_off + min_x * 4
      for x = min_x; x <= max_x; x = x + 1 {
        if @buf.fixedarray_read_uint32_le(pixels, mo) !=
          @buf.fixedarray_read_uint32_le(prev, mo) {
          row_diff = true
          break
        }
        mo += 4
      }
    }
    if row_diff {
      if y < min_y {
        min_y = y
      }
      max_y = y
    }
  }
  if max_x >= 0 {
    let fx = min_x & -2
    let fy = min_y & -2
    let fw = max_x - fx + 1
    let fh = max_y - fy + 1
    for y = fy; y < fy + fh; y = y + 1 {
      prev.unsafe_blit((y * w + fx) * 4, pixels, (y * w + fx) * 4, fw * 4)
    }
    res4.unsafe_set(0, fx)
    res4.unsafe_set(1, fy)
    res4.unsafe_set(2, fw)
    res4.unsafe_set(3, fh)
  } else {
    res4.unsafe_set(0, 0)
    res4.unsafe_set(1, 0)
    res4.unsafe_set(2, 0)
    res4.unsafe_set(3, 0)
  }
}

///|
/// Alpha-blends a decoded RGBA subframe `src` (`fw`×`fh`) over `canvas` (`cw`) at `(fx, fy)`.
pub fn anim_blend_rect(
  src : FixedArray[Byte],
  canvas : FixedArray[Byte],
  cw : Int32,
  fx : Int32,
  fy : Int32,
  fw : Int32,
  fh : Int32,
  dst_is_rgba : Bool,
) -> Unit {
  if dst_is_rgba {
    for r in 0..<fh {
      let mut sp = r * fw * 4
      let mut dp = ((fy + r) * cw + fx) * 4
      for _x in 0..<fw {
        let sa = src.unsafe_get(sp + 3).to_int()
        if sa == 255 {
          canvas.unsafe_blit(dp, src, sp, 4)
        } else if sa > 0 {
          let da = canvas.unsafe_get(dp + 3).to_int()
          let inv_sa = 255 - sa
          let da_scaled = (da * inv_sa + 127) / 255
          let out_a = sa + da_scaled
          if out_a == 0 {
            canvas.unsafe_set(dp, b'\x00')
            canvas.unsafe_set(dp + 1, b'\x00')
            canvas.unsafe_set(dp + 2, b'\x00')
            canvas.unsafe_set(dp + 3, b'\x00')
          } else {
            let half = out_a / 2
            canvas.unsafe_set(
              dp,
              ((
                src.unsafe_get(sp).to_int() * sa +
                canvas.unsafe_get(dp).to_int() * da_scaled +
                half
              ) /
              out_a).to_byte(),
            )
            canvas.unsafe_set(
              dp + 1,
              ((
                src.unsafe_get(sp + 1).to_int() * sa +
                canvas.unsafe_get(dp + 1).to_int() * da_scaled +
                half
              ) /
              out_a).to_byte(),
            )
            canvas.unsafe_set(
              dp + 2,
              ((
                src.unsafe_get(sp + 2).to_int() * sa +
                canvas.unsafe_get(dp + 2).to_int() * da_scaled +
                half
              ) /
              out_a).to_byte(),
            )
            canvas.unsafe_set(dp + 3, out_a.to_byte())
          }
        }
        sp += 4
        dp += 4
      }
    }
  } else {
    for r in 0..<fh {
      let mut sp = r * fw * 4
      let mut dp = ((fy + r) * cw + fx) * 3
      for _x in 0..<fw {
        let a = src.unsafe_get(sp + 3).to_int()
        if a == 255 {
          canvas.unsafe_set(dp, src.unsafe_get(sp))
          canvas.unsafe_set(dp + 1, src.unsafe_get(sp + 1))
          canvas.unsafe_set(dp + 2, src.unsafe_get(sp + 2))
        } else if a > 0 {
          let inv_a = 255 - a
          canvas.unsafe_set(
            dp,
            ((
              src.unsafe_get(sp).to_int() * a +
              canvas.unsafe_get(dp).to_int() * inv_a +
              127
            ) /
            255).to_byte(),
          )
          canvas.unsafe_set(
            dp + 1,
            ((
              src.unsafe_get(sp + 1).to_int() * a +
              canvas.unsafe_get(dp + 1).to_int() * inv_a +
              127
            ) /
            255).to_byte(),
          )
          canvas.unsafe_set(
            dp + 2,
            ((
              src.unsafe_get(sp + 2).to_int() * a +
              canvas.unsafe_get(dp + 2).to_int() * inv_a +
              127
            ) /
            255).to_byte(),
          )
        }
        sp += 4
        dp += 3
      }
    }
  }
}
