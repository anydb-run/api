// 12 precomputed vector shapes, 68×68 bitmasks, 192 equal-arc path samples, and SVG hints

///|
const SHAPE_GRID : Int32 = 68

///|
const SHAPE_BEAD : Int32 = 96

///|
const SHAPE_STEPS : Int32 = SHAPE_BEAD * 2

///|
const SHAPE_MASK_WORDS : Int32 = (68 * 68 + 63) / 64

///|
const SHAPE_HALF : Float = 34.0F

///|
#unsafe_cycle_free
priv struct Shape {
  mask : FixedArray[UInt64]
  path_x : FixedArray[Float]
  path_y : FixedArray[Float]
  svg : String
}

///|
fn append_arc(
  pts : Array[(Float, Float)],
  x : Float,
  y : Float,
  r : Float,
  start : Double,
  end : Double,
) -> Unit {
  for i = 0; i <= 32; i = i + 1 {
    let a = start + (end - start) * i.to_double() / 32.0
    let s = Float::from_double(@cap_math.fast_sin(a))
    let c = Float::from_double(@cap_math.fast_cos(a))
    pts.push((x + c * r, y + s * r))
  }
}

///|
fn push_poly(
  pts : Array[(Float, Float)],
  coords : ReadOnlyArray[Int32],
) -> Unit {
  let n = coords.length()
  let mut i = 0
  while i + 1 < n {
    pts.push(
      (
        Float::from_int(coords.unsafe_get(i)),
        Float::from_int(coords.unsafe_get(i + 1)),
      ),
    )
    i += 2
  }
}

///|
fn shape_outline(id : Int32) -> Array[(Float, Float)] {
  let pi = @cap_math.PI
  let tau = @cap_math.TAU
  let pts : Array[(Float, Float)] = []
  match id {
    0 => {
      for i = 0; i < 10; i = i + 1 {
        let a = pi * i.to_double() / 5.0
        let s = Float::from_double(@cap_math.fast_sin(a))
        let c = Float::from_double(@cap_math.fast_cos(a))
        let r : Float = if i % 2 == 0 { 33.0F } else { 16.0F }
        pts.push((s * r, -c * r))
      }
      pts
    }
    1 => {
      // Crescent intersection angles precomputed from circles r=30@(0,0) and r=27@(16,-10)
      let a = -0.5585993153435624
      let b = 1.086579078765983
      let g = 1.3882097988512587
      append_arc(pts, 0.0F, 0.0F, 30.0F, a + b, a + tau - b)
      append_arc(pts, 16.0F, -10.0F, 27.0F, a + pi + g, a + pi - g)
      pts
    }
    2 => {
      append_arc(pts, 15.0F, -10.0F, 15.0F, -pi, pi / 4.0)
      pts.push((0.0F, 26.0F))
      append_arc(pts, -15.0F, -10.0F, 15.0F, pi * 0.75, tau)
      pts
    }
    3 => {
      push_poly(pts, [
        -9, -27, 9, -27, 9, -9, 27, -9, 27, 9, 9, 9, 9, 27, -9, 27, -9, 9, -27, 9,
        -27, -9, -9, -9,
      ])
      pts
    }
    4 => {
      push_poly(pts, [-2, -29, 19, -29, 4, -6, 22, -6, -15, 30, -6, 4, -23, 4])
      pts
    }
    5 => {
      push_poly(pts, [-29, -3, -20, -12, -8, 2, 20, -26, 29, -17, -8, 25])
      pts
    }
    6 => {
      push_poly(pts, [-30, -9, 2, -9, 2, -26, 30, 0, 2, 26, 2, 9, -30, 9])
      pts
    }
    7 => {
      push_poly(pts, [0, -30, 27, 0, 0, 30, -27, 0])
      pts
    }
    8 => {
      push_poly(pts, [
        -30, -20, -13, -5, 0, -28, 13, -5, 30, -20, 22, 21, -22, 21,
      ])
      pts
    }
    9 => {
      append_arc(pts, 0.0F, 0.0F, 26.0F, 0.0, tau)
      pts
    }
    10 => {
      push_poly(pts, [0, -29, 29, 22, -29, 22])
      pts
    }
    _ => {
      pts.push((0.0F, -31.0F))
      append_arc(pts, 0.0F, 7.0F, 21.0F, -0.586, pi + 0.586)
      pts
    }
  }
}

///|
/// Writes a non-negative base-10 integer into `sb` without pulling `Int::to_string` radix tables into Wasm.
fn write_u32_dec(sb : StringBuilder, n : Int32) -> Unit {
  if n >= 10 {
    write_u32_dec(sb, n / 10)
  }
  sb.write_char((48 + n % 10).unsafe_to_char())
}

///|
fn build_hint_svg(points : Array[(Float, Float)]) -> String {
  let mut left = points[0].0
  let mut right = points[0].0
  let mut top = points[0].1
  let mut bottom = points[0].1
  for i = 1; i < points.length(); i = i + 1 {
    let (x, y) = points[i]
    if x < left {
      left = x
    }
    if x > right {
      right = x
    }
    if y < top {
      top = y
    }
    if y > bottom {
      bottom = y
    }
  }
  let cx = (left + right) * 0.5F
  let cy = (top + bottom) * 0.5F
  let sb = StringBuilder(capacity=100 + points.length() * 8)
  sb.write_string(
    "<svg xmlns=\"http://www.w3.org/2000/svg\" viewBox=\"0 0 1024 1024\"><polygon points=\"",
  )
  for p in points {
    let ix = round_f32_pos(512.0F + (p.0 - cx) * 15.0F)
    let iy = round_f32_pos(512.0F + (p.1 - cy) * 15.0F)
    write_u32_dec(sb, ix)
    sb.write_char(',')
    write_u32_dec(sb, iy)
    sb.write_char(' ')
  }
  sb.write_string("\"/></svg>")
  sb.to_string()
}

///|
fn Shape::build(outline : Array[(Float, Float)]) -> Shape {
  let svg = build_hint_svg(outline)
  let closed = outline.copy()
  closed.push(outline[0])
  let edges : Array[(Float, Float, Float, Float, Float, Float)] = []
  let mut end : Float = 0.0F
  for i = 0; i + 1 < closed.length(); i = i + 1 {
    let (x, y) = closed[i]
    let (nx, ny) = closed[i + 1]
    let dx = nx - x
    let dy = ny - y
    let len = (dx * dx + dy * dy).sqrt()
    if len > 0.0F {
      end = end + len
      edges.push((end, x, y, dx, dy, len))
    }
  }
  let path_x = FixedArray::make(SHAPE_STEPS, 0.0F)
  let path_y = FixedArray::make(SHAPE_STEPS, 0.0F)
  let mut idx = 0
  let total_steps = Float::from_int(SHAPE_STEPS)
  for n = 0; n < SHAPE_STEPS; n = n + 1 {
    let pos = Float::from_int(n) * end / total_steps
    while idx + 1 < edges.length() && edges[idx].0 < pos {
      idx += 1
    }
    let (to, x, y, dx, dy, len) = edges[idx]
    let t = 1.0F - (to - pos) / len
    path_x.unsafe_set(n, x + t * dx)
    path_y.unsafe_set(n, y + t * dy)
  }
  let mask = FixedArray::make(SHAPE_MASK_WORDS, 0UL)
  let crossing : Array[Float] = Array(capacity=edges.length())
  for row = 0; row < SHAPE_GRID; row = row + 1 {
    let y = Float::from_int(row) + 0.5F - SHAPE_HALF
    crossing.clear()
    for e in edges {
      let (_, u, v, dx, dy, _) = e
      if (v > y) != (v + dy > y) {
        crossing.push(u + (y - v) * dx / dy)
      }
    }
    crossing.sort_by((a, b) => a.compare(b))
    let mut ci = 0
    while ci + 1 < crossing.length() {
      let left_v = (crossing[ci] + SHAPE_HALF - 0.5F)
        .to_double()
        .ceil()
        .to_int()
      let right_v = (crossing[ci + 1] + SHAPE_HALF - 0.5F)
        .to_double()
        .ceil()
        .to_int()
      let col0 = if left_v < 0 {
        0
      } else if left_v > SHAPE_GRID {
        SHAPE_GRID
      } else {
        left_v
      }
      let col1 = if right_v < 0 {
        0
      } else if right_v > SHAPE_GRID {
        SHAPE_GRID
      } else {
        right_v
      }
      for col = col0; col < col1; col = col + 1 {
        let bit = row * SHAPE_GRID + col
        let widx = bit / 64
        mask.unsafe_set(widx, mask.unsafe_get(widx) | (1UL << (bit % 64)))
      }
      ci += 2
    }
  }
  { mask, path_x, path_y, svg, }
}

///|
#inline
fn Shape::contains(self : Shape, x : Float, y : Float) -> Bool {
  let u = (x + SHAPE_HALF).to_double().floor().to_int()
  let v = (y + SHAPE_HALF).to_double().floor().to_int()
  if u < 0 || u >= SHAPE_GRID || v < 0 || v >= SHAPE_GRID {
    return false
  }
  let bit = v * SHAPE_GRID + u
  (self.mask.unsafe_get(bit / 64) & (1UL << (bit % 64))) != 0UL
}

///|
#inline
fn Shape::sample_x(self : Shape, i : Int32, next : Int32, f : Float) -> Float {
  let x = self.path_x.unsafe_get(i)
  x + f * (self.path_x.unsafe_get(next) - x)
}

///|
#inline
fn Shape::sample_y(self : Shape, i : Int32, next : Int32, f : Float) -> Float {
  let y = self.path_y.unsafe_get(i)
  y + f * (self.path_y.unsafe_get(next) - y)
}

///|
let shape_table : FixedArray[Shape] = FixedArray::makei(COUNT, i => {
  Shape::build(shape_outline(i))
})
