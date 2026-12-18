///|
/// Wasm / Wasm-GC SIMD128 (`V128`) accelerated byte scanners.

///|
#inline
#warnings("-alert_experimental")
fn load_v128(d : Bytes, offset : Int32) -> V128 {
  d.unsafe_extract_v128_aligned(offset)
}

///|
#warnings("-alert_experimental")
pub fn find_byte(d : Bytes, from : Int32, end : Int32, target : Byte) -> Int32 {
  let mut i = from
  if end - i >= 16 {
    let vt = @simd.i8x16_splat(target)
    while i + 16 <= end {
      let eq = @simd.i8x16_eq(load_v128(d, i), vt)
      let m = @simd.i8x16_bitmask(eq)
      if m != 0 {
        return i + m.ctz()
      }
      i += 16
    }
  }
  @scalar.find_byte(d, i, end, target)
}

///|
pub fn find_lf(d : Bytes, from : Int32, end : Int32) -> Int32 {
  find_byte(d, from, end, b'\n')
}

///|
#warnings("-alert_experimental")
pub fn find_crlf(d : Bytes, from : Int32, end : Int32) -> Int32 {
  if end - from < 2 {
    return -1
  }
  let mut i = from + 1
  if end - i >= 16 {
    let vlf = @simd.i8x16_splat(b'\n')
    while i + 16 <= end {
      let eq = @simd.i8x16_eq(load_v128(d, i), vlf)
      let mut m = @simd.i8x16_bitmask(eq)
      while m != 0 {
        let bit = m.ctz()
        let pos = i + bit
        if d.unsafe_get(pos - 1) == b'\r' {
          return pos - 1
        }
        m = m & (m - 1)
      }
      i += 16
    }
  }
  while i < end {
    if d.unsafe_get(i) == b'\n' && d.unsafe_get(i - 1) == b'\r' {
      return i - 1
    }
    i += 1
  }
  -1
}

///|
#warnings("-alert_experimental")
pub fn find_crlf2(d : Bytes, from : Int32, end : Int32) -> Int32 {
  if end - from < 4 {
    return -1
  }
  let mut i = from + 3
  if end - i >= 16 {
    let vlf = @simd.i8x16_splat(b'\n')
    while i + 16 <= end {
      let eq = @simd.i8x16_eq(load_v128(d, i), vlf)
      let mut m = @simd.i8x16_bitmask(eq)
      while m != 0 {
        let bit = m.ctz()
        let pos = i + bit
        if d.unsafe_get(pos - 1) == b'\r' &&
          d.unsafe_get(pos - 2) == b'\n' &&
          d.unsafe_get(pos - 3) == b'\r' {
          return pos - 3
        }
        m = m & (m - 1)
      }
      i += 16
    }
  }
  while i < end {
    if d.unsafe_get(i) == b'\n' &&
      d.unsafe_get(i - 1) == b'\r' &&
      d.unsafe_get(i - 2) == b'\n' &&
      d.unsafe_get(i - 3) == b'\r' {
      return i - 3
    }
    i += 1
  }
  -1
}

///|
#warnings("-alert_experimental")
pub fn is_all_ascii(d : Bytes, from : Int32, end : Int32) -> Bool {
  let mut i = from
  if end - i >= 16 {
    let mut acc = @simd.i8x16_splat(b'\x00')
    while i + 16 <= end {
      acc = @simd.v128_or_(acc, load_v128(d, i))
      i += 16
    }
    if @simd.i8x16_bitmask(acc) != 0 {
      return false
    }
  }
  @scalar.is_all_ascii(d, i, end)
}

///|
#warnings("-alert_experimental")
pub fn has_bad_ctl(
  d : Bytes,
  from : Int32,
  end : Int32,
  allow_tab : Bool,
) -> Bool {
  let mut i = from
  if end - i >= 16 {
    let v_lim = @simd.i8x16_splat(b'\x20')
    let v_del = @simd.i8x16_splat(b'\x7f')
    let v_tab = @simd.i8x16_splat(b'\t')
    while i + 16 <= end {
      let vec = load_v128(d, i)
      let raw_ctl = @simd.v128_or_(
        @simd.i8x16_lt_u(vec, v_lim),
        @simd.i8x16_eq(vec, v_del),
      )
      let ctl = if allow_tab {
        @simd.v128_andnot(raw_ctl, @simd.i8x16_eq(vec, v_tab))
      } else {
        raw_ctl
      }
      if @simd.v128_any_true(ctl) {
        return true
      }
      i += 16
    }
  }
  @scalar.has_bad_ctl(d, i, end, allow_tab)
}

///|
#warnings("-alert_experimental")
pub fn scan_field_value(d : Bytes, from : Int32, end : Int32) -> (Bool, Bool) {
  let mut i = from
  let mut non_ascii = false
  let mut bad_ctl = false
  if end - i >= 16 {
    let v_lim = @simd.i8x16_splat(b'\x20')
    let v_del = @simd.i8x16_splat(b'\x7f')
    let v_tab = @simd.i8x16_splat(b'\t')
    let v_hi = @simd.i8x16_splat(b'\x7f')
    while i + 16 <= end {
      let vec = load_v128(d, i)
      let ctl = @simd.v128_andnot(
        @simd.v128_or_(@simd.i8x16_lt_u(vec, v_lim), @simd.i8x16_eq(vec, v_del)),
        @simd.i8x16_eq(vec, v_tab),
      )
      if @simd.v128_any_true(ctl) {
        bad_ctl = true
        break
      }
      if @simd.v128_any_true(@simd.i8x16_gt_u(vec, v_hi)) {
        non_ascii = true
      }
      i += 16
    }
  }
  if !bad_ctl && i < end {
    let (tail_bad, tail_non_ascii) = @scalar.scan_field_value(d, i, end)
    bad_ctl = tail_bad
    non_ascii = non_ascii || tail_non_ascii
  }
  if bad_ctl && !non_ascii {
    non_ascii = !is_all_ascii(d, from, end)
  }
  (bad_ctl, non_ascii)
}

///|
#warnings("-alert_experimental")
pub fn eq_ascii_ignore_case(
  a : Bytes,
  a_off : Int32,
  b : Bytes,
  b_off : Int32,
  len : Int32,
) -> Bool {
  let mut i = 0
  if len >= 16 {
    let v_zero = @simd.i8x16_splat(b'\x00')
    let v_20 = @simd.i8x16_splat(b'\x20')
    let v_a = @simd.i8x16_splat(b'a')
    let v_z = @simd.i8x16_splat(b'z')
    while i + 16 <= len {
      let va = load_v128(a, a_off + i)
      let vb = load_v128(b, b_off + i)
      let diff = @simd.v128_xor(va, vb)
      if @simd.v128_any_true(diff) {
        if @simd.v128_any_true(@simd.v128_andnot(diff, v_20)) {
          return false
        }
        let lower = @simd.v128_or_(va, v_20)
        let not_alpha = @simd.v128_or_(
          @simd.i8x16_lt_u(lower, v_a),
          @simd.i8x16_gt_u(lower, v_z),
        )
        let bad = @simd.v128_and_(@simd.i8x16_ne(diff, v_zero), not_alpha)
        if @simd.v128_any_true(bad) {
          return false
        }
      }
      i += 16
    }
  }
  @scalar.eq_ascii_ignore_case(a, a_off + i, b, b_off + i, len - i)
}
