///|
/// Pure math constants and polynomial `sin`/`cos`/`exp` helpers for `captcha`,
/// avoiding `moonbitlang/core/math` (`rem_pio2` + heavy libm tables) in `wasm-gc`.
pub const PI : Double = 3.141592653589793

///|
pub const TAU : Double = 6.283185307179586

///|
const HALF_PI : Double = 1.5707963267948966

///|
const INV_TAU : Double = 0.15915494309189535

///|
const LOG2E : Double = 1.4426950408889634

///|
const LN2_HI : Double = 0.6931471803691238

///|
const LN2_LO : Double = 1.9082149292705877e-10

///|
/// Evaluate `sin(x)` with Cody-Waite reduction and a degree-11 polynomial (< 1e-9 error).
pub fn fast_sin(x : Double) -> Double {
  let k = (x * INV_TAU).round()
  let mut r = x - k * TAU
  if r > HALF_PI {
    r = PI - r
  } else if r < -HALF_PI {
    r = -PI - r
  }
  let r2 = r * r
  r *
  (
    1.0 +
    r2 *
    (
      -0.16666666666666666 +
      r2 *
      (
        0.008333333333333333 +
        r2 *
        (
          -0.0001984126984126984 +
          r2 *
          (
            2.7557319223985893e-6 +
            r2 *
            (
              -2.505210838544172e-8 +
              r2 * (1.6059043836821613e-10 - r2 * 7.647163731819816e-13)
            )
          )
        )
      )
    )
  )
}

///|
/// Evaluate `cos(x)` via `fast_sin(x + PI/2)`.
#inline
pub fn fast_cos(x : Double) -> Double {
  fast_sin(x + HALF_PI)
}

///|
/// Evaluate `exp(x)` with IEEE-754 power-of-two scaling (< 1e-8 relative error).
pub fn fast_exp(x : Double) -> Double {
  if x < -708.0 {
    return 0.0
  }
  if x > 709.0 {
    return 1.0 / 0.0
  }
  let k = (x * LOG2E).round()
  let r = x - k * LN2_HI - k * LN2_LO
  let p = 1.0 +
    r *
    (
      1.0 +
      r *
      (
        0.5 +
        r *
        (
          0.16666666666666666 +
          r *
          (
            0.041666666666666664 +
            r *
            (
              0.008333333333333333 +
              r * (0.001388888888888889 + r * 0.0001984126984126984)
            )
          )
        )
      )
    )
  let pow2 = ((k.to_int64() + 1023L) << 52).reinterpret_as_double()
  p * pow2
}

///|
/// Map phase angle `h` on the RGB color wheel to normalized `(r, g, b)` floats.
#inline
pub fn wheel_rgb(h : Double) -> (Float, Float, Float) {
  let s = Float::from_double(fast_sin(h))
  let c = Float::from_double(fast_cos(h))
  let mid = 0.5F - 0.25F * c
  let side = 0.433_012_7F * s
  (0.5F + 0.5F * c, mid + side, mid - side)
}
