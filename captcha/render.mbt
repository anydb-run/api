// Flowing-light CAPTCHA animated WebP renderer with SoA particles & zero per-frame allocations

///|
const RENDER_FRAMES : Int32 = 12

///|
const RENDER_FRAME_MS : Int32 = 80

///|
const RENDER_TRAIL : Int32 = 36

///|
const RIM_CUTOFF : Float = 0.25F

///|
const FILL_PAUSE : Int32 = 3

///|
const FILL_GAIN : Float = 0.95F

///|
const RIM_GAIN : Float = 0.92F

///|
const DUST_GAIN : Float = 0.80F

///|
const BEAD_RADIUS : Float = 1.12F

///|
#inline
fn pack_glow_meta(palette : Int32, offset : Int32, rate : Int32) -> Int32 {
  palette | (offset << 8) | (rate << 16)
}

///|
#inline
fn eval_trig_quadrant(x : Float, q_add : Int32) -> Float {
  let scaled = x * 0.636_619_77F
  let k = (scaled + (if scaled >= 0.0F { 0.5F } else { -0.5F })).to_int()
  let kf = Float::from_int(k)
  let r = x - kf * 1.570_796_3F - kf * 7.549_789_9e-8F
  let r2 = r * r
  match (k + q_add) & 3 {
    0 =>
      r *
      (
        1.0F +
        r2 *
        (
          -0.166_666_67F +
          r2 *
          (0.008_333_331F + r2 * (-0.000_198_408_74F + r2 * 2.752_556_2e-6F))
        )
      )
    1 =>
      1.0F +
      r2 *
      (
        -0.5F +
        r2 * (0.041_666_642F + r2 * (-0.001_388_839_7F + r2 * 0.000_024_760_9F))
      )
    2 =>
      -r *
      (
        1.0F +
        r2 *
        (
          -0.166_666_67F +
          r2 *
          (0.008_333_331F + r2 * (-0.000_198_408_74F + r2 * 2.752_556_2e-6F))
        )
      )
    _ =>
      -(1.0F +
      r2 *
      (
        -0.5F +
        r2 * (0.041_666_642F + r2 * (-0.001_388_839_7F + r2 * 0.000_024_760_9F))
      ))
  }
}

///|
#inline
fn fast_sin_f32(x : Float) -> Float {
  eval_trig_quadrant(x, 0)
}

///|
#inline
fn fast_cos_f32(x : Float) -> Float {
  eval_trig_quadrant(x, 1)
}

///|
#unsafe_cycle_free
priv struct Canvas {
  w : Int32
  h : Int32
  scale : Float
  radius : Float
  inv_r2 : Float
  tint_r : FixedArray[Float]
  tint_g : FixedArray[Float]
  tint_b : FixedArray[Float]
  mut frame : Int32
  mut count : Int32
  mut cap : Int32
  mut bx : FixedArray[Float]
  mut by : FixedArray[Float]
  mut br : FixedArray[Float]
  mut bg : FixedArray[Float]
  mut bb : FixedArray[Float]
  rgb : FixedArray[Byte]
}

///|
fn grow_f32(
  src : FixedArray[Float],
  n : Int32,
  new_cap : Int32,
) -> FixedArray[Float] {
  let out = FixedArray::make(new_cap, 0.0F)
  out.unsafe_blit(0, src, 0, n)
  out
}

///|
#inline
fn Canvas::bead(
  self : Canvas,
  px : Float,
  py : Float,
  power : Float,
  meta : Int32,
  shift : Int32,
) -> Unit {
  let i = self.count
  if i >= self.cap {
    let ncap = self.cap * 2
    self.bx = grow_f32(self.bx, i, ncap)
    self.by = grow_f32(self.by, i, ncap)
    self.br = grow_f32(self.br, i, ncap)
    self.bg = grow_f32(self.bg, i, ncap)
    self.bb = grow_f32(self.bb, i, ncap)
    self.cap = ncap
  }
  let palette = meta & 0xff
  let offset = (meta >> 8) & 0xff
  let rate = (meta >> 16) & 0xff
  let mut index = offset + rate * self.frame + shift
  while index >= RENDER_FRAMES {
    index -= RENDER_FRAMES
  }
  let ti = palette * RENDER_FRAMES + index
  self.bx.unsafe_set(i, px)
  self.by.unsafe_set(i, py)
  self.br.unsafe_set(i, self.tint_r.unsafe_get(ti) * power)
  self.bg.unsafe_set(i, self.tint_g.unsafe_get(ti) * power)
  self.bb.unsafe_set(i, self.tint_b.unsafe_get(ti) * power)
  self.count = i + 1
}

///|
#inline
fn Canvas::flush(self : Canvas) -> Unit {
  if self.count > 0 {
    @imp.splat_beads(
      self.rgb,
      self.w,
      self.h,
      self.scale,
      self.radius,
      self.inv_r2,
      self.count,
      self.bx,
      self.by,
      self.br,
      self.bg,
      self.bb,
    )
    self.count = 0
  }
}

///|
fn compute_axis_coverage(
  len : Float,
  centers : FixedArray[Float],
) -> FixedArray[UInt32] {
  let reach : Float = 49.0F
  let n = len.to_int() + 1
  let axis = FixedArray::make(n, 0U)
  for i = 0; i < COUNT; i = i + 1 {
    let pos = centers.unsafe_get(i)
    let lo_raw = (pos - reach).to_int()
    let lo = if lo_raw < 0 { 0 } else { lo_raw }
    let hi_raw = (pos + reach).to_int()
    let hi = if hi_raw >= n { n - 1 } else { hi_raw }
    let bit = 1U << i
    for k = lo; k <= hi; k = k + 1 {
      axis.unsafe_set(k, axis.unsafe_get(k) | bit)
    }
  }
  axis
}

///|
#inline
fn pose_u(pphase : Float, x : Float, y : Float) -> Float {
  x + 1.4F * fast_cos_f32(y * 0.087F + pphase)
}

///|
#inline
fn pose_v(pphase : Float, pu : Float, y : Float) -> Float {
  y + 1.2F * fast_sin_f32(pu * 0.081F - pphase)
}

///|
#inline
fn pose_covers(
  px : Float,
  py : Float,
  ps : Float,
  pc : Float,
  pphase : Float,
  x : Float,
  y : Float,
  shape : Shape,
) -> Bool {
  let dx = x - px
  let dy = y - py
  let u = dx * pc + dy * ps
  if u < -35.5F || u > 35.5F {
    return false
  }
  let v_raw = dy * pc - dx * ps
  if v_raw < -35.3F || v_raw > 35.3F {
    return false
  }
  let v = v_raw - 1.2F * fast_sin_f32(u * 0.081F - pphase)
  let wu = u - 1.4F * fast_cos_f32(v * 0.087F + pphase)
  shape.contains(wu, v)
}

///|
#inline
fn sample_glow(gain : Float, rng : WyRand) -> (Float, Int32) {
  let palette = if rng.u8_lt(4) == 0 { 1 } else { 0 }
  let power = gain * (0.70F + 0.30F * rng.f32())
  let offset = rng.u8_lt(RENDER_FRAMES)
  let rate = rng.u8_range(1, 2)
  (power, pack_glow_meta(palette, offset, rate))
}

///|
fn render_round(
  cfg : Config,
  salt : BytesView,
  seed : BytesView,
  round_idx : Int32,
) -> Round raise CaptchaError {
  let layout = Layout::new(cfg, salt, seed, round_idx)
  let rng = WyRand::with_seed(derive_u64(salt, seed, Render, round_idx))
  let tau = @cap_math.TAU
  let w = cfg.width
  let h = cfg.height
  let scale = cfg.scale()
  let radius = BEAD_RADIUS * scale + 0.55F
  let sky = Sky::new(w, h, rng)
  let init_cap = 6144
  let canvas : Canvas = {
    w,
    h,
    scale,
    radius,
    inv_r2: 1.0F / (radius * radius),
    tint_r: sky.tint_r,
    tint_g: sky.tint_g,
    tint_b: sky.tint_b,
    frame: 0,
    count: 0,
    cap: init_cap,
    bx: FixedArray::make(init_cap, 0.0F),
    by: FixedArray::make(init_cap, 0.0F),
    br: FixedArray::make(init_cap, 0.0F),
    bg: FixedArray::make(init_cap, 0.0F),
    bb: FixedArray::make(init_cap, 0.0F),
    rgb: FixedArray::make(w * h * 3, b'\x00'),
  }
  let cx = FixedArray::makei(COUNT, i => {
    Float::from_int(layout.slot_x.unsafe_get(i)) / scale
  })
  let cy = FixedArray::makei(COUNT, i => {
    Float::from_int(layout.slot_y.unsafe_get(i)) / scale
  })
  // SoA fill particles across all 12 figures
  let max_parts = COUNT * 110
  let part_x = FixedArray::make(max_parts, 0.0F)
  let part_y = FixedArray::make(max_parts, 0.0F)
  let part_pow = FixedArray::make(max_parts, 0.0F)
  let part_meta = FixedArray::make(max_parts, 0)
  let part_sin = FixedArray::make(max_parts, 0.0F)
  let part_cos = FixedArray::make(max_parts, 0.0F)
  let part_vs = FixedArray::make(max_parts, 0.0F)
  let part_vc = FixedArray::make(max_parts, 0.0F)
  let mut part_len = 0

  let fig_shape = FixedArray::make(COUNT, shape_table.unsafe_get(0))
  let fig_phase = FixedArray::make(COUNT, 0.0F)
  let fig_p_s = FixedArray::make(COUNT, 0.0F)
  let fig_p_c = FixedArray::make(COUNT, 0.0F)
  let fig_start = FixedArray::make(COUNT, 0)
  let fig_end = FixedArray::make(COUNT, 0)

  let total_beads = COUNT * SHAPE_BEAD
  let bead_pow = FixedArray::make(total_beads, 0.0F)
  let bead_meta = FixedArray::make(total_beads, 0)
  let bead_sin = FixedArray::make(total_beads, 0.0F)
  let bead_cos = FixedArray::make(total_beads, 0.0F)

  for f = 0; f < COUNT; f = f + 1 {
    let icon = layout.slot_icon.unsafe_get(f)
    let sh = shape_table.unsafe_get(icon)
    fig_shape.unsafe_set(f, sh)
    fig_start.unsafe_set(f, part_len)
    for _ in 0..<110 {
      let x = 66.0F * rng.f32() - 33.0F
      let y = 66.0F * rng.f32() - 33.0F
      if sh.contains(x, y) {
        let (pw, mt) = sample_glow(FILL_GAIN, rng)
        let ph = rng.f32().to_double() * tau
        part_x.unsafe_set(part_len, x)
        part_y.unsafe_set(part_len, y)
        part_pow.unsafe_set(part_len, pw)
        part_meta.unsafe_set(part_len, mt)
        part_sin.unsafe_set(
          part_len,
          Float::from_double(@cap_math.fast_sin(ph)),
        )
        part_cos.unsafe_set(
          part_len,
          Float::from_double(@cap_math.fast_cos(ph)),
        )
        let vy_d = (y * 0.14F).to_double()
        part_vs.unsafe_set(
          part_len,
          Float::from_double(@cap_math.fast_sin(vy_d)),
        )
        part_vc.unsafe_set(
          part_len,
          Float::from_double(@cap_math.fast_cos(vy_d)),
        )
        part_len += 1
      }
    }
    fig_end.unsafe_set(f, part_len)
    let fph = rng.f32().to_double() * tau
    fig_phase.unsafe_set(f, Float::from_double(fph))
    fig_p_s.unsafe_set(f, Float::from_double(@cap_math.fast_sin(fph)))
    fig_p_c.unsafe_set(f, Float::from_double(@cap_math.fast_cos(fph)))
    let bbase = f * SHAPE_BEAD
    for b = 0; b < SHAPE_BEAD; b = b + 1 {
      let (pw, mt) = sample_glow(RIM_GAIN, rng)
      let ph = rng.f32().to_double() * tau
      let bi = bbase + b
      bead_pow.unsafe_set(bi, pw)
      bead_meta.unsafe_set(bi, mt)
      bead_sin.unsafe_set(bi, Float::from_double(@cap_math.fast_sin(ph)))
      bead_cos.unsafe_set(bi, Float::from_double(@cap_math.fast_cos(ph)))
    }
  }

  // Background dust
  let width_u = Float::from_int(w) / scale
  let height_u = Float::from_int(h) / scale
  let col_cov = compute_axis_coverage(width_u, cx)
  let row_cov = compute_axis_coverage(height_u, cy)
  let dust_n = (width_u * height_u / 46.0F).to_int()
  let dust_x = FixedArray::make(dust_n, 0.0F)
  let dust_y = FixedArray::make(dust_n, 0.0F)
  let dust_pow = FixedArray::make(dust_n, 0.0F)
  let dust_meta = FixedArray::make(dust_n, 0)
  let dust_near = FixedArray::make(dust_n, 0U)
  let dust_sin0 = FixedArray::make(dust_n, 0.0F)
  let dust_sin1 = FixedArray::make(dust_n, 0.0F)
  let dust_cos0 = FixedArray::make(dust_n, 0.0F)
  let dust_cos1 = FixedArray::make(dust_n, 0.0F)
  for i = 0; i < dust_n; i = i + 1 {
    let dx = width_u * rng.f32()
    let dy = height_u * rng.f32()
    let (pw, mt) = sample_glow(DUST_GAIN, rng)
    let ph = rng.f32().to_double() * tau
    let near = if (i & 3) == 0 {
      0U
    } else {
      col_cov.unsafe_get(dx.to_int()) & row_cov.unsafe_get(dy.to_int())
    }
    let s = Float::from_double(@cap_math.fast_sin(ph))
    let c = Float::from_double(@cap_math.fast_cos(ph))
    let sx = Float::from_double(@cap_math.fast_sin((dy * 0.05F).to_double()))
    let cx_v = Float::from_double(@cap_math.fast_cos((dy * 0.05F).to_double()))
    let sy = Float::from_double(@cap_math.fast_sin((dx * 0.04F).to_double()))
    let cy_v = Float::from_double(@cap_math.fast_cos((dx * 0.04F).to_double()))
    dust_x.unsafe_set(i, dx)
    dust_y.unsafe_set(i, dy)
    dust_pow.unsafe_set(i, pw)
    dust_meta.unsafe_set(i, mt)
    dust_near.unsafe_set(i, near)
    dust_sin0.unsafe_set(i, 2.2F * cx_v - 1.25F * s)
    dust_sin1.unsafe_set(i, 1.25F * c - 2.2F * cy_v)
    dust_cos0.unsafe_set(i, 2.2F * sx + 1.25F * c)
    dust_cos1.unsafe_set(i, 2.2F * sy + 1.25F * s)
  }

  // Light trails
  let trail_x = FixedArray::make(RENDER_TRAIL, 0.0F)
  let trail_y = FixedArray::make(RENDER_TRAIL, 0.0F)
  let trail_pow = FixedArray::make(RENDER_TRAIL, 0.0F)
  let trail_meta = FixedArray::make(RENDER_TRAIL, 0)
  let trail_phase = FixedArray::make(RENDER_TRAIL, 0.0F)
  let trail_bend = FixedArray::make(RENDER_TRAIL, 0.0F)
  for i = 0; i < RENDER_TRAIL; i = i + 1 {
    let tx = width_u * rng.f32()
    let ty = height_u * rng.f32()
    let (pw, mt) = sample_glow(DUST_GAIN, rng)
    let ph = Float::from_double(rng.f32().to_double() * tau)
    trail_x.unsafe_set(i, tx)
    trail_y.unsafe_set(i, ty)
    trail_pow.unsafe_set(i, pw)
    trail_meta.unsafe_set(i, mt)
    trail_phase.unsafe_set(i, ph)
    trail_bend.unsafe_set(
      i,
      0.04F * Float::from_double(@cap_math.fast_cos(ph.to_double())),
    )
  }

  let anim = @webp.Vp8AnimEncoder(w, h, quality=cfg.quality, effort=1) catch {
    _ => raise WebpEncode
  }

  let pose_x = FixedArray::make(COUNT, 0.0F)
  let pose_y = FixedArray::make(COUNT, 0.0F)
  let pose_s = FixedArray::make(COUNT, 0.0F)
  let pose_c = FixedArray::make(COUNT, 0.0F)
  let pose_ph = FixedArray::make(COUNT, 0.0F)
  let rip_s = FixedArray::make(SHAPE_BEAD, 0.0F)
  let rip_c = FixedArray::make(SHAPE_BEAD, 0.0F)

  for fr = 0; fr < RENDER_FRAMES; fr = fr + 1 {
    canvas.frame = fr
    canvas.count = 0
    let t_d = tau * fr.to_double() / RENDER_FRAMES.to_double()
    let t = Float::from_double(t_d)
    let sin_t = Float::from_double(@cap_math.fast_sin(t_d))
    let cos_t = Float::from_double(@cap_math.fast_cos(t_d))
    sky.paint(w, h, sin_t, cos_t, canvas.rgb)

    for i = 0; i < COUNT; i = i + 1 {
      let ph = fig_phase.unsafe_get(i) + (if (i & 1) == 0 { t } else { -t })
      let tilt = 0.075F * fast_sin_f32(ph + 0.25F)
      pose_s.unsafe_set(i, fast_sin_f32(tilt))
      pose_c.unsafe_set(i, fast_cos_f32(tilt))
      pose_x.unsafe_set(i, cx.unsafe_get(i) + 5.8F * fast_sin_f32(ph))
      pose_y.unsafe_set(i, cy.unsafe_get(i) + 5.2F * fast_cos_f32(ph))
      pose_ph.unsafe_set(i, ph)
    }

    // Background dust masked against moving icon silhouettes
    for i = 0; i < dust_n; i = i + 1 {
      let x = dust_x.unsafe_get(i) +
        dust_sin0.unsafe_get(i) * sin_t +
        dust_cos0.unsafe_get(i) * cos_t
      let y = dust_y.unsafe_get(i) +
        dust_sin1.unsafe_get(i) * sin_t +
        dust_cos1.unsafe_get(i) * cos_t
      let mut mask = dust_near.unsafe_get(i)
      let mut occluded = false
      while mask != 0U {
        let fig_i = mask.ctz()
        if pose_covers(
            pose_x.unsafe_get(fig_i),
            pose_y.unsafe_get(fig_i),
            pose_s.unsafe_get(fig_i),
            pose_c.unsafe_get(fig_i),
            pose_ph.unsafe_get(fig_i),
            x,
            y,
            fig_shape.unsafe_get(fig_i),
          ) {
          occluded = true
          break
        }
        mask = mask & (mask - 1U)
      }
      if !occluded {
        canvas.bead(x, y, dust_pow.unsafe_get(i), dust_meta.unsafe_get(i), 0)
      }
    }

    // Precompute rim ripple packet for this frame
    for b = 0; b < SHAPE_BEAD; b = b + 1 {
      let ph = tau * b.to_double() / SHAPE_BEAD.to_double()
      let ang = ph * 5.0 - 2.0 * t_d + 0.33 * @cap_math.fast_sin(ph * 3.0 + t_d)
      rip_s.unsafe_set(b, Float::from_double(@cap_math.fast_sin(ang)))
      rip_c.unsafe_set(b, Float::from_double(@cap_math.fast_cos(ang)))
    }

    // Draw figures: fill particles + rim wave beads
    for f = 0; f < COUNT; f = f + 1 {
      let sh = fig_shape.unsafe_get(f)
      let px = pose_x.unsafe_get(f)
      let py = pose_y.unsafe_get(f)
      let ps = pose_s.unsafe_get(f)
      let pc = pose_c.unsafe_get(f)
      let pph = pose_ph.unsafe_get(f)
      let s0 = fig_start.unsafe_get(f)
      let s1 = fig_end.unsafe_get(f)
      for p = s0; p < s1; p = p + 1 {
        let meta = part_meta.unsafe_get(p)
        let offset = (meta >> 8) & 0xff
        let sum = fr + offset
        let rem = if sum >= RENDER_FRAMES { sum - RENDER_FRAMES } else { sum }
        if rem < FILL_PAUSE {
          continue
        }
        let psn = part_sin.unsafe_get(p)
        let pcs = part_cos.unsafe_get(p)
        let s = sin_t * pcs + cos_t * psn
        let c = cos_t * pcs - sin_t * psn
        let u0 = part_x.unsafe_get(p)
        let v0 = part_y.unsafe_get(p)
        let u = u0 +
          1.5F * (part_vs.unsafe_get(p) * cos_t + part_vc.unsafe_get(p) * sin_t) +
          s
        let v = v0 + 1.4F * fast_cos_f32(u * 0.12F - t) + c
        let pu = pose_u(pph, u, v)
        let pv = pose_v(pph, pu, v)
        canvas.bead(
          px + pc * pu - ps * pv,
          py + ps * pu + pc * pv,
          part_pow.unsafe_get(p),
          meta,
          0,
        )
      }
      let f_s = fig_p_s.unsafe_get(f)
      let f_c = fig_p_c.unsafe_get(f)
      let bbase = f * SHAPE_BEAD
      for b = 0; b < SHAPE_BEAD; b = b + 1 {
        let rs = rip_s.unsafe_get(b)
        let rc = rip_c.unsafe_get(b)
        let wave = rc * f_c - rs * f_s
        if wave < RIM_CUTOFF {
          continue
        }
        let bi = bbase + b
        let bsn = bead_sin.unsafe_get(bi)
        let bcs = bead_cos.unsafe_get(bi)
        let s = bsn * cos_t + bcs * sin_t
        let c = bcs * cos_t - bsn * sin_t
        let p = Float::from_int(b * 2) + s * (0.007F * 192.0F)
        let start = p.to_double().floor().to_int()
        let si = (start + SHAPE_STEPS) % SHAPE_STEPS
        let snext = (si + 1) % SHAPE_STEPS
        let sf = p - Float::from_int(start)
        let rx0 = sh.sample_x(si, snext, sf) + c
        let ry0 = sh.sample_y(si, snext, sf) + s
        let shift = ((wave - RIM_CUTOFF) * 4.0F).to_int()
        let pu = pose_u(pph, rx0, ry0)
        let pv = pose_v(pph, pu, ry0)
        canvas.bead(
          px + pc * pu - ps * pv,
          py + ps * pu + pc * pv,
          bead_pow.unsafe_get(bi),
          bead_meta.unsafe_get(bi),
          shift,
        )
      }
    }

    // Draw drifting particle trails
    for i = 0; i < RENDER_TRAIL; i = i + 1 {
      let ph = trail_phase.unsafe_get(i) + t
      let dy = fast_sin_f32(ph)
      let dx = fast_cos_f32(ph)
      let ang = trail_phase.unsafe_get(i) + 0.29F * dy
      let s = fast_sin_f32(ang)
      let c = fast_cos_f32(ang)
      let bend = trail_bend.unsafe_get(i)
      let tx = trail_x.unsafe_get(i) + 3.0F * dx
      let ty = trail_y.unsafe_get(i) + 3.0F * dy
      let pw = trail_pow.unsafe_get(i)
      let mt = trail_meta.unsafe_get(i)
      for k = 0; k < 7; k = k + 1 {
        let u = Float::from_int(k - 3) * 3.0F + 1.6F * dy
        let v = u * u * bend
        canvas.bead(tx + u * c - v * s, ty + u * s + v * c, pw, mt, k)
      }
    }

    canvas.flush()
    anim.add_frame_rgb_fixedarray(canvas.rgb, RENDER_FRAME_MS) catch {
      _ => raise WebpEncode
    }
  }
  let webp = anim.finalize() catch { _ => raise WebpEncode }
  let tips : Array[String] = []
  for i = 0; i < CLICK_COUNT; i = i + 1 {
    tips.push(fig_shape.unsafe_get(layout.pick.unsafe_get(i)).svg)
  }
  { kind: Icon, tips, webp, }
}
