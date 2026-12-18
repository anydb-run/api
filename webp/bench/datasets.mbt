// Deterministic procedural datasets shared bit-for-bit with `script/libwebp_bench.c`

///|
fn gen_photo_rgb(w : Int32, h : Int32) -> FixedArray[Byte] {
  let out = FixedArray::make(w * h * 3, b'\x00')
  for y = 0; y < h; y = y + 1 {
    for x = 0; x < w; x = x + 1 {
      let o = (y * w + x) * 3
      let nx = x * 255 / (w - 1)
      let ny = y * 255 / (h - 1)
      let rip = ((x * 5 + y * 3) & 63) - 32
      let wave = ((x ^ (y * 2)) & 31) - 16
      let mut r = nx + (rip >> 2)
      let mut g = (nx + ny) / 2 + (wave >> 2)
      let mut b = ny - (rip >> 2) + 40
      if r < 0 {
        r = 0
      } else if r > 255 {
        r = 255
      }
      if g < 0 {
        g = 0
      } else if g > 255 {
        g = 255
      }
      if b < 0 {
        b = 0
      } else if b > 255 {
        b = 255
      }
      out.unsafe_set(o, r.to_byte())
      out.unsafe_set(o + 1, g.to_byte())
      out.unsafe_set(o + 2, b.to_byte())
    }
  }
  out
}

///|
fn gen_ui_rgba(w : Int32, h : Int32) -> FixedArray[Byte] {
  let out = FixedArray::make(w * h * 4, b'\x00')
  for y = 0; y < h; y = y + 1 {
    for x = 0; x < w; x = x + 1 {
      let o = (y * w + x) * 4
      let card = x >= 40 && x < w - 40 && y >= 32 && y < h - 32
      let badge = x >= 80 && x < 220 && y >= 80 && y < 160
      let shadow = x >= 48 && x < w - 32 && y >= 40 && y < h - 24 && !card
      if badge {
        out.unsafe_set(o, ((30 + (x - 80)) & 255).to_byte())
        out.unsafe_set(o + 1, ((140 + (y - 80)) & 255).to_byte())
        out.unsafe_set(o + 2, b'\xe8')
        out.unsafe_set(o + 3, b'\xff')
      } else if card {
        let topbar = y < 88
        if topbar {
          out.unsafe_set(o, (24 + x * 40 / w).to_byte())
          out.unsafe_set(o + 1, b'\x3c')
          out.unsafe_set(o + 2, b'\x68')
          out.unsafe_set(o + 3, b'\xff')
        } else {
          out.unsafe_set(o, b'\xf4')
          out.unsafe_set(o + 1, b'\xf6')
          out.unsafe_set(o + 2, b'\xfa')
          out.unsafe_set(o + 3, b'\xff')
        }
      } else if shadow {
        out.unsafe_set(o, b'\x10')
        out.unsafe_set(o + 1, b'\x14')
        out.unsafe_set(o + 2, b'\x20')
        out.unsafe_set(o + 3, b'\x80')
      } else {
        out.unsafe_set(o, b'\x00')
        out.unsafe_set(o + 1, b'\x00')
        out.unsafe_set(o + 2, b'\x00')
        out.unsafe_set(o + 3, b'\x00')
      }
    }
  }
  out
}

///|
fn gen_anim_lossy_frames(
  w : Int32,
  h : Int32,
  count : Int32,
) -> Array[FixedArray[Byte]] {
  let frames : Array[FixedArray[Byte]] = Array(capacity=count)
  for f = 0; f < count; f = f + 1 {
    let buf = FixedArray::make(w * h * 3, b'\x00')
    let cx = 60 + f * 18
    let cy = 70 + f * 13 % 140
    for y = 0; y < h; y = y + 1 {
      for x = 0; x < w; x = x + 1 {
        let o = (y * w + x) * 3
        let mut r = 10 + y * 45 / h
        let mut g = 18 + x * 40 / w
        let mut b = 40 + (x + y) * 50 / (w + h)
        let dx = x - cx
        let dy = y - cy
        let d2 = dx * dx + dy * dy
        if d2 < 900 {
          let glow = (900 - d2) * 180 / 900
          r += glow
          g += glow >> 1
          b += glow >> 2
        }
        if r > 255 {
          r = 255
        }
        if g > 255 {
          g = 255
        }
        if b > 255 {
          b = 255
        }
        buf.unsafe_set(o, r.to_byte())
        buf.unsafe_set(o + 1, g.to_byte())
        buf.unsafe_set(o + 2, b.to_byte())
      }
    }
    frames.push(buf)
  }
  frames
}

///|
fn gen_anim_lossless_frames(
  w : Int32,
  h : Int32,
  count : Int32,
) -> Array[FixedArray[Byte]] {
  let frames : Array[FixedArray[Byte]] = Array(capacity=count)
  for f = 0; f < count; f = f + 1 {
    let buf = FixedArray::make(w * h * 4, b'\x00')
    let sx = 20 + f * 10
    let sy = 24 + f * 6
    for y = 0; y < h; y = y + 1 {
      for x = 0; x < w; x = x + 1 {
        let o = (y * w + x) * 4
        let in_sprite = x >= sx && x < sx + 32 && y >= sy && y < sy + 28
        if in_sprite {
          buf.unsafe_set(o, b'\xff')
          buf.unsafe_set(o + 1, ((60 + f * 20) & 255).to_byte())
          buf.unsafe_set(o + 2, b'\x40')
          buf.unsafe_set(o + 3, b'\xff')
        } else {
          let checker = (((x >> 4) ^ (y >> 4)) & 1) == 0
          buf.unsafe_set(o, if checker { b'\x20' } else { b'\x2a' })
          buf.unsafe_set(o + 1, if checker { b'\x30' } else { b'\x3c' })
          buf.unsafe_set(o + 2, if checker { b'\x50' } else { b'\x62' })
          buf.unsafe_set(o + 3, b'\xff')
        }
      }
    }
    frames.push(buf)
  }
  frames
}
