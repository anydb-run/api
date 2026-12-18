///|
#borrow(src, y_plane, u_plane, v_plane)
extern "c" fn c_rgb_to_yuv420(
  src : FixedArray[Byte],
  src_stride : Int32,
  is_rgba : Int32,
  w : Int32,
  h : Int32,
  y_plane : FixedArray[Byte],
  y_stride : Int32,
  u_plane : FixedArray[Byte],
  v_plane : FixedArray[Byte],
  uv_stride : Int32,
) = "color_rgb_to_yuv420_c"

///|
#borrow(y_buf, u_buf, v_buf, dst)
extern "c" fn c_yuv420_fancy_row(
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
  is_rgba : Int32,
) = "color_yuv420_fancy_row_c"

///|
#borrow(y_plane, u_plane, v_plane, dst)
extern "c" fn c_yuv420_to_rgb_full(
  y_plane : FixedArray[Byte],
  y_stride : Int32,
  u_plane : FixedArray[Byte],
  v_plane : FixedArray[Byte],
  uv_stride : Int32,
  dst : FixedArray[Byte],
  dst_stride : Int32,
  w : Int32,
  h : Int32,
  is_rgba : Int32,
) = "color_yuv420_to_rgb_full_c"

///|
/// Native C SIMD conversion from tight or strided RGB/RGBA into MB-padded YUV420 planes.
#inline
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
  c_rgb_to_yuv420(
    src,
    src_stride,
    if is_rgba {
      1
    } else {
      0
    },
    w,
    h,
    y_plane,
    y_stride,
    u_plane,
    v_plane,
    uv_stride,
  )
}

///|
/// Native C SIMD fancy chroma upsampled YUV420 row to RGB/RGBA conversion.
#inline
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
  c_yuv420_fancy_row(
    y_buf,
    y_off,
    u_buf,
    u_off_main,
    u_off_other,
    v_buf,
    v_off_main,
    v_off_other,
    dst,
    dst_off,
    w,
    if is_rgba {
      1
    } else {
      0
    },
  )
}

///|
/// Native C SIMD full-frame YUV420 to RGB/RGBA conversion.
#inline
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
  c_yuv420_to_rgb_full(
    y_plane,
    y_stride,
    u_plane,
    v_plane,
    uv_stride,
    dst,
    dst_stride,
    w,
    h,
    if is_rgba {
      1
    } else {
      0
    },
  )
}
