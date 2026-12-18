// BT.601 RGB8/RGBA8 <-> YUV420 colorspace conversion and fancy chroma upsampling

///|
/// Clamps a signed 32-bit integer to an unsigned byte in `0..=255`.
#inline
pub fn clamp_byte(v : Int32) -> Byte {
  if v <= 0 {
    b'\x00'
  } else if v >= 255 {
    b'\xFF'
  } else {
    v.to_byte()
  }
}

///|
/// Computes BT.601 studio-swing luma `Y` (`[16..235]`) from an RGB pixel.
#inline
pub fn rgb_to_y(r : Int32, g : Int32, b : Int32) -> Byte {
  let y = (16839 * r + 33059 * g + 6420 * b + (16 << 16) + (1 << 15)) >> 16
  clamp_byte(y)
}

///|
fn validate_rgb_to_yuv(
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
  let bpp = if is_rgba { 4L } else { 3L }
  let min_src = w.to_int64() * bpp
  let mb_h = ((h + 15) / 16).to_int64()
  let uv_w = (w + 1) / 2
  let min_y = mb_h * 16L * y_stride.to_int64()
  let min_uv = mb_h * 8L * uv_stride.to_int64()
  if src_stride.to_int64() < min_src ||
    src.length().to_int64() <
    (h - 1).to_int64() * src_stride.to_int64() + min_src ||
    y_stride < w ||
    y_plane.length().to_int64() < min_y ||
    uv_stride < uv_w ||
    u_plane.length().to_int64() < min_uv ||
    v_plane.length().to_int64() < min_uv {
    abort("color::rgb_to_yuv420 buffer or stride out of bounds")
  }
}

///|
fn validate_yuv_fancy_row(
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
  let w64 = w.to_int64()
  let uv_w = ((w + 1) / 2).to_int64()
  let bpp = if is_rgba { 4L } else { 3L }
  if y_off < 0 ||
    y_off.to_int64() + w64 > y_buf.length().to_int64() ||
    u_off_main < 0 ||
    u_off_main.to_int64() + uv_w > u_buf.length().to_int64() ||
    u_off_other < 0 ||
    u_off_other.to_int64() + uv_w > u_buf.length().to_int64() ||
    v_off_main < 0 ||
    v_off_main.to_int64() + uv_w > v_buf.length().to_int64() ||
    v_off_other < 0 ||
    v_off_other.to_int64() + uv_w > v_buf.length().to_int64() ||
    dst_off < 0 ||
    dst_off.to_int64() + w64 * bpp > dst.length().to_int64() {
    abort("color::yuv420_fancy_row buffer or offset out of bounds")
  }
}

///|
fn validate_yuv_to_rgb(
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
  let uv_w = (w + 1) / 2
  let uv_h = (h + 1) / 2
  let bpp = if is_rgba { 4L } else { 3L }
  let min_dst = w.to_int64() * bpp
  if y_stride < w ||
    y_plane.length().to_int64() <
    (h - 1).to_int64() * y_stride.to_int64() + w.to_int64() ||
    uv_stride < uv_w ||
    u_plane.length().to_int64() <
    (uv_h - 1).to_int64() * uv_stride.to_int64() + uv_w.to_int64() ||
    v_plane.length().to_int64() <
    (uv_h - 1).to_int64() * uv_stride.to_int64() + uv_w.to_int64() ||
    dst_stride.to_int64() < min_dst ||
    dst.length().to_int64() <
    (h - 1).to_int64() * dst_stride.to_int64() + min_dst {
    abort("color::yuv420_to_rgb buffer or stride out of bounds")
  }
}

///|
/// Converts tight or strided RGB8 input into MB-padded YUV420 planes.
pub fn rgb_to_yuv420(
  src : FixedArray[Byte],
  src_stride : Int32,
  w : Int32,
  h : Int32,
  y_plane : FixedArray[Byte],
  y_stride : Int32,
  u_plane : FixedArray[Byte],
  v_plane : FixedArray[Byte],
  uv_stride : Int32,
) -> Unit {
  if w <= 0 || h <= 0 {
    return
  }
  validate_rgb_to_yuv(
    src, src_stride, false, w, h, y_plane, y_stride, u_plane, v_plane, uv_stride,
  )
  @imp.rgb_or_rgba_to_yuv420_impl(
    src, src_stride, false, w, h, y_plane, y_stride, u_plane, v_plane, uv_stride,
  )
}

///|
/// Converts tight or strided RGBA8 input into MB-padded YUV420 planes (ignoring alpha).
pub fn rgba_to_yuv420(
  src : FixedArray[Byte],
  src_stride : Int32,
  w : Int32,
  h : Int32,
  y_plane : FixedArray[Byte],
  y_stride : Int32,
  u_plane : FixedArray[Byte],
  v_plane : FixedArray[Byte],
  uv_stride : Int32,
) -> Unit {
  if w <= 0 || h <= 0 {
    return
  }
  validate_rgb_to_yuv(
    src, src_stride, true, w, h, y_plane, y_stride, u_plane, v_plane, uv_stride,
  )
  @imp.rgb_or_rgba_to_yuv420_impl(
    src, src_stride, true, w, h, y_plane, y_stride, u_plane, v_plane, uv_stride,
  )
}

///|
/// Fancy bilinear chroma upsampled YUV420 -> RGB8 row conversion matching `libwebp` `WebPUpsampleLinePair`.
pub fn yuv420_fancy_row_to_rgb(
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
) -> Unit {
  if w <= 0 {
    return
  }
  validate_yuv_fancy_row(
    y_buf, y_off, u_buf, u_off_main, u_off_other, v_buf, v_off_main, v_off_other,
    dst, dst_off, w, false,
  )
  @imp.yuv420_fancy_row_impl_dispatch(
    y_buf, y_off, u_buf, u_off_main, u_off_other, v_buf, v_off_main, v_off_other,
    dst, dst_off, w, false,
  )
}

///|
/// Fancy bilinear chroma upsampled YUV420 -> RGBA8 row conversion (alpha filled with `0xFF`).
pub fn yuv420_fancy_row_to_rgba(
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
) -> Unit {
  if w <= 0 {
    return
  }
  validate_yuv_fancy_row(
    y_buf, y_off, u_buf, u_off_main, u_off_other, v_buf, v_off_main, v_off_other,
    dst, dst_off, w, true,
  )
  @imp.yuv420_fancy_row_impl_dispatch(
    y_buf, y_off, u_buf, u_off_main, u_off_other, v_buf, v_off_main, v_off_other,
    dst, dst_off, w, true,
  )
}

///|
/// Converts full-frame YUV420 planes to RGB8 with fancy chroma upsampling.
pub fn yuv420_to_rgb(
  y_plane : FixedArray[Byte],
  y_stride : Int32,
  u_plane : FixedArray[Byte],
  v_plane : FixedArray[Byte],
  uv_stride : Int32,
  dst : FixedArray[Byte],
  dst_stride : Int32,
  w : Int32,
  h : Int32,
) -> Unit {
  if w <= 0 || h <= 0 {
    return
  }
  validate_yuv_to_rgb(
    y_plane, y_stride, u_plane, v_plane, uv_stride, dst, dst_stride, w, h, false,
  )
  @imp.yuv420_to_rgb_full_impl(
    y_plane, y_stride, u_plane, v_plane, uv_stride, dst, dst_stride, w, h, false,
  )
}

///|
/// Converts full-frame YUV420 planes to RGBA8 (`A = 0xFF`) with fancy chroma upsampling.
pub fn yuv420_to_rgba(
  y_plane : FixedArray[Byte],
  y_stride : Int32,
  u_plane : FixedArray[Byte],
  v_plane : FixedArray[Byte],
  uv_stride : Int32,
  dst : FixedArray[Byte],
  dst_stride : Int32,
  w : Int32,
  h : Int32,
) -> Unit {
  if w <= 0 || h <= 0 {
    return
  }
  validate_yuv_to_rgb(
    y_plane, y_stride, u_plane, v_plane, uv_stride, dst, dst_stride, w, h, true,
  )
  @imp.yuv420_to_rgb_full_impl(
    y_plane, y_stride, u_plane, v_plane, uv_stride, dst, dst_stride, w, h, true,
  )
}
