///|
/// Native C FFI SIMD backend with runtime CPUID/XGETBV dispatch and NEON.

///|
extern "c" fn c_detect_level() -> Int32 = "anydb_simd_detect_level"

///|
extern "c" fn c_active_level() -> Int32 = "anydb_simd_active_level"

///|
extern "c" fn c_set_force_scalar(forced : Int32) = "anydb_simd_set_force_scalar"

///|
#borrow(d)
extern "c" fn c_find_byte(
  d : Bytes,
  from : Int32,
  end : Int32,
  target : Int32,
) -> Int32 = "anydb_simd_find_byte"

///|
#borrow(d)
extern "c" fn c_find_crlf(d : Bytes, from : Int32, end : Int32) -> Int32 = "anydb_simd_find_crlf"

///|
#borrow(d)
extern "c" fn c_find_crlf2(d : Bytes, from : Int32, end : Int32) -> Int32 = "anydb_simd_find_crlf2"

///|
#borrow(d)
extern "c" fn c_is_all_ascii(d : Bytes, from : Int32, end : Int32) -> Int32 = "anydb_simd_is_all_ascii"

///|
#borrow(d)
extern "c" fn c_has_bad_ctl(
  d : Bytes,
  from : Int32,
  end : Int32,
  allow_tab : Int32,
) -> Int32 = "anydb_simd_has_bad_ctl"

///|
#borrow(d)
extern "c" fn c_scan_field_value(d : Bytes, from : Int32, end : Int32) -> Int32 = "anydb_simd_scan_field_value"

///|
#borrow(a, b)
extern "c" fn c_eq_ascii_ignore_case(
  a : Bytes,
  a_off : Int32,
  b : Bytes,
  b_off : Int32,
  len : Int32,
) -> Int32 = "anydb_simd_eq_ascii_ignore_case"

///|
pub fn detect_level_code() -> Int32 {
  c_detect_level()
}

///|
pub fn active_level_code() -> Int32 {
  c_active_level()
}

///|
pub fn set_force_scalar(forced : Bool) -> Unit {
  c_set_force_scalar(if forced { 1 } else { 0 })
}

///|
pub fn find_byte(d : Bytes, from : Int32, end : Int32, target : Byte) -> Int32 {
  if from >= end {
    return -1
  }
  c_find_byte(d, from, end, target.to_int())
}

///|
pub fn find_lf(d : Bytes, from : Int32, end : Int32) -> Int32 {
  find_byte(d, from, end, b'\n')
}

///|
pub fn find_crlf(d : Bytes, from : Int32, end : Int32) -> Int32 {
  if end - from < 2 {
    return -1
  }
  c_find_crlf(d, from, end)
}

///|
pub fn find_crlf2(d : Bytes, from : Int32, end : Int32) -> Int32 {
  if end - from < 4 {
    return -1
  }
  c_find_crlf2(d, from, end)
}

///|
pub fn is_all_ascii(d : Bytes, from : Int32, end : Int32) -> Bool {
  if from >= end {
    return true
  }
  c_is_all_ascii(d, from, end) != 0
}

///|
pub fn has_bad_ctl(
  d : Bytes,
  from : Int32,
  end : Int32,
  allow_tab : Bool,
) -> Bool {
  if from >= end {
    return false
  }
  c_has_bad_ctl(d, from, end, if allow_tab { 1 } else { 0 }) != 0
}

///|
pub fn scan_field_value(d : Bytes, from : Int32, end : Int32) -> (Bool, Bool) {
  if from >= end {
    return (false, false)
  }
  let mask = c_scan_field_value(d, from, end)
  ((mask & 1) != 0, (mask & 2) != 0)
}

///|
pub fn eq_ascii_ignore_case(
  a : Bytes,
  a_off : Int32,
  b : Bytes,
  b_off : Int32,
  len : Int32,
) -> Bool {
  if len <= 0 {
    return true
  }
  c_eq_ascii_ignore_case(a, a_off, b, b_off, len) != 0
}
