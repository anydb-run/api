// Nebula background light field using SoA coarse grid + 3×20-bit SWAR forward-difference interpolation

///|
const SKY_STEP : Int32 = 8

///|
/// Packed coarse nebula nodes (8 SoA planes) + precomputed frame tint palettes + reusable scanline ping-pong buffers.
#unsafe_cycle_free
priv struct Sky {
  stride : Int32
  rows : Int32
  nodes : FixedArray[Float]
  row0 : FixedArray[UInt64]
  row1 : FixedArray[UInt64]
  tint_r : FixedArray[Float] // 2 * RENDER_FRAMES
  tint_g : FixedArray[Float]
  tint_b : FixedArray[Float]
}

///|
fn Sky::new(w : Int32, h : Int32, rng : WyRand) -> Sky {
  let tau = @cap_math.TAU
  let stride = (w + SKY_STEP - 1) / SKY_STEP + 1
  let rows = (h + SKY_STEP - 1) / SKY_STEP + 1
  let n_nodes = stride * rows
  let rot_a = tau * rng.f32().to_double()
  let s = Float::from_double(@cap_math.fast_sin(rot_a))
  let c = Float::from_double(@cap_math.fast_cos(rot_a))
  let hue_d = rng.f32().to_double() * tau
  let offset_d = 1.3 + rng.f32().to_double() * 2.7
  let phase_d = tau * rng.f32().to_double()
  let spin_d = (rng.f32().to_double() - 0.5) * 6.0
  let freq_d = 4.0 + rng.f32().to_double() * 4.0

  let nodes = FixedArray::make(n_nodes * 8, 0.0F)
  @imp.sky_init_nodes(
    w,
    h,
    stride,
    rows,
    s,
    c,
    Float::from_double(hue_d),
    Float::from_double(offset_d),
    Float::from_double(phase_d),
    Float::from_double(spin_d),
    Float::from_double(freq_d),
    nodes,
  )

  let tint_r = FixedArray::make(2 * RENDER_FRAMES, 0.0F)
  let tint_g = FixedArray::make(2 * RENDER_FRAMES, 0.0F)
  let tint_b = FixedArray::make(2 * RENDER_FRAMES, 0.0F)
  for pal = 0; pal < 2; pal = pal + 1 {
    let pb = if pal == 0 { hue_d + 0.35 } else { hue_d + offset_d + 1.35 }
    for f = 0; f < RENDER_FRAMES; f = f + 1 {
      let ph = tau * f.to_double() / RENDER_FRAMES.to_double()
      let (cr, cg, cb) = @cap_math.wheel_rgb(pb + 0.85 * @cap_math.fast_cos(ph))
      let ti = pal * RENDER_FRAMES + f
      tint_r.unsafe_set(ti, 86.0F + 180.0F * cr)
      tint_g.unsafe_set(ti, 86.0F + 180.0F * cg)
      tint_b.unsafe_set(ti, 86.0F + 180.0F * cb)
    }
  }
  {
    stride,
    rows,
    nodes,
    row0: FixedArray::make(stride, 0UL),
    row1: FixedArray::make(stride, 0UL),
    tint_r,
    tint_g,
    tint_b,
  }
}

///|
#inline
fn Sky::paint(
  self : Sky,
  w : Int32,
  h : Int32,
  sin : Float,
  cos : Float,
  rgb : FixedArray[Byte],
) -> Unit {
  @imp.sky_paint(
    w,
    h,
    self.stride,
    self.rows,
    self.nodes,
    self.row0,
    self.row1,
    sin,
    cos,
    rgb,
  )
}
