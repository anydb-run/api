///|
test "clamp_byte and rgb_to_y basics" {
  assert_eq(@color.clamp_byte(-100), b'\x00')
  assert_eq(@color.clamp_byte(0), b'\x00')
  assert_eq(@color.clamp_byte(128), b'\x80')
  assert_eq(@color.clamp_byte(255), b'\xFF')
  assert_eq(@color.clamp_byte(999), b'\xFF')
  assert_eq(@color.rgb_to_y(0, 0, 0), b'\x10')
  assert_eq(@color.rgb_to_y(255, 255, 255), b'\xEB')
  // Pure green dominates luma in BT.601
  assert_true(@color.rgb_to_y(0, 255, 0) > @color.rgb_to_y(255, 0, 0))
  assert_true(@color.rgb_to_y(255, 0, 0) > @color.rgb_to_y(0, 0, 255))
}

///|
fn ref_clamp(v : Int32) -> Byte {
  if v <= 0 {
    b'\x00'
  } else if v >= 255 {
    b'\xFF'
  } else {
    v.to_byte()
  }
}

///|
fn ref_rgb_to_yuv(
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
  let bpp = if is_rgba { 4 } else { 3 }
  let pair_rows = h / 2
  for pr = 0; pr < pair_rows; pr = pr + 1 {
    let r0 = pr * 2
    let r1 = r0 + 1
    let mut x = 0
    while x + 1 < w {
      let o00 = r0 * src_stride + x * bpp
      let o01 = o00 + bpp
      let o10 = r1 * src_stride + x * bpp
      let o11 = o10 + bpp
      let r00 = src[o00].to_int()
      let g00 = src[o00 + 1].to_int()
      let b00 = src[o00 + 2].to_int()
      let r01 = src[o01].to_int()
      let g01 = src[o01 + 1].to_int()
      let b01 = src[o01 + 2].to_int()
      let r10 = src[o10].to_int()
      let g10 = src[o10 + 1].to_int()
      let b10 = src[o10 + 2].to_int()
      let r11 = src[o11].to_int()
      let g11 = src[o11 + 1].to_int()
      let b11 = src[o11 + 2].to_int()
      y_plane[r0 * y_stride + x] = @color.rgb_to_y(r00, g00, b00)
      y_plane[r0 * y_stride + x + 1] = @color.rgb_to_y(r01, g01, b01)
      y_plane[r1 * y_stride + x] = @color.rgb_to_y(r10, g10, b10)
      y_plane[r1 * y_stride + x + 1] = @color.rgb_to_y(r11, g11, b11)
      let sr = r00 + r01 + r10 + r11
      let sg = g00 + g01 + g10 + g11
      let sb = b00 + b01 + b10 + b11
      let u = (-9719 * sr - 19081 * sg + 28800 * sb + (128 << 18) + (1 << 17)) >>
        18
      let v = (28800 * sr - 24116 * sg - 4684 * sb + (128 << 18) + (1 << 17)) >>
        18
      let uv_idx = pr * uv_stride + (x >> 1)
      u_plane[uv_idx] = ref_clamp(u)
      v_plane[uv_idx] = ref_clamp(v)
      x += 2
    }
    if x < w {
      let o0 = r0 * src_stride + x * bpp
      let o1 = r1 * src_stride + x * bpp
      let r00 = src[o0].to_int()
      let g00 = src[o0 + 1].to_int()
      let b00 = src[o0 + 2].to_int()
      let r10 = src[o1].to_int()
      let g10 = src[o1 + 1].to_int()
      let b10 = src[o1 + 2].to_int()
      let y0 = @color.rgb_to_y(r00, g00, b00)
      let y1 = @color.rgb_to_y(r10, g10, b10)
      y_plane[r0 * y_stride + x] = y0
      y_plane[r1 * y_stride + x] = y1
      if x + 1 < y_stride {
        y_plane[r0 * y_stride + x + 1] = y0
        y_plane[r1 * y_stride + x + 1] = y1
      }
      let sr = (r00 + r10) * 2
      let sg = (g00 + g10) * 2
      let sb = (b00 + b10) * 2
      let u = (-9719 * sr - 19081 * sg + 28800 * sb + (128 << 18) + (1 << 17)) >>
        18
      let v = (28800 * sr - 24116 * sg - 4684 * sb + (128 << 18) + (1 << 17)) >>
        18
      let uv_idx = pr * uv_stride + (x >> 1)
      u_plane[uv_idx] = ref_clamp(u)
      v_plane[uv_idx] = ref_clamp(v)
    }
  }
  if (h & 1) == 1 {
    let r = h - 1
    let mut x = 0
    while x + 1 < w {
      let o0 = r * src_stride + x * bpp
      let o1 = o0 + bpp
      let r0 = src[o0].to_int()
      let g0 = src[o0 + 1].to_int()
      let b0 = src[o0 + 2].to_int()
      let r1 = src[o1].to_int()
      let g1 = src[o1 + 1].to_int()
      let b1 = src[o1 + 2].to_int()
      let y0 = @color.rgb_to_y(r0, g0, b0)
      let y1 = @color.rgb_to_y(r1, g1, b1)
      y_plane[r * y_stride + x] = y0
      y_plane[r * y_stride + x + 1] = y1
      if r + 1 < y_stride * 2 {
        let nr = r + 1
        if nr * y_stride + x + 1 < y_plane.length() {
          y_plane[nr * y_stride + x] = y0
          y_plane[nr * y_stride + x + 1] = y1
        }
      }
      let sr = (r0 + r1) * 2
      let sg = (g0 + g1) * 2
      let sb = (b0 + b1) * 2
      let u = (-9719 * sr - 19081 * sg + 28800 * sb + (128 << 18) + (1 << 17)) >>
        18
      let v = (28800 * sr - 24116 * sg - 4684 * sb + (128 << 18) + (1 << 17)) >>
        18
      let uv_idx = pair_rows * uv_stride + (x >> 1)
      u_plane[uv_idx] = ref_clamp(u)
      v_plane[uv_idx] = ref_clamp(v)
      x += 2
    }
    if x < w {
      let o0 = r * src_stride + x * bpp
      let r0 = src[o0].to_int()
      let g0 = src[o0 + 1].to_int()
      let b0 = src[o0 + 2].to_int()
      let y0 = @color.rgb_to_y(r0, g0, b0)
      y_plane[r * y_stride + x] = y0
      if x + 1 < y_stride {
        y_plane[r * y_stride + x + 1] = y0
      }
      let nr = r + 1
      if nr * y_stride + x < y_plane.length() {
        y_plane[nr * y_stride + x] = y0
        if x + 1 < y_stride {
          y_plane[nr * y_stride + x + 1] = y0
        }
      }
      let sr = r0 * 4
      let sg = g0 * 4
      let sb = b0 * 4
      let u = (-9719 * sr - 19081 * sg + 28800 * sb + (128 << 18) + (1 << 17)) >>
        18
      let v = (28800 * sr - 24116 * sg - 4684 * sb + (128 << 18) + (1 << 17)) >>
        18
      let uv_idx = pair_rows * uv_stride + (x >> 1)
      u_plane[uv_idx] = ref_clamp(u)
      v_plane[uv_idx] = ref_clamp(v)
    }
  }
}

///|
fn ref_yuv_to_rgb_px(
  y_b : Byte,
  u_val : Int32,
  v_val : Int32,
  dst : FixedArray[Byte],
  off : Int32,
  is_rgba : Bool,
) -> Unit {
  let y0 = (y_b.to_int() * 19077) >> 8
  let r = (y0 + ((v_val * 26149) >> 8) - 14234) >> 6
  let g = (y0 - ((u_val * 6419) >> 8) - ((v_val * 13320) >> 8) + 8708) >> 6
  let b = (y0 + ((u_val * 33050) >> 8) - 17685) >> 6
  dst[off] = ref_clamp(r)
  dst[off + 1] = ref_clamp(g)
  dst[off + 2] = ref_clamp(b)
  if is_rgba {
    dst[off + 3] = b'\xFF'
  }
}

///|
fn ref_fancy_row(
  y_buf : FixedArray[Byte],
  y_off : Int32,
  u_buf : FixedArray[Byte],
  u_main : Int32,
  u_other : Int32,
  v_buf : FixedArray[Byte],
  v_main : Int32,
  v_other : Int32,
  dst : FixedArray[Byte],
  dst_off : Int32,
  w : Int32,
  is_rgba : Bool,
) -> Unit {
  let bpp = if is_rgba { 4 } else { 3 }
  let uv_w = (w + 1) >> 1
  // x = 0
  let u0 = (u_buf[u_main].to_int() * 3 + u_buf[u_other].to_int() + 2) >> 2
  let v0 = (v_buf[v_main].to_int() * 3 + v_buf[v_other].to_int() + 2) >> 2
  ref_yuv_to_rgb_px(y_buf[y_off], u0, v0, dst, dst_off, is_rgba)
  let mut x = 1
  while x + 1 < w {
    let cx = x >> 1
    let nx = if cx + 1 < uv_w { cx + 1 } else { cx }
    let u_tl = u_buf[u_main + cx].to_int()
    let u_tr = u_buf[u_main + nx].to_int()
    let u_bl = u_buf[u_other + cx].to_int()
    let u_br = u_buf[u_other + nx].to_int()
    let v_tl = v_buf[v_main + cx].to_int()
    let v_tr = v_buf[v_main + nx].to_int()
    let v_bl = v_buf[v_other + cx].to_int()
    let v_br = v_buf[v_other + nx].to_int()
    let du = (u_tl * 9 + u_tr * 3 + u_bl * 3 + u_br + 8) >> 4
    let dv = (v_tl * 9 + v_tr * 3 + v_bl * 3 + v_br + 8) >> 4
    let du2 = (u_tr * 9 + u_tl * 3 + u_br * 3 + u_bl + 8) >> 4
    let dv2 = (v_tr * 9 + v_tl * 3 + v_br * 3 + v_bl + 8) >> 4
    ref_yuv_to_rgb_px(y_buf[y_off + x], du, dv, dst, dst_off + x * bpp, is_rgba)
    ref_yuv_to_rgb_px(
      y_buf[y_off + x + 1],
      du2,
      dv2,
      dst,
      dst_off + (x + 1) * bpp,
      is_rgba,
    )
    x += 2
  }
  if x < w {
    let cx = (uv_w - 1).max(0)
    let u_last = (
        u_buf[u_main + cx].to_int() * 3 + u_buf[u_other + cx].to_int() + 2
      ) >>
      2
    let v_last = (
        v_buf[v_main + cx].to_int() * 3 + v_buf[v_other + cx].to_int() + 2
      ) >>
      2
    ref_yuv_to_rgb_px(
      y_buf[y_off + x],
      u_last,
      v_last,
      dst,
      dst_off + x * bpp,
      is_rgba,
    )
  }
}

///|
test "rgb/rgba <-> yuv420 exact parity across dimensions" {
  let dims = [1, 2, 3, 7, 15, 16, 17, 31, 32, 33, 64]
  for w in dims {
    for h in [1, 2, 3, 7, 16, 17, 33] {
      let mb_w = (w + 15) >> 4
      let mb_h = (h + 15) >> 4
      let y_stride = mb_w * 16
      let uv_stride = mb_w * 8
      let y_len = mb_h * 16 * y_stride
      let uv_len = mb_h * 8 * uv_stride
      for is_rgba in [false, true] {
        let bpp = if is_rgba { 4 } else { 3 }
        let src_stride = w * bpp + 5
        let src = FixedArray::make(h * src_stride, b'\x00')
        for r = 0; r < h; r = r + 1 {
          for x = 0; x < w; x = x + 1 {
            let off = r * src_stride + x * bpp
            src[off] = ((x * 13 + r * 7 + 17) & 255).to_byte()
            src[off + 1] = ((x * 5 + r * 19 + 43) & 255).to_byte()
            src[off + 2] = ((x * 23 + r * 11 + 89) & 255).to_byte()
            if is_rgba {
              src[off + 3] = b'\xAA'
            }
          }
        }
        let y_got = FixedArray::make(y_len, b'\x00')
        let u_got = FixedArray::make(uv_len, b'\x00')
        let v_got = FixedArray::make(uv_len, b'\x00')
        let y_ref = FixedArray::make(y_len, b'\x00')
        let u_ref = FixedArray::make(uv_len, b'\x00')
        let v_ref = FixedArray::make(uv_len, b'\x00')
        if is_rgba {
          @color.rgba_to_yuv420(
            src, src_stride, w, h, y_got, y_stride, u_got, v_got, uv_stride,
          )
        } else {
          @color.rgb_to_yuv420(
            src, src_stride, w, h, y_got, y_stride, u_got, v_got, uv_stride,
          )
        }
        ref_rgb_to_yuv(
          src, src_stride, is_rgba, w, h, y_ref, y_stride, u_ref, v_ref, uv_stride,
        )
        // Verify active w*h Y and (w+1)/2 * (h+1)/2 U/V match reference
        for r = 0; r < h; r = r + 1 {
          for x = 0; x < w; x = x + 1 {
            assert_eq(y_got[r * y_stride + x], y_ref[r * y_stride + x])
          }
        }
        let uv_w = (w + 1) >> 1
        let uv_h = (h + 1) >> 1
        for r = 0; r < uv_h; r = r + 1 {
          for x = 0; x < uv_w; x = x + 1 {
            let idx = r * uv_stride + x
            assert_eq(u_got[idx], u_ref[idx])
            assert_eq(v_got[idx], v_ref[idx])
          }
        }
        // Verify fancy upsampling full-frame & row-by-row match reference
        let dst_stride = w * bpp + 3
        let dst_got = FixedArray::make(h * dst_stride, b'\x00')
        let dst_row = FixedArray::make(h * dst_stride, b'\x00')
        let dst_ref = FixedArray::make(h * dst_stride, b'\x00')
        if is_rgba {
          @color.yuv420_to_rgba(
            y_got, y_stride, u_got, v_got, uv_stride, dst_got, dst_stride, w, h,
          )
        } else {
          @color.yuv420_to_rgb(
            y_got, y_stride, u_got, v_got, uv_stride, dst_got, dst_stride, w, h,
          )
        }
        for r = 0; r < h; r = r + 1 {
          let cy = r >> 1
          let uv_main = cy * uv_stride
          let uv_other = if r == 0 || r == h - 1 {
            uv_main
          } else if (r & 1) == 0 {
            (cy - 1).max(0) * uv_stride
          } else {
            (cy + 1).min(uv_h - 1) * uv_stride
          }
          if is_rgba {
            @color.yuv420_fancy_row_to_rgba(
              y_got,
              r * y_stride,
              u_got,
              uv_main,
              uv_other,
              v_got,
              uv_main,
              uv_other,
              dst_row,
              r * dst_stride,
              w,
            )
          } else {
            @color.yuv420_fancy_row_to_rgb(
              y_got,
              r * y_stride,
              u_got,
              uv_main,
              uv_other,
              v_got,
              uv_main,
              uv_other,
              dst_row,
              r * dst_stride,
              w,
            )
          }
          ref_fancy_row(
            y_got,
            r * y_stride,
            u_got,
            uv_main,
            uv_other,
            v_got,
            uv_main,
            uv_other,
            dst_ref,
            r * dst_stride,
            w,
            is_rgba,
          )
          for x = 0; x < w * bpp; x = x + 1 {
            let off = r * dst_stride + x
            assert_eq(dst_got[off], dst_ref[off])
            assert_eq(dst_row[off], dst_ref[off])
          }
          if is_rgba {
            for x = 0; x < w; x = x + 1 {
              assert_eq(dst_got[r * dst_stride + x * 4 + 3], b'\xFF')
            }
          }
        }
      }
    }
  }
}

///|
test "zero dimensions are safe no-ops" {
  let empty : FixedArray[Byte] = []
  @color.rgb_to_yuv420(empty, 0, 0, 0, empty, 0, empty, empty, 0)
  @color.rgba_to_yuv420(empty, 0, 0, 0, empty, 0, empty, empty, 0)
  @color.yuv420_to_rgb(empty, 0, empty, empty, 0, empty, 0, 0, 0)
  @color.yuv420_to_rgba(empty, 0, empty, empty, 0, empty, 0, 0, 0)
  @color.yuv420_fancy_row_to_rgb(
    empty, 0, empty, 0, 0, empty, 0, 0, empty, 0, 0,
  )
}
