///|
fn trim_ows(s : StringView) -> StringView {
  let len = s.length()
  let mut start = 0
  while start < len {
    let c = s.unsafe_get(start).to_int()
    if c == 32 || c == 9 {
      start += 1
    } else {
      break
    }
  }
  let mut end = len
  while end > start {
    let c = s.unsafe_get(end - 1).to_int()
    if c == 32 || c == 9 {
      end -= 1
    } else {
      break
    }
  }
  s[start:end]
}

///|
/// Return an index into the original header so list items stay borrowed.
#inline
fn field_end(s : StringView, start : Int32, separator : Char) -> Int32 {
  let mut i = start
  while i < s.length() && s.unsafe_get(i).to_int() != separator.to_int() {
    i += 1
  }
  i
}

///|
/// Parse thousandths directly. A weight of one only permits zero decimals.
fn parse_qvalue(s : StringView) -> Int32? {
  guard s.length() >= 1 && s.length() <= 5 else { return None }
  let whole = s.unsafe_get(0).to_int() - 48
  guard whole == 0 || whole == 1 else { return None }
  if s.length() == 1 {
    return Some(whole * 1000)
  }
  guard s.unsafe_get(1).to_int() == 46 else { return None }
  let mut q = whole * 1000
  let mut weight = 100
  for i in 2..<s.length() {
    let digit = s.unsafe_get(i).to_int() - 48
    guard digit >= 0 && digit <= 9 && (whole == 0 || digit == 0) else {
      return None
    }
    q += digit * weight
    weight /= 10
  }
  Some(q)
}

///|
fn parse_q_params(params : StringView) -> Int32? {
  let mut found : Int32? = None
  let mut start = 0
  while start < params.length() {
    let end = field_end(params, start, ';')
    let part = trim_ows(params[start:end])
    start = end + 1
    if part.is_empty() {
      continue
    }
    let eq = field_end(part, 0, '=')
    guard found is None &&
      eq < part.length() &&
      @base.ascii_eq_ignore_case(trim_ows(part[:eq]), "q") else {
      return None
    }
    found = parse_qvalue(trim_ows(part[eq + 1:]))
    if found is None {
      return None
    }
  }
  found
}

///|
/// RFC 9110 §12.5.3 `Accept-Encoding` negotiation for `zstd`.
/// Supports `zstd`, `identity`, `*`, `q=` weights, multiple headers, and rejects `zstd;q=0`.
pub fn negotiate_zstd(headers : @base.Headers) -> Bool {
  negotiate(headers).zstd
}

///|
priv struct Choice {
  zstd : Bool
  identity : Bool
}

///|
fn negotiate(headers : @base.Headers) -> Choice {
  let mut zstd_q : Int32 = -1
  let mut zstd_rejected = false
  let mut identity_q : Int32 = -1
  let mut wildcard_q : Int32 = -1

  for (name, val) in headers.entries() {
    if !@base.ascii_eq_ignore_case(name, "accept-encoding") {
      continue
    }
    let mut start = 0
    while start < val.length() {
      let end = field_end(val, start, ',')
      let elem = trim_ows(val[start:end])
      start = end + 1
      let semi = field_end(elem, 0, ';')
      let coding = if semi < elem.length() {
        trim_ows(elem[:semi])
      } else {
        elem
      }
      let q = if semi == elem.length() {
        1000
      } else {
        guard parse_q_params(elem[semi + 1:]) is Some(value) else {
          // A malformed explicit coding must not be enabled by '*'.
          if @base.ascii_eq_ignore_case(coding, "zstd") {
            zstd_rejected = true
          }
          continue
        }
        value
      }
      if coding == "*" {
        if q > wildcard_q {
          wildcard_q = q
        }
      } else if @base.ascii_eq_ignore_case(coding, "zstd") {
        if q == 0 {
          zstd_rejected = true
        } else if q > zstd_q {
          zstd_q = q
        }
      } else if @base.ascii_eq_ignore_case(coding, "identity") {
        if q > identity_q {
          identity_q = q
        }
      }
    }
  }

  let eff_zstd = if zstd_rejected {
    0
  } else if zstd_q >= 0 {
    zstd_q
  } else {
    wildcard_q
  }
  {
    zstd: eff_zstd > 0 && identity_q <= eff_zstd,
    identity: identity_q > 0 || (identity_q < 0 && wildcard_q != 0),
  }
}

///|
/// Parsed request `Content-Encoding` codings in wire order.
#derive(Eq, @debug.Debug)
pub enum RequestCoding {
  Identity
  Zstd
  Unsupported
}

///|
/// Parses all `Content-Encoding` headers into a layer list, returning `Unsupported` on unknown tokens or overflow.
pub fn parse_request_codings(
  headers : @base.Headers,
  max_layers~ : Int32 = 2,
) -> Array[RequestCoding] {
  let out : Array[RequestCoding] = []
  ignore(scan_codings(headers, max_layers, Some(out)))
  out
}

///|
/// Identity is a no-op. The middleware just needs the number of zstd
/// layers, while the public parser also records the ordered coding list.
fn scan_codings(
  headers : @base.Headers,
  max_layers : Int32,
  out : Array[RequestCoding]?,
) -> Int32? {
  let mut layers = 0
  let mut compressed = 0
  for (name, val) in headers.entries() {
    if !@base.ascii_eq_ignore_case(name, "content-encoding") {
      continue
    }
    let mut start = 0
    while start < val.length() {
      let end = field_end(val, start, ',')
      let coding = trim_ows(val[start:end])
      start = end + 1
      if coding.is_empty() {
        continue
      }
      if @base.ascii_eq_ignore_case(coding, "zstd") {
        compressed += 1
        if out is Some(list) {
          list.push(Zstd)
        }
      } else if @base.ascii_eq_ignore_case(coding, "identity") {
        if out is Some(list) {
          list.push(Identity)
        }
      } else {
        if out is Some(list) {
          list.push(Unsupported)
        }
        return None
      }
      layers += 1
      if layers > max_layers {
        if out is Some(list) {
          list.push(Unsupported)
        }
        return None
      }
    }
  }
  Some(compressed)
}
