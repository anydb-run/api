///|
/// Attribute key storing the resolved client IP address on `Request.attrs`.
pub let real_ip_key : @base.AttrKey[String] = @base.AttrKey()

///|
/// Return the resolved client IP if `RealIp` ran, or `req.peer_ip` otherwise.
pub fn real_ip_of(req : @srv.Request) -> String {
  req.attrs.get(real_ip_key).unwrap_or(req.peer_ip)
}

///|
/// Middleware extracting client IP from trusted proxy headers
/// (`CF-Connecting-IP` -> `X-Real-IP` -> `X-Forwarded-For` -> `peer_ip`).
pub struct RealIp {
  priv is_trusted : Bool
  priv trusted_proxies : Array[String]
}

///|
/// Create a `RealIp` layer that ignores proxy headers by default.
pub fn RealIp::RealIp() -> RealIp {
  { is_trusted: false, trusted_proxies: [], }
}

///|
/// Trust proxy headers when resolving the client IP (optionally filtered to `trusted_proxies`).
pub fn RealIp::trusted(self : RealIp) -> RealIp {
  { ..self, is_trusted: true, }
}

///|
/// Restrict forwarding header trust to requests whose `peer_ip` matches `proxies` (non-empty).
pub fn RealIp::with_trusted_proxies(
  self : RealIp,
  proxies : Array[String],
) -> RealIp {
  ignore(self)
  { is_trusted: true, trusted_proxies: proxies, }
}

///|
fn trim_ows_range(s : String, start : Int32, end : Int32) -> (Int32, Int32) {
  let mut lo = start
  let mut hi = end
  while lo < hi {
    let c = s.unsafe_get(lo).to_int()
    if c == 32 || c == 9 {
      lo += 1
    } else {
      break
    }
  }
  while hi > lo {
    let c = s.unsafe_get(hi - 1).to_int()
    if c == 32 || c == 9 {
      hi -= 1
    } else {
      break
    }
  }
  (lo, hi)
}

///|
fn trimmed_header_ip(raw : String) -> String? {
  let (lo, hi) = trim_ows_range(raw, 0, raw.length())
  if lo >= hi {
    None
  } else if lo == 0 && hi == raw.length() {
    Some(raw)
  } else {
    Some(raw[lo:hi].to_owned())
  }
}

///|
fn xff_first_ip(headers : @base.Headers) -> String? {
  let entries = headers.entries()
  for i in 0..<entries.length() {
    let pair = entries.unsafe_get(i)
    if !@base.ascii_eq_ignore_case(pair.0, "x-forwarded-for") {
      continue
    }
    let raw = pair.1
    let len = raw.length()
    let mut pos = 0
    while pos < len {
      let mut comma = pos
      while comma < len && raw.unsafe_get(comma) != ',' {
        comma += 1
      }
      let (lo, hi) = trim_ows_range(raw, pos, comma)
      if lo < hi {
        return Some(
          if lo == 0 && hi == len {
            raw
          } else {
            raw[lo:hi].to_owned()
          },
        )
      }
      pos = comma + 1
    }
  }
  None
}

///|
fn xff_untrusted_ip(
  headers : @base.Headers,
  trusted_proxies : Array[String],
) -> String? {
  let entries = headers.entries()
  let mut idx = entries.length() - 1
  let mut last_trusted : String? = None
  while idx >= 0 {
    let pair = entries.unsafe_get(idx)
    if !@base.ascii_eq_ignore_case(pair.0, "x-forwarded-for") {
      idx -= 1
      continue
    }
    let raw = pair.1
    let len = raw.length()
    let mut end = len
    while end > 0 {
      let mut comma = end - 1
      while comma >= 0 && raw.unsafe_get(comma) != ',' {
        comma -= 1
      }
      let start = comma + 1
      let (lo, hi) = trim_ows_range(raw, start, end)
      if lo < hi {
        let ip = if lo == 0 && hi == len { raw } else { raw[lo:hi].to_owned() }
        if !trusted_proxies.contains(ip) {
          return Some(ip)
        }
        last_trusted = Some(ip)
      }
      end = comma
    }
    idx -= 1
  }
  last_trusted
}

///|
fn resolve_ip(req : @srv.Request, trusted_proxies : Array[String]) -> String {
  if req.headers.get("cf-connecting-ip") is Some(ip) {
    if trimmed_header_ip(ip) is Some(trimmed) {
      return trimmed
    }
  }
  if req.headers.get("x-real-ip") is Some(ip) {
    if trimmed_header_ip(ip) is Some(trimmed) {
      return trimmed
    }
  }
  let xff = if trusted_proxies.is_empty() {
    xff_first_ip(req.headers)
  } else {
    xff_untrusted_ip(req.headers, trusted_proxies)
  }
  if xff is Some(trimmed) {
    return trimmed
  }
  req.peer_ip
}

///|
pub impl @srv.Layer for RealIp with fn wrap(self, next) {
  if !self.is_trusted {
    return next
  }
  @srv.FnService((req, sink) => {
    if self.trusted_proxies.is_empty() ||
      self.trusted_proxies.contains(req.peer_ip) {
      req.attrs.set(real_ip_key, resolve_ip(req, self.trusted_proxies))
    }
    next.handle(req, sink)
  })
}

///|
pub extend RealIp with @srv.Layer::{wrap}
