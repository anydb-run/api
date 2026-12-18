///|
/// Pure MoonBit scalar kernels for CAPTCHA nebula sky synthesis and batched glow bead splatting.
const SKY_STEP : Int32 = 8

///|
const SKY_SHIFT : Int32 = 9

///|
/// Precomputes the coarse nebula node table in SoA layout (`8 * stride * rows` floats).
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
  let n = stride * rows
  let inv_wf = SKY_STEP.to_double() / w.to_double()
  let inv_hf = SKY_STEP.to_double() / h.to_double()
  let hue_d = hue.to_double()
  let off_d = offset.to_double()
  let phase_d = phase.to_double()
  let spin_d = spin.to_double()
  let freq_d = freq.to_double()
  let mut idx = 0
  for gy = 0; gy < rows; gy = gy + 1 {
    let y = gy.to_double() * inv_hf - 0.5
    let y2 = y * y
    let yf = Float::from_double(y)
    let yf_s = yf * s
    let yf_c = yf * c
    for gx = 0; gx < stride; gx = gx + 1 {
      let x = gx.to_double() * inv_wf - 0.5
      let twist = spin_d * @cap_math.fast_exp(-4.5 * (x * x + y2))
      let sn = @cap_math.fast_sin(twist)
      let cs = @cap_math.fast_cos(twist)
      let xf = Float::from_double(x)
      let u = (xf * c - yf_s).to_double()
      let v = (xf * s + yf_c).to_double()
      let a = u * cs - v * sn
      let b = u * sn + v * cs
      let wave = a +
        0.23 * @cap_math.fast_sin(b * freq_d + phase_d) +
        0.055 * @cap_math.fast_cos(a * 9.0 + b * 14.0)
      let ridge = b +
        0.18 * @cap_math.fast_sin(wave * 6.0 + phase_d) +
        0.04 * @cap_math.fast_cos(wave * 18.0 - b * 3.0)
      let (tr, tg, tb) = @cap_math.wheel_rgb(
        hue_d + off_d * (0.55 + @cap_math.fast_sin(wave * 4.0 - b * 2.0) * 0.55),
      )
      let abs_r = if ridge < 0.0 { -ridge } else { ridge }
      let density8 = Float::from_double(
          0.28 + 0.72 * @cap_math.fast_exp(-6.0 * abs_r),
        ) *
        8.0F
      let ph = ridge * 27.0 + wave * 5.0 + phase_d
      nodes.unsafe_set(idx, Float::from_double(@cap_math.fast_sin(ph)))
      nodes.unsafe_set(n + idx, Float::from_double(@cap_math.fast_cos(ph)))
      nodes.unsafe_set(n * 2 + idx, 40.5F + density8 * (8.0F + 42.0F * tr))
      nodes.unsafe_set(n * 3 + idx, density8 * (7.0F + 36.0F * tr))
      nodes.unsafe_set(n * 4 + idx, 72.5F + density8 * (8.0F + 42.0F * tg))
      nodes.unsafe_set(n * 5 + idx, density8 * (7.0F + 36.0F * tg))
      nodes.unsafe_set(n * 6 + idx, 176.5F + density8 * (8.0F + 42.0F * tb))
      nodes.unsafe_set(n * 7 + idx, density8 * (7.0F + 36.0F * tb))
      idx += 1
    }
  }
}

///|
/// Evaluates the nebula light field at frame angle `(sin_t, cos_t)` and blits RGB8 pixels into `rgb`.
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
  let n = stride * rows
  let off_a0 = n * 2
  let off_b0 = n * 3
  let off_a1 = n * 4
  let off_b1 = n * 5
  let off_a2 = n * 6
  let off_b2 = n * 7
  let mut top = row0
  let mut bot = row1
  let line_stride = w * 3
  let mut out_y = 0
  let mut row_off = 0
  let mut base = 0
  for gy = 0; gy < rows; gy = gy + 1 {
    for gx = 0; gx < stride; gx = gx + 1 {
      let i = base + gx
      let d = 0.5F +
        0.5F * (nodes.unsafe_get(i) * cos_t - nodes.unsafe_get(n + i) * sin_t)
      let v = d * d * d
      let c0 = (nodes.unsafe_get(off_a0 + i) + nodes.unsafe_get(off_b0 + i) * v)
        .to_int()
        .to_uint64()
      let c1 = (nodes.unsafe_get(off_a1 + i) + nodes.unsafe_get(off_b1 + i) * v)
        .to_int()
        .to_uint64()
      let c2 = (nodes.unsafe_get(off_a2 + i) + nodes.unsafe_get(off_b2 + i) * v)
        .to_int()
        .to_uint64()
      bot.unsafe_set(gx, c0 | (c1 << 20) | (c2 << 40))
    }
    base += stride
    if gy > 0 {
      for dy = 0; dy < SKY_STEP && out_y < h; dy = dy + 1 {
        let w_top = (SKY_STEP - dy).to_uint64()
        let w_bot = dy.to_uint64()
        let mut left = top.unsafe_get(0) * w_top + bot.unsafe_get(0) * w_bot
        let mut x = 0
        let mut i = 0
        let mut po = row_off
        while x < w {
          let right = top.unsafe_get(i + 1) * w_top +
            bot.unsafe_get(i + 1) * w_bot
          let delta = right - left
          let mut pixel = left * 8UL
          let span = if x + SKY_STEP <= w { SKY_STEP } else { w - x }
          for _dx = 0; _dx < span; _dx = _dx + 1 {
            rgb.unsafe_set(po, (pixel >> SKY_SHIFT).to_byte())
            rgb.unsafe_set(po + 1, (pixel >> (SKY_SHIFT + 20)).to_byte())
            rgb.unsafe_set(po + 2, (pixel >> (SKY_SHIFT + 40)).to_byte())
            pixel = pixel + delta
            po += 3
          }
          left = right
          x += SKY_STEP
          i += 1
        }
        out_y += 1
        row_off += line_stride
      }
    }
    let tmp = top
    top = bot
    bot = tmp
  }
}

///|
#inline
fn fast_ceil_clamp(v : Float, limit : Int32) -> Int32 {
  if v <= 0.0F {
    0
  } else if v >= Float::from_int(limit) {
    limit
  } else {
    let i = v.to_int()
    if Float::from_int(i) < v {
      i + 1
    } else {
      i
    }
  }
}

///|
#inline
fn fast_floor_p1_clamp(v : Float, limit : Int32) -> Int32 {
  if v < 0.0F {
    0
  } else if v >= Float::from_int(limit - 1) {
    limit
  } else {
    v.to_int() + 1
  }
}

///|
#inline
fn sat_add_pos_u8(cur : Byte, add : Float) -> Byte {
  let sum = cur.to_int() + add.to_int()
  if sum >= 255 {
    b'\xff'
  } else {
    sum.to_byte()
  }
}

///|
/// Splats `count` batched glow beads from SoA arrays into an RGB8 canvas buffer.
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
  let stride = w * 3
  let d2q = 2.0F * inv_r2
  for i = 0; i < count; i = i + 1 {
    let x = bx.unsafe_get(i) * scale
    let y = by.unsafe_get(i) * scale
    let left = fast_ceil_clamp(x - radius, w)
    let right = fast_floor_p1_clamp(x + radius, w)
    let top = fast_ceil_clamp(y - radius, h)
    let bottom = fast_floor_p1_clamp(y + radius, h)
    if left >= right || top >= bottom {
      continue
    }
    let lr = br.unsafe_get(i)
    let lg = bg.unsafe_get(i)
    let lb = bb.unsafe_get(i)
    let dx0 = Float::from_int(left) - x
    let dy0 = Float::from_int(top) - y
    let df0 = (2.0F * dx0 + 1.0F) * inv_r2
    let mut dy_step = (2.0F * dy0 + 1.0F) * inv_r2
    let mut row_s = 1.0F - dy0 * dy0 * inv_r2 - dx0 * dx0 * inv_r2
    let mut row_off = top * stride + left * 3
    for _py = top; _py < bottom; _py = _py + 1 {
      let mut strength = row_s
      let mut df = df0
      let mut o = row_off
      for _px = left; _px < right; _px = _px + 1 {
        if strength > 0.0F {
          rgb.unsafe_set(o, sat_add_pos_u8(rgb.unsafe_get(o), strength * lr))
          rgb.unsafe_set(
            o + 1,
            sat_add_pos_u8(rgb.unsafe_get(o + 1), strength * lg),
          )
          rgb.unsafe_set(
            o + 2,
            sat_add_pos_u8(rgb.unsafe_get(o + 2), strength * lb),
          )
        }
        strength -= df
        df += d2q
        o += 3
      }
      row_s -= dy_step
      dy_step += d2q
      row_off += stride
    }
  }
}
