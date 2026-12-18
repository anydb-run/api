///|
/// Ordered HTTP header collection supporting multi-value headers (e.g., `Set-Cookie`)
/// with ASCII case-insensitive lookups.
pub struct Headers {
  priv list : Array[(String, String)]
}

///|
/// Create an empty `Headers` container.
pub fn Headers::Headers() -> Headers {
  { list: [], }
}

///|
/// Create an empty `Headers` container preallocated for `capacity` entries.
pub fn Headers::with_capacity(capacity : Int32) -> Headers {
  let cap = if capacity < 0 { 0 } else { capacity }
  { list: Array(capacity=cap), }
}

///|
/// Construct `Headers` from an array of `(name, value)` pairs.
pub fn Headers::from_array(entries : Array[(String, String)]) -> Headers {
  let list : Array[(String, String)] = Array(capacity=entries.length())
  for pair in entries {
    list.push(pair)
  }
  { list, }
}

///|
/// Return whether `a` and `b` are equal ignoring ASCII case.
#inline
pub fn ascii_eq_ignore_case(a : StringView, b : StringView) -> Bool {
  let len = a.length()
  if len != b.length() {
    return false
  }
  for i in 0..<len {
    let ca = a.unsafe_get(i).to_int()
    let cb = b.unsafe_get(i).to_int()
    if ca == cb {
      continue
    }
    let da = ca | 32
    if da != (cb | 32) || da < 97 || da > 122 {
      return false
    }
  }
  true
}

///|
/// Return the first header value matching `name` (case-insensitive).
pub fn Headers::get(self : Headers, name : StringView) -> String? {
  let n = self.list.length()
  for i in 0..<n {
    let pair = self.list.unsafe_get(i)
    if ascii_eq_ignore_case(pair.0, name) {
      return Some(pair.1)
    }
  }
  None
}

///|
/// Return all header values matching `name` (case-insensitive), in insertion order.
pub fn Headers::get_all(self : Headers, name : StringView) -> Array[String] {
  let out : Array[String] = []
  let n = self.list.length()
  for i in 0..<n {
    let pair = self.list.unsafe_get(i)
    if ascii_eq_ignore_case(pair.0, name) {
      out.push(pair.1)
    }
  }
  out
}

///|
/// Call `f` with each header value matching `name` (case-insensitive) without allocating.
pub fn Headers::for_each(
  self : Headers,
  name : StringView,
  f : (String) -> Unit,
) -> Unit {
  let n = self.list.length()
  for i in 0..<n {
    let pair = self.list.unsafe_get(i)
    if ascii_eq_ignore_case(pair.0, name) {
      f(pair.1)
    }
  }
}

///|
/// Return whether any header value matching `name` satisfies `pred` without allocating.
pub fn Headers::any(
  self : Headers,
  name : StringView,
  pred : (String) -> Bool,
) -> Bool {
  let n = self.list.length()
  for i in 0..<n {
    let pair = self.list.unsafe_get(i)
    if ascii_eq_ignore_case(pair.0, name) && pred(pair.1) {
      return true
    }
  }
  false
}

///|
/// Return whether at least one header matches `name` (case-insensitive).
pub fn Headers::has(self : Headers, name : StringView) -> Bool {
  let n = self.list.length()
  for i in 0..<n {
    if ascii_eq_ignore_case(self.list.unsafe_get(i).0, name) {
      return true
    }
  }
  false
}

///|
/// Remove all headers matching `name` (case-insensitive).
pub fn Headers::remove(self : Headers, name : StringView) -> Unit {
  let mut write_idx = 0
  let n = self.list.length()
  for i in 0..<n {
    let pair = self.list.unsafe_get(i)
    if !ascii_eq_ignore_case(pair.0, name) {
      if write_idx != i {
        self.list[write_idx] = pair
      }
      write_idx += 1
    }
  }
  while self.list.length() > write_idx {
    let _ = self.list.pop()
  }
}

///|
/// Replace all headers matching `name` with a single `(name, value)` entry in one pass.
pub fn Headers::set(self : Headers, name : String, value : String) -> Unit {
  let n = self.list.length()
  let mut write_idx = 0
  let mut replaced = false
  for i in 0..<n {
    let pair = self.list.unsafe_get(i)
    if ascii_eq_ignore_case(pair.0, name) {
      if !replaced {
        replaced = true
        self.list[write_idx] = (name, value)
        write_idx += 1
      }
    } else {
      if write_idx != i {
        self.list[write_idx] = pair
      }
      write_idx += 1
    }
  }
  if replaced {
    while self.list.length() > write_idx {
      let _ = self.list.pop()
    }
  } else {
    self.list.push((name, value))
  }
}

///|
/// Create a shallow copy of `self` so mutations do not affect shared caller headers.
pub fn Headers::clone(self : Headers) -> Headers {
  if self.list.is_empty() {
    Headers()
  } else {
    Headers::from_array(self.list)
  }
}

///|
/// Return `true` when `s` contains CR, LF, NUL, DEL, or disallowed control bytes (`< 0x20`, `!= '\t'`).
pub fn has_ctl_or_crlf(s : StringView) -> Bool {
  for i in 0..<s.length() {
    let c = s.unsafe_get(i).to_int()
    if (c < 32 && c != 9) || c == 127 {
      return true
    }
  }
  false
}

///|
/// Parses a non-negative base-10 integer string after trimming surrounding HTTP OWS (`' '`, `'\t'`), or `None`.
pub fn parse_dec_nonneg(raw : StringView) -> Int32? {
  let len = raw.length()
  let mut s = 0
  let mut e = len
  while s < e {
    let c = raw.unsafe_get(s).to_int()
    if c == 32 || c == 9 {
      s += 1
    } else {
      break
    }
  }
  while e > s {
    let c = raw.unsafe_get(e - 1).to_int()
    if c == 32 || c == 9 {
      e -= 1
    } else {
      break
    }
  }
  if s >= e {
    return None
  }
  let mut acc = 0
  while s < e {
    let c = raw.unsafe_get(s).to_int()
    if c < 48 || c > 57 {
      return None
    }
    let d = c - 48
    if acc > (0x7FFF_FFFF - d) / 10 {
      return None
    }
    acc = acc * 10 + d
    s += 1
  }
  Some(acc)
}

///|
/// Append a `(name, value)` header without removing existing entries with the same name.
pub fn Headers::append(self : Headers, name : String, value : String) -> Unit {
  self.list.push((name, value))
}

///|
/// Borrow all stored `(name, value)` header pairs in insertion order.
pub fn Headers::entries(self : Headers) -> ArrayView[(String, String)] {
  self.list
}

///|
/// Return the number of header entries.
pub fn Headers::length(self : Headers) -> Int32 {
  self.list.length()
}

///|
let tchar_lut : FixedArray[Bool] = {
  let t = FixedArray::make(128, false)
  for c in b"!#$%&'*+-.^_`|~" {
    t[c.to_int()] = true
  }
  for c in 48..<=57 {
    t[c] = true
  }
  for c in 65..<=90 {
    t[c] = true
  }
  for c in 97..<=122 {
    t[c] = true
  }
  t
}

///|
/// Return whether `b` is a valid RFC 9110 HTTP token byte (`tchar`).
#inline
pub fn is_tchar_byte(b : Byte) -> Bool {
  let c = b.to_int()
  c < 128 && tchar_lut.unsafe_get(c)
}

///|
/// Return whether code point `ch` is a valid RFC 9110 HTTP `tchar`.
#inline
pub fn is_tchar(ch : Int32) -> Bool {
  ch >= 0 && ch < 128 && tchar_lut.unsafe_get(ch)
}

///|
/// Return whether `raw` is a non-empty RFC 9110 HTTP `token`.
pub fn is_token(raw : StringView) -> Bool {
  if raw.is_empty() {
    return false
  }
  for i in 0..<raw.length() {
    if !is_tchar(raw.unsafe_get(i).to_int()) {
      return false
    }
  }
  true
}

///|
/// Return whether wire bytes `raw` form a non-empty RFC 9110 HTTP `token`.
pub fn is_token_bytes(raw : BytesView) -> Bool {
  if raw.is_empty() {
    return false
  }
  if raw.length() >= 16 && !@simd.is_all_ascii(raw) {
    return false
  }
  for i in 0..<raw.length() {
    if !is_tchar_byte(raw.unsafe_get(i)) {
      return false
    }
  }
  true
}

///|
/// RFC 8470 §5.1. A proxy can forward early data over a completed TLS
/// connection. Duplicate or invalid values still count as a signal.
#inline
pub fn Headers::is_early_data(self : Headers) -> Bool {
  self.has("early-data")
}
