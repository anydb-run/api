///|
#inline
fn clamp_u8(v : Int32) -> Byte {
  if v <= 0 {
    b'\x00'
  } else if v >= 255 {
    b'\xFF'
  } else {
    v.to_byte()
  }
}

///|
#inline
fn rgb_to_y(r : Int32, g : Int32, b : Int32) -> Byte {
  let y = (16839 * r + 33059 * g + 6420 * b + (16 << 16) + (1 << 15)) >> 16
  clamp_u8(y)
}

///|
/// Iterates rows of a YUV420 frame and invokes `row_fn` with fancy upsampling offsets.
pub fn yuv420_to_rgb_full(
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
  row_fn : (
    FixedArray[Byte],
    Int32,
    FixedArray[Byte],
    Int32,
    Int32,
    FixedArray[Byte],
    Int32,
    Int32,
    FixedArray[Byte],
    Int32,
    Int32,
    Bool,
  ) -> Unit,
) -> Unit {
  if w <= 0 || h <= 0 {
    return
  }
  let uv_h = (h + 1) >> 1
  for r = 0; r < h; r = r + 1 {
    let cy = r >> 1
    let uv_main = cy * uv_stride
    let uv_other = if r == 0 || r == h - 1 {
      uv_main
    } else if (r & 1) == 0 {
      (cy - 1) * uv_stride
    } else if cy + 1 < uv_h {
      (cy + 1) * uv_stride
    } else {
      uv_main
    }
    row_fn(
      y_plane,
      r * y_stride,
      u_plane,
      uv_main,
      uv_other,
      v_plane,
      uv_main,
      uv_other,
      dst,
      r * dst_stride,
      w,
      is_rgba,
    )
  }
}

///|
#inline
fn rgb4_to_u(r4 : Int32, g4 : Int32, b4 : Int32) -> Byte {
  let u = (-9719 * r4 - 19081 * g4 + 28800 * b4 + (128 << 18) + (1 << 17)) >> 18
  clamp_u8(u)
}

///|
#inline
fn rgb4_to_v(r4 : Int32, g4 : Int32, b4 : Int32) -> Byte {
  let v = (28800 * r4 - 24116 * g4 - 4684 * b4 + (128 << 18) + (1 << 17)) >> 18
  clamp_u8(v)
}

///|
/// Scalar tail handler for pairs of RGB/RGBA rows to YUV420.
#inline
pub fn rgb_to_yuv420_pair_tail(
  src : FixedArray[Byte],
  row_off0 : Int32,
  row_off1 : Int32,
  bpp : Int32,
  x_start : Int32,
  w : Int32,
  y_plane : FixedArray[Byte],
  y_off0 : Int32,
  y_off1 : Int32,
  u_plane : FixedArray[Byte],
  v_plane : FixedArray[Byte],
  uv_off : Int32,
) -> Unit {
  let step2 = bpp * 2
  let mut x = x_start
  let mut p00 = row_off0 + x * bpp
  let mut p10 = row_off1 + x * bpp
  let mut uv_x = uv_off + (x >> 1)
  while x + 2 <= w {
    let p01 = p00 + bpp
    let p11 = p10 + bpp
    let r00 = src.unsafe_get(p00).to_int()
    let g00 = src.unsafe_get(p00 + 1).to_int()
    let b00 = src.unsafe_get(p00 + 2).to_int()
    let r01 = src.unsafe_get(p01).to_int()
    let g01 = src.unsafe_get(p01 + 1).to_int()
    let b01 = src.unsafe_get(p01 + 2).to_int()
    let r10 = src.unsafe_get(p10).to_int()
    let g10 = src.unsafe_get(p10 + 1).to_int()
    let b10 = src.unsafe_get(p10 + 2).to_int()
    let r11 = src.unsafe_get(p11).to_int()
    let g11 = src.unsafe_get(p11 + 1).to_int()
    let b11 = src.unsafe_get(p11 + 2).to_int()
    y_plane.unsafe_set(y_off0 + x, rgb_to_y(r00, g00, b00))
    y_plane.unsafe_set(y_off0 + x + 1, rgb_to_y(r01, g01, b01))
    y_plane.unsafe_set(y_off1 + x, rgb_to_y(r10, g10, b10))
    y_plane.unsafe_set(y_off1 + x + 1, rgb_to_y(r11, g11, b11))
    let r4 = r00 + r01 + r10 + r11
    let g4 = g00 + g01 + g10 + g11
    let b4 = b00 + b01 + b10 + b11
    u_plane.unsafe_set(uv_x, rgb4_to_u(r4, g4, b4))
    v_plane.unsafe_set(uv_x, rgb4_to_v(r4, g4, b4))
    p00 += step2
    p10 += step2
    uv_x += 1
    x += 2
  }
  if x < w {
    let r00 = src.unsafe_get(p00).to_int()
    let g00 = src.unsafe_get(p00 + 1).to_int()
    let b00 = src.unsafe_get(p00 + 2).to_int()
    let r10 = src.unsafe_get(p10).to_int()
    let g10 = src.unsafe_get(p10 + 1).to_int()
    let b10 = src.unsafe_get(p10 + 2).to_int()
    y_plane.unsafe_set(y_off0 + x, rgb_to_y(r00, g00, b00))
    y_plane.unsafe_set(y_off1 + x, rgb_to_y(r10, g10, b10))
    let r4 = (r00 + r10) * 2
    let g4 = (g00 + g10) * 2
    let b4 = (b00 + b10) * 2
    u_plane.unsafe_set(uv_x, rgb4_to_u(r4, g4, b4))
    v_plane.unsafe_set(uv_x, rgb4_to_v(r4, g4, b4))
  }
}

///|
/// Handles odd bottom row and macroblock edge padding for RGB/RGBA -> YUV420 conversion.
pub fn rgb_to_yuv420_tail_rows(
  src : FixedArray[Byte],
  src_stride : Int32,
  is_rgba : Bool,
  w : Int32,
  h : Int32,
  pair_rows : Int32,
  y_plane : FixedArray[Byte],
  y_stride : Int32,
  u_plane : FixedArray[Byte],
  v_plane : FixedArray[Byte],
  uv_stride : Int32,
) -> Unit {
  if w <= 0 || h <= 0 {
    return
  }
  if (h & 1) != 0 {
    let bpp = if is_rgba { 4 } else { 3 }
    let step2 = bpp * 2
    let sy = h - 1
    let row_off = sy * src_stride
    let y_off = sy * y_stride
    let uv_off_last = pair_rows * uv_stride
    let mut x = 0
    let mut p0 = row_off
    let mut uv_x = uv_off_last
    while x + 2 <= w {
      let p1 = p0 + bpp
      let r0 = src.unsafe_get(p0).to_int()
      let g0 = src.unsafe_get(p0 + 1).to_int()
      let b0 = src.unsafe_get(p0 + 2).to_int()
      let r1 = src.unsafe_get(p1).to_int()
      let g1 = src.unsafe_get(p1 + 1).to_int()
      let b1 = src.unsafe_get(p1 + 2).to_int()
      y_plane.unsafe_set(y_off + x, rgb_to_y(r0, g0, b0))
      y_plane.unsafe_set(y_off + x + 1, rgb_to_y(r1, g1, b1))
      let r4 = (r0 + r1) * 2
      let g4 = (g0 + g1) * 2
      let b4 = (b0 + b1) * 2
      u_plane.unsafe_set(uv_x, rgb4_to_u(r4, g4, b4))
      v_plane.unsafe_set(uv_x, rgb4_to_v(r4, g4, b4))
      p0 += step2
      uv_x += 1
      x += 2
    }
    if x < w {
      let r0 = src.unsafe_get(p0).to_int()
      let g0 = src.unsafe_get(p0 + 1).to_int()
      let b0 = src.unsafe_get(p0 + 2).to_int()
      y_plane.unsafe_set(y_off + x, rgb_to_y(r0, g0, b0))
      let r4 = r0 * 4
      let g4 = g0 * 4
      let b4 = b0 * 4
      u_plane.unsafe_set(uv_x, rgb4_to_u(r4, g4, b4))
      v_plane.unsafe_set(uv_x, rgb4_to_v(r4, g4, b4))
    }
  }
  if w < y_stride {
    let mut row = 0
    for _ in 0..<h {
      let last = y_plane.unsafe_get(row + w - 1)
      for x in w..<y_stride {
        y_plane.unsafe_set(row + x, last)
      }
      row += y_stride
    }
  }
  let mb_h = (h + 15) / 16
  let last_y_row = (h - 1) * y_stride
  for y in h..<(mb_h * 16) {
    y_plane.unsafe_blit(y * y_stride, y_plane, last_y_row, y_stride)
  }
  let uv_w = (w + 1) / 2
  let uv_h = (h + 1) / 2
  if uv_w < uv_stride {
    let mut row = 0
    for _ in 0..<uv_h {
      let lu = u_plane.unsafe_get(row + uv_w - 1)
      let lv = v_plane.unsafe_get(row + uv_w - 1)
      for x in uv_w..<uv_stride {
        u_plane.unsafe_set(row + x, lu)
        v_plane.unsafe_set(row + x, lv)
      }
      row += uv_stride
    }
  }
  let last_uv_row = (uv_h - 1) * uv_stride
  for y in uv_h..<(mb_h * 8) {
    u_plane.unsafe_blit(y * uv_stride, u_plane, last_uv_row, uv_stride)
    v_plane.unsafe_blit(y * uv_stride, v_plane, last_uv_row, uv_stride)
  }
}

///|
let yuv_y_lut : ReadOnlyArray[Int32] = ReadOnlyArray::makei(256, y => {
  (y * 19077) >> 8
})

///|
let yuv_rv_lut : ReadOnlyArray[Int32] = ReadOnlyArray::makei(256, v => {
  ((v * 26149) >> 8) + 10342
})

///|
let yuv_gu_lut : ReadOnlyArray[Int32] = ReadOnlyArray::makei(256, u => {
  33284 - ((u * 6419) >> 8)
})

///|
let yuv_gv_lut : ReadOnlyArray[Int32] = ReadOnlyArray::makei(256, v => {
  -((v * 13320) >> 8)
})

///|
let yuv_bu_lut : ReadOnlyArray[Int32] = ReadOnlyArray::makei(256, u => {
  ((u * 33050) >> 8) + 6891
})

///|
let yuv_clip_lut : ReadOnlyArray[Byte] = ReadOnlyArray::makei(1024, i => {
  clamp_u8(i - 384)
})

///|
#inline
fn yuv_to_rgb_px(
  y : Int32,
  u : Int32,
  v : Int32,
  dst : FixedArray[Byte],
  off : Int32,
  is_rgba : Bool,
) -> Unit {
  let y0 = yuv_y_lut.unsafe_get(y)
  dst.unsafe_set(
    off,
    yuv_clip_lut.unsafe_get((y0 + yuv_rv_lut.unsafe_get(v)) >> 6),
  )
  dst.unsafe_set(
    off + 1,
    yuv_clip_lut.unsafe_get(
      (y0 + yuv_gu_lut.unsafe_get(u) + yuv_gv_lut.unsafe_get(v)) >> 6,
    ),
  )
  dst.unsafe_set(
    off + 2,
    yuv_clip_lut.unsafe_get((y0 + yuv_bu_lut.unsafe_get(u)) >> 6),
  )
  if is_rgba {
    dst.unsafe_set(off + 3, b'\xFF')
  }
}

///|
/// Converts a left or right edge YUV420 pixel using 3:1 vertical chroma blending.
#inline
pub fn yuv420_fancy_edge_px(
  y_buf : FixedArray[Byte],
  y_idx : Int32,
  u_buf : FixedArray[Byte],
  u_off_main : Int32,
  u_off_other : Int32,
  v_buf : FixedArray[Byte],
  v_off_main : Int32,
  v_off_other : Int32,
  uv_idx : Int32,
  dst : FixedArray[Byte],
  out_off : Int32,
  is_rgba : Bool,
) -> Unit {
  let um = u_buf.unsafe_get(u_off_main + uv_idx).to_int()
  let uo = u_buf.unsafe_get(u_off_other + uv_idx).to_int()
  let vm = v_buf.unsafe_get(v_off_main + uv_idx).to_int()
  let vo = v_buf.unsafe_get(v_off_other + uv_idx).to_int()
  yuv_to_rgb_px(
    y_buf.unsafe_get(y_idx).to_int(),
    (3 * um + uo + 2) >> 2,
    (3 * vm + vo + 2) >> 2,
    dst,
    out_off,
    is_rgba,
  )
}

///|
#inline
fn yuv420_fancy_row_tail_loop(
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
  x_start : Int32,
  w : Int32,
  bpp : Int32,
  uv_w : Int32,
  is_rgba : Bool,
) -> Unit {
  let step2 = bpp * 2
  let mut x = x_start
  let mut cx = (x_start - 1) >> 1
  let mut y_idx = y_off + x_start
  let mut out_off = dst_off + x_start * bpp
  if x + 1 < w {
    let mut u_a = u_buf.unsafe_get(u_off_main + cx).to_int() * 3 +
      u_buf.unsafe_get(u_off_other + cx).to_int()
    let mut v_a = v_buf.unsafe_get(v_off_main + cx).to_int() * 3 +
      v_buf.unsafe_get(v_off_other + cx).to_int()
    while x + 1 < w {
      let cx1 = cx + 1
      let u_b = u_buf.unsafe_get(u_off_main + cx1).to_int() * 3 +
        u_buf.unsafe_get(u_off_other + cx1).to_int()
      let v_b = v_buf.unsafe_get(v_off_main + cx1).to_int() * 3 +
        v_buf.unsafe_get(v_off_other + cx1).to_int()
      yuv_to_rgb_px(
        y_buf.unsafe_get(y_idx).to_int(),
        (u_a * 3 + u_b + 8) >> 4,
        (v_a * 3 + v_b + 8) >> 4,
        dst,
        out_off,
        is_rgba,
      )
      yuv_to_rgb_px(
        y_buf.unsafe_get(y_idx + 1).to_int(),
        (u_b * 3 + u_a + 8) >> 4,
        (v_b * 3 + v_a + 8) >> 4,
        dst,
        out_off + bpp,
        is_rgba,
      )
      u_a = u_b
      v_a = v_b
      cx = cx1
      y_idx += 2
      out_off += step2
      x += 2
    }
  }
  if x < w {
    yuv420_fancy_edge_px(
      y_buf,
      y_idx,
      u_buf,
      u_off_main,
      u_off_other,
      v_buf,
      v_off_main,
      v_off_other,
      uv_w - 1,
      dst,
      out_off,
      is_rgba,
    )
  }
}

///|
/// Scalar LUT tail loop for fancy chroma upsampled YUV420 -> RGB/RGBA conversion.
#inline
pub fn yuv420_fancy_row_tail(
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
  x_start : Int32,
  w : Int32,
  bpp : Int32,
  uv_w : Int32,
  is_rgba : Bool,
) -> Unit {
  if is_rgba {
    yuv420_fancy_row_tail_loop(
      y_buf, y_off, u_buf, u_off_main, u_off_other, v_buf, v_off_main, v_off_other,
      dst, dst_off, x_start, w, 4, uv_w, true,
    )
  } else {
    yuv420_fancy_row_tail_loop(
      y_buf, y_off, u_buf, u_off_main, u_off_other, v_buf, v_off_main, v_off_other,
      dst, dst_off, x_start, w, bpp, uv_w, false,
    )
  }
}
