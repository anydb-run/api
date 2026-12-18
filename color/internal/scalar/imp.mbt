///|
/// Scalar/Wasm-GC RGB8/RGBA8 -> YUV420 conversion with MB-edge padding.
#inline
fn rgb_to_yuv420_pair_rows(
  src : FixedArray[Byte],
  src_stride : Int32,
  bpp : Int32,
  w : Int32,
  pair_rows : Int32,
  y_plane : FixedArray[Byte],
  y_stride : Int32,
  u_plane : FixedArray[Byte],
  v_plane : FixedArray[Byte],
  uv_stride : Int32,
) -> Unit {
  let src_row2 = src_stride * 2
  let y_row2 = y_stride * 2
  let mut row_pair = 0
  let mut row_off0 = 0
  let mut row_off1 = src_stride
  let mut y_off0 = 0
  let mut y_off1 = y_stride
  let mut uv_off = 0
  while row_pair < pair_rows {
    @portable.rgb_to_yuv420_pair_tail(
      src, row_off0, row_off1, bpp, 0, w, y_plane, y_off0, y_off1, u_plane, v_plane,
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

///|
/// Scalar/Wasm-GC implementation converting RGB/RGBA into MB-padded YUV420 planes.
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
  let pair_rows = h / 2
  if is_rgba {
    rgb_to_yuv420_pair_rows(
      src, src_stride, 4, w, pair_rows, y_plane, y_stride, u_plane, v_plane, uv_stride,
    )
  } else {
    rgb_to_yuv420_pair_rows(
      src, src_stride, 3, w, pair_rows, y_plane, y_stride, u_plane, v_plane, uv_stride,
    )
  }
  @portable.rgb_to_yuv420_tail_rows(
    src, src_stride, is_rgba, w, h, pair_rows, y_plane, y_stride, u_plane, v_plane,
    uv_stride,
  )
}

///|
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
  let uv_w = (w + 1) >> 1
  @portable.yuv420_fancy_edge_px(
    y_buf, y_off, u_buf, u_off_main, u_off_other, v_buf, v_off_main, v_off_other,
    0, dst, dst_off, is_rgba,
  )
  @portable.yuv420_fancy_row_tail(
    y_buf, y_off, u_buf, u_off_main, u_off_other, v_buf, v_off_main, v_off_other,
    dst, dst_off, 1, w, bpp, uv_w, is_rgba,
  )
}

///|
/// Scalar/Wasm-GC fancy chroma upsampled YUV420 row to RGB/RGBA conversion.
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
/// Scalar/Wasm-GC full-frame YUV420 to RGB/RGBA conversion.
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
