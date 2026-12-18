///|
/// Native C/SIMD bindings for CAPTCHA nebula sky synthesis and batched glow bead splatting.
#borrow(nodes)
extern "c" fn c_sky_init_nodes(
  w : Int32,
  h : Int32,
  stride : Int32,
  rows : Int32,
  s : Float,
  c : Float,
  hue : Float,
  offset : Float,
  phase : Float,
  spin : Float,
  freq : Float,
  nodes : FixedArray[Float],
) -> Unit = "captcha_sky_init_nodes_c"

///|
#borrow(nodes, row0, row1, rgb)
extern "c" fn c_sky_paint(
  w : Int32,
  h : Int32,
  stride : Int32,
  rows : Int32,
  nodes : FixedArray[Float],
  row0 : FixedArray[UInt64],
  row1 : FixedArray[UInt64],
  sin_t : Float,
  cos_t : Float,
  rgb : FixedArray[Byte],
) -> Unit = "captcha_sky_paint_c"

///|
#borrow(rgb, bx, by, br, bg, bb)
extern "c" fn c_splat_beads(
  rgb : FixedArray[Byte],
  w : Int32,
  h : Int32,
  scale : Float,
  radius : Float,
  inv_r2 : Float,
  count : Int32,
  bx : FixedArray[Float],
  by : FixedArray[Float],
  br : FixedArray[Float],
  bg : FixedArray[Float],
  bb : FixedArray[Float],
) -> Unit = "captcha_splat_beads_c"

///|
/// Precomputes the coarse nebula node table in SoA layout (`8 * stride * rows` floats).
#inline
pub fn sky_init_nodes(
  w : Int32,
  h : Int32,
  stride : Int32,
  rows : Int32,
  s : Float,
  c : Float,
  hue : Float,
  offset : Float,
  phase : Float,
  spin : Float,
  freq : Float,
  nodes : FixedArray[Float],
) -> Unit {
  c_sky_init_nodes(
    w, h, stride, rows, s, c, hue, offset, phase, spin, freq, nodes,
  )
}

///|
/// Evaluates the nebula light field at frame angle `(sin_t, cos_t)` and blits RGB8 pixels into `rgb`.
#inline
pub fn sky_paint(
  w : Int32,
  h : Int32,
  stride : Int32,
  rows : Int32,
  nodes : FixedArray[Float],
  row0 : FixedArray[UInt64],
  row1 : FixedArray[UInt64],
  sin_t : Float,
  cos_t : Float,
  rgb : FixedArray[Byte],
) -> Unit {
  c_sky_paint(w, h, stride, rows, nodes, row0, row1, sin_t, cos_t, rgb)
}

///|
/// Splats `count` batched glow beads from SoA arrays into an RGB8 canvas buffer.
#inline
pub fn splat_beads(
  rgb : FixedArray[Byte],
  w : Int32,
  h : Int32,
  scale : Float,
  radius : Float,
  inv_r2 : Float,
  count : Int32,
  bx : FixedArray[Float],
  by : FixedArray[Float],
  br : FixedArray[Float],
  bg : FixedArray[Float],
  bb : FixedArray[Float],
) -> Unit {
  c_splat_beads(rgb, w, h, scale, radius, inv_r2, count, bx, by, br, bg, bb)
}
