///|
/// Runtime-dispatched SIMD byte scanning and HTTP field validation
/// with pure MoonBit SWAR/scalar fallback and MoonBit-side short-slice fast paths.

///|
/// Detected or active CPU SIMD vector instruction level.
#derive(Eq, Debug)
pub(all) enum SimdLevel {
  Scalar
  Sse42
  Avx2
  Avx512
  Neon
  WasmSimd128
}

///|
priv struct SimdState {
  mut forced_fallback : Bool
}

///|
let state : SimdState = { forced_fallback: false, }

///|
/// Result of scanning an HTTP header field value for disallowed control bytes
/// and non-ASCII bytes in a single pass.
#derive(Eq, Debug)
pub(all) struct FieldValueScan {
  bad_ctl : Bool
  non_ascii : Bool
}

///|
/// Returns the active SIMD level (`Scalar` when forced fallback is enabled,
/// otherwise `detect_level()`).
pub fn active_level() -> SimdLevel {
  if state.forced_fallback {
    Scalar
  } else {
    detect_level()
  }
}

///|
/// Enables or disables the scalar software fallback across all `simd`
/// operations (intended for parity testing and fallback verification).
pub fn set_forced_fallback(forced : Bool) -> Unit {
  state.forced_fallback = forced
  set_backend_force_scalar(forced)
}

///|
/// Returns whether scalar software fallback is currently forced.
pub fn is_forced_fallback() -> Bool {
  state.forced_fallback
}

///|
/// Finds the first index `>= from` and `< end` in `raw` equal to `byte`, or `-1`.
#inline
pub fn find_byte_raw(
  raw : Bytes,
  from : Int32,
  end : Int32,
  byte : Byte,
) -> Int32 {
  let len = end - from
  if len <= 0 {
    return -1
  }
  if state.forced_fallback || len < 16 {
    @scalar.find_byte(raw, from, end, byte)
  } else {
    imp_find_byte(raw, from, end, byte)
  }
}

///|
/// Finds the first `\r\n` start index `>= from` and `< end - 1` in `raw`, or `-1`.
#inline
pub fn find_crlf_raw(raw : Bytes, from : Int32, end : Int32) -> Int32 {
  let len = end - from
  if len < 2 {
    return -1
  }
  if state.forced_fallback || len < 17 {
    @scalar.find_crlf(raw, from, end)
  } else {
    imp_find_crlf(raw, from, end)
  }
}

///|
/// Finds the first `\r\n\r\n` start index `>= from` and `< end - 3` in `raw`, or `-1`.
#inline
pub fn find_crlf2_raw(raw : Bytes, from : Int32, end : Int32) -> Int32 {
  let len = end - from
  if len < 4 {
    return -1
  }
  if state.forced_fallback || len < 19 {
    @scalar.find_crlf2(raw, from, end)
  } else {
    imp_find_crlf2(raw, from, end)
  }
}

///|
/// Returns `true` when all bytes in `raw[from..end)` are ASCII (`< 0x80`).
#inline
pub fn is_all_ascii_raw(raw : Bytes, from : Int32, end : Int32) -> Bool {
  let len = end - from
  if len <= 0 {
    return true
  }
  if state.forced_fallback || len < 16 {
    @scalar.is_all_ascii(raw, from, end)
  } else {
    imp_is_all_ascii(raw, from, end)
  }
}

///|
/// Returns `true` when `raw[from..end)` contains a forbidden control byte (`< 0x20`
/// or `0x7f`), optionally permitting HTAB (`'\t'`) when `allow_tab` is `true`.
#inline
pub fn has_bad_ctl_raw(
  raw : Bytes,
  from : Int32,
  end : Int32,
  allow_tab~ : Bool = false,
) -> Bool {
  let len = end - from
  if len <= 0 {
    return false
  }
  if state.forced_fallback || len < 16 {
    @scalar.has_bad_ctl(raw, from, end, allow_tab)
  } else {
    imp_has_bad_ctl(raw, from, end, allow_tab)
  }
}

///|
/// Scans `raw[from..end)` in one pass for forbidden control bytes (allowing HTAB)
/// and non-ASCII bytes (`>= 0x80`), returning `(bad_ctl, non_ascii)`.
#inline
pub fn scan_field_value_raw(
  raw : Bytes,
  from : Int32,
  end : Int32,
) -> (Bool, Bool) {
  let len = end - from
  if len <= 0 {
    return (false, false)
  }
  if state.forced_fallback || len < 16 {
    @scalar.scan_field_value(raw, from, end)
  } else {
    imp_scan_field_value(raw, from, end)
  }
}

///|
/// Compares `a[a_off..a_off+len)` and `b[b_off..b_off+len)` ignoring ASCII case.
#inline
pub fn eq_ascii_ignore_case_raw(
  a : Bytes,
  a_off : Int32,
  b : Bytes,
  b_off : Int32,
  len : Int32,
) -> Bool {
  if len <= 0 {
    return true
  }
  if state.forced_fallback || len < 16 {
    @scalar.eq_ascii_ignore_case(a, a_off, b, b_off, len)
  } else {
    imp_eq_ascii_ignore_case(a, a_off, b, b_off, len)
  }
}

///|
/// Finds the first index of `byte` in `data`, or `None` if absent.
#inline
pub fn find_byte(data : BytesView, byte : Byte) -> Int32? {
  let len = data.length()
  if len <= 0 {
    return None
  }
  let start = data.start_offset()
  let pos = find_byte_raw(data.data(), start, start + len, byte)
  if pos < 0 {
    None
  } else {
    Some(pos - start)
  }
}

///|
/// Finds the first index of `\n` in `data`, or `None` if absent.
#inline
pub fn find_lf(data : BytesView) -> Int32? {
  find_byte(data, b'\n')
}

///|
/// Finds the first index of `\r\n` in `data`, or `None` if absent.
#inline
pub fn find_crlf(data : BytesView) -> Int32? {
  let len = data.length()
  if len < 2 {
    return None
  }
  let start = data.start_offset()
  let pos = find_crlf_raw(data.data(), start, start + len)
  if pos < 0 {
    None
  } else {
    Some(pos - start)
  }
}

///|
/// Finds the first index of `\r\n\r\n` in `data`, or `None` if absent.
#inline
pub fn find_crlf2(data : BytesView) -> Int32? {
  let len = data.length()
  if len < 4 {
    return None
  }
  let start = data.start_offset()
  let pos = find_crlf2_raw(data.data(), start, start + len)
  if pos < 0 {
    None
  } else {
    Some(pos - start)
  }
}

///|
/// Returns `true` when all bytes in `data` are ASCII (`< 0x80`).
#inline
pub fn is_all_ascii(data : BytesView) -> Bool {
  let len = data.length()
  if len <= 0 {
    return true
  }
  let start = data.start_offset()
  is_all_ascii_raw(data.data(), start, start + len)
}

///|
/// Returns `true` when `data` contains a forbidden control byte (`< 0x20` or
/// `0x7f`), optionally permitting HTAB (`'\t'`) when `allow_tab` is `true`.
#inline
pub fn has_bad_ctl(data : BytesView, allow_tab~ : Bool = false) -> Bool {
  let len = data.length()
  if len <= 0 {
    return false
  }
  let start = data.start_offset()
  has_bad_ctl_raw(data.data(), start, start + len, allow_tab~)
}

///|
/// Scans an HTTP header field value in one pass, reporting whether any forbidden
/// control byte (allowing HTAB) or non-ASCII byte (`>= 0x80`) was observed.
#inline
pub fn scan_field_value(data : BytesView) -> FieldValueScan {
  let len = data.length()
  if len <= 0 {
    return { bad_ctl: false, non_ascii: false, }
  }
  let start = data.start_offset()
  let (bad_ctl, non_ascii) = scan_field_value_raw(
    data.data(),
    start,
    start + len,
  )
  { bad_ctl, non_ascii, }
}

///|
/// Returns `true` when `a` and `b` are equal ignoring ASCII case (`A-Z`/`a-z`).
#inline
pub fn eq_ascii_ignore_case(a : BytesView, b : BytesView) -> Bool {
  let len = a.length()
  if len != b.length() {
    return false
  }
  if len == 0 {
    return true
  }
  eq_ascii_ignore_case_raw(
    a.data(),
    a.start_offset(),
    b.data(),
    b.start_offset(),
    len,
  )
}
