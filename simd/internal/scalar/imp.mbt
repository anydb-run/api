///|
/// Portable pure MoonBit SWAR + scalar byte scanning.

///|
const ONES64 : UInt64 = 0x0101_0101_0101_0101UL

///|
const HIGHS64 : UInt64 = 0x8080_8080_8080_8080UL

///|
const SPACES64 : UInt64 = 0x2020_2020_2020_2020UL

///|
const DEL64 : UInt64 = 0x7F7F_7F7F_7F7F_7F7FUL

///|
const ALL_ONES64 : UInt64 = 0xFFFF_FFFF_FFFF_FFFFUL

///|
#inline
pub fn find_byte(d : Bytes, from : Int32, end : Int32, target : Byte) -> Int32 {
  let mut i = from
  if end - i >= 8 {
    let mask = target.to_uint64() * ONES64
    while i + 8 <= end {
      let x = d.unsafe_read_uint64_le(i) ^ mask
      let has_zero = (x - ONES64) & (x ^ ALL_ONES64) & HIGHS64
      if has_zero != 0UL {
        return i + (has_zero.ctz() >> 3)
      }
      i += 8
    }
  }
  while i < end {
    if d.unsafe_get(i) == target {
      return i
    }
    i += 1
  }
  -1
}

///|
#inline
pub fn find_lf(d : Bytes, from : Int32, end : Int32) -> Int32 {
  find_byte(d, from, end, b'\n')
}

///|
#inline
pub fn find_crlf(d : Bytes, from : Int32, end : Int32) -> Int32 {
  if end - from < 2 {
    return -1
  }
  let mut i = from + 1
  if end - i >= 8 {
    let lf_mask = 0x0A0A_0A0A_0A0A_0A0AUL
    while i + 8 <= end {
      let x = d.unsafe_read_uint64_le(i) ^ lf_mask
      let mut hz = (x - ONES64) & (x ^ ALL_ONES64) & HIGHS64
      while hz != 0UL {
        let pos = i + (hz.ctz() >> 3)
        if d.unsafe_get(pos - 1) == b'\r' {
          return pos - 1
        }
        hz = hz & (hz - 1UL)
      }
      i += 8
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
#inline
pub fn find_crlf2(d : Bytes, from : Int32, end : Int32) -> Int32 {
  if end - from < 4 {
    return -1
  }
  let mut i = from + 3
  if end - i >= 8 {
    let lf_mask = 0x0A0A_0A0A_0A0A_0A0AUL
    while i + 8 <= end {
      let x = d.unsafe_read_uint64_le(i) ^ lf_mask
      let mut hz = (x - ONES64) & (x ^ ALL_ONES64) & HIGHS64
      while hz != 0UL {
        let pos = i + (hz.ctz() >> 3)
        if d.unsafe_get(pos - 1) == b'\r' &&
          d.unsafe_get(pos - 2) == b'\n' &&
          d.unsafe_get(pos - 3) == b'\r' {
          return pos - 3
        }
        hz = hz & (hz - 1UL)
      }
      i += 8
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
#inline
pub fn is_all_ascii(d : Bytes, from : Int32, end : Int32) -> Bool {
  let mut i = from
  if end - i >= 8 {
    let mut acc = 0UL
    while i + 8 <= end {
      acc = acc | d.unsafe_read_uint64_le(i)
      i += 8
    }
    if (acc & HIGHS64) != 0UL {
      return false
    }
  }
  while i < end {
    if d.unsafe_get(i) >= b'\x80' {
      return false
    }
    i += 1
  }
  true
}

///|
#inline
fn is_bad_ctl_byte(b : Byte, allow_tab : Bool) -> Bool {
  (b < b' ' && !(allow_tab && b == b'\t')) || b == b'\x7f'
}

///|
#inline
pub fn has_bad_ctl(
  d : Bytes,
  from : Int32,
  end : Int32,
  allow_tab : Bool,
) -> Bool {
  let mut i = from
  while i + 8 <= end {
    let w = d.unsafe_read_uint64_le(i)
    let lt20 = (w - SPACES64) & (w ^ ALL_ONES64) & HIGHS64
    let xd = w ^ DEL64
    let eq7f = (xd - ONES64) & (xd ^ ALL_ONES64) & HIGHS64
    if (lt20 | eq7f) != 0UL {
      if !allow_tab {
        return true
      }
      for j in 0..<8 {
        if is_bad_ctl_byte(d.unsafe_get(i + j), true) {
          return true
        }
      }
    }
    i += 8
  }
  while i < end {
    if is_bad_ctl_byte(d.unsafe_get(i), allow_tab) {
      return true
    }
    i += 1
  }
  false
}

///|
/// Returns `(bad_ctl, non_ascii)` where `bad_ctl` uses `allow_tab = true`.
/// When `bad_ctl` is true, `non_ascii` still reflects whether any byte in
/// `d[from..end)` is `>= 0x80` so all SIMD widths produce identical outputs.
pub fn scan_field_value(d : Bytes, from : Int32, end : Int32) -> (Bool, Bool) {
  let mut i = from
  let mut non_ascii = false
  let mut bad_ctl = false
  while i + 8 <= end {
    let w = d.unsafe_read_uint64_le(i)
    if (w & HIGHS64) != 0UL {
      non_ascii = true
    }
    let lt20 = (w - SPACES64) & (w ^ ALL_ONES64) & HIGHS64
    let xd = w ^ DEL64
    let eq7f = (xd - ONES64) & (xd ^ ALL_ONES64) & HIGHS64
    if (lt20 | eq7f) != 0UL {
      for j in 0..<8 {
        if is_bad_ctl_byte(d.unsafe_get(i + j), true) {
          bad_ctl = true
          break
        }
      }
      if bad_ctl {
        break
      }
    }
    i += 8
  }
  if !bad_ctl {
    while i < end {
      let b = d.unsafe_get(i)
      if b >= b'\x80' {
        non_ascii = true
      }
      if is_bad_ctl_byte(b, true) {
        bad_ctl = true
        break
      }
      i += 1
    }
  }
  if bad_ctl && !non_ascii {
    non_ascii = !is_all_ascii(d, from, end)
  }
  (bad_ctl, non_ascii)
}

///|
#inline
pub fn eq_ascii_ignore_case(
  a : Bytes,
  a_off : Int32,
  b : Bytes,
  b_off : Int32,
  len : Int32,
) -> Bool {
  let mut i = 0
  while i + 8 <= len {
    let wa = a.unsafe_read_uint64_le(a_off + i)
    let wb = b.unsafe_read_uint64_le(b_off + i)
    if wa != wb {
      let diff = wa ^ wb
      if (diff & 0xDFDF_DFDF_DFDF_DFDFUL) != 0UL {
        return false
      }
      for j in 0..<8 {
        let ca = a.unsafe_get(a_off + i + j).to_int()
        let cb = b.unsafe_get(b_off + i + j).to_int()
        if ca != cb {
          let da = ca | 32
          if da != (cb | 32) || da < 97 || da > 122 {
            return false
          }
        }
      }
    }
    i += 8
  }
  while i < len {
    let ca = a.unsafe_get(a_off + i).to_int()
    let cb = b.unsafe_get(b_off + i).to_int()
    if ca != cb {
      let da = ca | 32
      if da != (cb | 32) || da < 97 || da > 122 {
        return false
      }
    }
    i += 1
  }
  true
}
