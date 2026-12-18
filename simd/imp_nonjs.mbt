///|
/// Bridges `simd` to the target-specific `@imp` (`native` or `wasm`) package.

///|
#inline
fn imp_find_byte(d : Bytes, from : Int32, end : Int32, target : Byte) -> Int32 {
  @imp.find_byte(d, from, end, target)
}

///|
#inline
fn imp_find_crlf(d : Bytes, from : Int32, end : Int32) -> Int32 {
  @imp.find_crlf(d, from, end)
}

///|
#inline
fn imp_find_crlf2(d : Bytes, from : Int32, end : Int32) -> Int32 {
  @imp.find_crlf2(d, from, end)
}

///|
#inline
fn imp_is_all_ascii(d : Bytes, from : Int32, end : Int32) -> Bool {
  @imp.is_all_ascii(d, from, end)
}

///|
#inline
fn imp_has_bad_ctl(
  d : Bytes,
  from : Int32,
  end : Int32,
  allow_tab : Bool,
) -> Bool {
  @imp.has_bad_ctl(d, from, end, allow_tab)
}

///|
#inline
fn imp_scan_field_value(d : Bytes, from : Int32, end : Int32) -> (Bool, Bool) {
  @imp.scan_field_value(d, from, end)
}

///|
#inline
fn imp_eq_ascii_ignore_case(
  a : Bytes,
  a_off : Int32,
  b : Bytes,
  b_off : Int32,
  len : Int32,
) -> Bool {
  @imp.eq_ascii_ignore_case(a, a_off, b, b_off, len)
}
