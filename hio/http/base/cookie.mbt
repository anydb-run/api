///|
/// Cookie `SameSite` attribute policy.
#derive(Eq, Debug)
pub(all) enum SameSite {
  Lax
  Strict
  None
}

///|
/// Attributes used to format a `Set-Cookie` header value.
#derive(Eq, Debug)
pub(all) struct CookieAttr {
  name : String
  value : String
  domain : String?
  path : String?
  max_age : Int32?
  http_only : Bool
  secure : Bool
  same_site : SameSite?
}

///|
/// Create a `CookieAttr` with secure defaults (`Path=/`, `HttpOnly=true`, `Secure=true`, `SameSite=Lax`).
pub fn CookieAttr::CookieAttr(name : String, value : String) -> CookieAttr {
  {
    name,
    value,
    domain: None,
    path: Some("/"),
    max_age: None,
    http_only: true,
    secure: true,
    same_site: Some(Lax),
  }
}

///|
fn write_sanitized_cookie_part(sb : StringBuilder, s : StringView) -> Unit {
  for ch in s {
    let cu = ch.to_int()
    if (cu < 32 && cu != 9) || cu == 127 || cu == 59 {
      continue
    }
    sb.write_char(ch)
  }
}

///|
/// Format this `CookieAttr` as a `Set-Cookie` header value string (stripping CR/LF/CTL/`;`).
pub fn CookieAttr::to_header_value(self : CookieAttr) -> String {
  let sb = StringBuilder()
  write_sanitized_cookie_part(sb, self.name)
  sb.write_char('=')
  write_sanitized_cookie_part(sb, self.value)
  if self.domain is Some(d) && d != "" {
    sb.write_string("; Domain=")
    write_sanitized_cookie_part(sb, d)
  }
  if self.path is Some(p) && p != "" {
    sb.write_string("; Path=")
    write_sanitized_cookie_part(sb, p)
  }
  if self.max_age is Some(age) {
    sb.write_string("; Max-Age=")
    sb.write_string(age.to_string())
  }
  if self.http_only {
    sb.write_string("; HttpOnly")
  }
  if self.secure {
    sb.write_string("; Secure")
  }
  if self.same_site is Some(ss) {
    sb.write_string("; SameSite=")
    match ss {
      Lax => sb.write_string("Lax")
      Strict => sb.write_string("Strict")
      None => sb.write_string("None")
    }
  }
  sb.to_string()
}

///|
#inline
fn is_cookie_ws(c : Int32) -> Bool {
  c == 32 || c == 9 || c == 10 || c == 13
}

///|
#inline
fn slice_eq(
  raw : StringView,
  start : Int32,
  end : Int32,
  target : StringView,
) -> Bool {
  let len = end - start
  if len != target.length() {
    return false
  }
  for i in 0..<len {
    if raw.unsafe_get(start + i) != target.unsafe_get(i) {
      return false
    }
  }
  true
}

///|
fn scan_cookie_segments(
  raw : StringView,
  on_pair : (Int32, Int32, Int32, Int32) -> Bool,
) -> Unit {
  let len = raw.length()
  let mut pos = 0
  while pos < len {
    let mut seg_end = pos
    let mut eq_idx = -1
    while seg_end < len {
      let c = raw.unsafe_get(seg_end).to_int()
      if c == 59 {
        break
      }
      if c == 61 && eq_idx < 0 {
        eq_idx = seg_end
      }
      seg_end += 1
    }
    if eq_idx > pos {
      let mut ks = pos
      let mut ke = eq_idx
      while ks < ke && is_cookie_ws(raw.unsafe_get(ks).to_int()) {
        ks += 1
      }
      while ke > ks && is_cookie_ws(raw.unsafe_get(ke - 1).to_int()) {
        ke -= 1
      }
      if ke > ks {
        let mut vs = eq_idx + 1
        let mut ve = seg_end
        while vs < ve && is_cookie_ws(raw.unsafe_get(vs).to_int()) {
          vs += 1
        }
        while ve > vs && is_cookie_ws(raw.unsafe_get(ve - 1).to_int()) {
          ve -= 1
        }
        if ve - vs >= 2 &&
          raw.unsafe_get(vs).to_int() == 34 &&
          raw.unsafe_get(ve - 1).to_int() == 34 {
          vs += 1
          ve -= 1
        }
        if on_pair(ks, ke, vs, ve) {
          return
        }
      }
    }
    pos = seg_end + 1
  }
}

///|
/// Parse a raw HTTP `Cookie` header value into `(name, value)` pairs.
pub fn parse_cookie_header(raw : StringView) -> Array[(String, String)] {
  let out : Array[(String, String)] = []
  scan_cookie_segments(raw, (ks, ke, vs, ve) => {
    out.push((raw[ks:ke].to_owned(), raw[vs:ve].to_owned()))
    false
  })
  out
}

///|
/// Visit every cookie value matching `name` inside one `Cookie` header value in order.
/// Stops scanning immediately if `visit(val)` returns `true`.
pub fn cookie_iter_in_header(
  raw : StringView,
  name : StringView,
  visit : (StringView) -> Bool,
) -> Unit {
  let name_len = name.length()
  if name_len <= 0 || raw.is_empty() {
    return
  }
  scan_cookie_segments(raw, (ks, ke, vs, ve) => {
    if ke - ks == name_len && slice_eq(raw, ks, ke, name) {
      visit(raw[vs:ve])
    } else {
      false
    }
  })
}

///|
/// Find the raw value slice for the first cookie `name` in one `Cookie` header value without allocations.
pub fn cookie_get_in_header(raw : StringView, name : StringView) -> StringView? {
  let mut hit : StringView? = None
  cookie_iter_in_header(raw, name, val => {
    hit = Some(val)
    true
  })
  hit
}

///|
/// Look up the first cookie value matching `name` across all `Cookie` headers without intermediate allocations.
pub fn cookie_get(headers : Headers, name : StringView) -> String? {
  let n = headers.list.length()
  for i in 0..<n {
    let pair = headers.list.unsafe_get(i)
    if ascii_eq_ignore_case(pair.0, "cookie") {
      if cookie_get_in_header(pair.1, name) is Some(val) {
        return Some(val.to_owned())
      }
    }
  }
  None
}
