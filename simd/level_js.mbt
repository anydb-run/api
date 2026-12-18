///|
/// Reports `Scalar` on JavaScript targets and routes `@imp` operations to `@scalar`.
pub fn detect_level() -> SimdLevel {
  Scalar
}

///|
fn set_backend_force_scalar(_forced : Bool) -> Unit {
  ()
}

///|
fn imp_find_byte(d : Bytes, from : Int32, end : Int32, target : Byte) -> Int32 {
  @scalar.find_byte(d, from, end, target)
}

///|
fn imp_find_crlf(d : Bytes, from : Int32, end : Int32) -> Int32 {
  @scalar.find_crlf(d, from, end)
}

///|
fn imp_find_crlf2(d : Bytes, from : Int32, end : Int32) -> Int32 {
  @scalar.find_crlf2(d, from, end)
}

///|
fn imp_is_all_ascii(d : Bytes, from : Int32, end : Int32) -> Bool {
  @scalar.is_all_ascii(d, from, end)
}

///|
fn imp_has_bad_ctl(
  d : Bytes,
  from : Int32,
  end : Int32,
  allow_tab : Bool,
) -> Bool {
  @scalar.has_bad_ctl(d, from, end, allow_tab)
}

///|
fn imp_scan_field_value(d : Bytes, from : Int32, end : Int32) -> (Bool, Bool) {
  @scalar.scan_field_value(d, from, end)
}

///|
fn imp_eq_ascii_ignore_case(
  a : Bytes,
  a_off : Int32,
  b : Bytes,
  b_off : Int32,
  len : Int32,
) -> Bool {
  @scalar.eq_ascii_ignore_case(a, a_off, b, b_off, len)
}
