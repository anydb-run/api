///|
/// General-purpose RFC 3986 URI, multi-host IPv4/IPv6 `HostPort`, query string,
/// and UTF-8 safe percent-encoding parser.

///|
/// Errors raised when parsing URIs, host-port pairs, or percent-encoded strings.
#derive(Eq, Debug)
pub suberror UriError {
  InvalidUri(String)
  InvalidHostPort(String)
  InvalidPercentEncoding(String)
}

///|
/// Format the error as a human-readable message.
pub fn UriError::message(self : UriError) -> String {
  match self {
    InvalidUri(msg) | InvalidHostPort(msg) | InvalidPercentEncoding(msg) => msg
  }
}

///|
/// Parsed host and optional port pair.
#derive(Eq, Debug)
pub(all) struct HostPort {
  host : String
  port : Int32?
}

///|
/// Parsed RFC 3986 URI with scheme, credentials, hosts, path, query pairs, and fragment.
#derive(Eq, Debug)
pub(all) struct Uri {
  scheme : String
  username : String?
  password : String?
  hosts : Array[HostPort]
  path : String
  query : Array[(String, String)]
  fragment : String?
}

///|
fn ascii_lower(s : StringView) -> String {
  let sb = StringBuilder(capacity=s.length())
  for ch in s {
    if ch >= 'A' && ch <= 'Z' {
      sb.write_char((ch.to_int() + 32).unsafe_to_char())
    } else {
      sb.write_char(ch)
    }
  }
  sb.to_string()
}

///|
fn hex_digit(ch : Char) -> Int32 raise UriError {
  if ch >= '0' && ch <= '9' {
    ch.to_int() - '0'.to_int()
  } else if ch >= 'a' && ch <= 'f' {
    ch.to_int() - 'a'.to_int() + 10
  } else if ch >= 'A' && ch <= 'F' {
    ch.to_int() - 'A'.to_int() + 10
  } else {
    raise InvalidPercentEncoding("invalid hex digit in percent-escape")
  }
}

///|
fn parse_port_str(raw : StringView, full : StringView) -> Int32 raise UriError {
  if raw.is_empty() || raw.length() > 5 {
    raise InvalidHostPort("invalid port in host: \{full}")
  }
  let mut port = 0
  for i in 0..<raw.length() {
    let ch = raw.unsafe_get(i).to_int()
    if ch < 48 || ch > 57 {
      raise InvalidHostPort("invalid port in host: \{full}")
    }
    port = port * 10 + (ch - 48)
  }
  if port < 1 || port > 65535 {
    raise InvalidHostPort("port out of range 1..65535 in host: \{full}")
  }
  port
}

///|
fn is_valid_bare_ipv6(raw : StringView) -> Bool {
  let mut seen_pct = false
  let mut after_pct = 0
  for i in 0..<raw.length() {
    let ch = raw.unsafe_get(i).to_int()
    if seen_pct {
      if ch <= 32 || ch == 127 || ch == 58 {
        return false
      }
      after_pct += 1
    } else if ch == 37 {
      seen_pct = true
    } else if !((ch >= 48 && ch <= 57) ||
      (ch >= 97 && ch <= 102) ||
      (ch >= 65 && ch <= 70) ||
      ch == 58 ||
      ch == 46) {
      return false
    }
  }
  !seen_pct || after_pct > 0
}

///|
fn is_valid_scheme(scheme : StringView) -> Bool {
  if scheme.is_empty() {
    return false
  }
  let first = scheme.unsafe_get(0).to_int()
  if !((first >= 65 && first <= 90) || (first >= 97 && first <= 122)) {
    return false
  }
  for i in 1..<scheme.length() {
    let ch = scheme.unsafe_get(i).to_int()
    let ok = (ch >= 97 && ch <= 122) ||
      (ch >= 65 && ch <= 90) ||
      (ch >= 48 && ch <= 57) ||
      ch == 43 ||
      ch == 45 ||
      ch == 46
    if !ok {
      return false
    }
  }
  true
}

///|
/// Parse `"host"`, `"host:port"`, `"[ipv6]"`, `"[ipv6]:port"`, or bare IPv6 into `HostPort`.
pub fn HostPort::parse(
  raw : StringView,
  default_port? : Int32,
) -> HostPort raise UriError {
  let trimmed = raw.trim()
  if trimmed == "" {
    raise InvalidHostPort("empty host address")
  }
  if trimmed.has_prefix("[") {
    match trimmed.find("]") {
      Some(close_pos) => {
        let host = trimmed[1:close_pos].to_owned()
        if host == "" {
          raise InvalidHostPort("empty IPv6 host")
        }
        let rest = trimmed[close_pos + 1:]
        let port = if rest == "" {
          default_port
        } else if rest.has_prefix(":") {
          Some(parse_port_str(rest[1:], trimmed))
        } else {
          raise InvalidHostPort("invalid IPv6 host:port: \{trimmed}")
        }
        { host, port, }
      }
      None => raise InvalidHostPort("unclosed '[' in host: \{trimmed}")
    }
  } else {
    match trimmed.rev_find(":") {
      Some(colon) => {
        let first_colon = trimmed.find(":").unwrap()
        if first_colon != colon {
          if !is_valid_bare_ipv6(trimmed) {
            raise InvalidHostPort("invalid bare IPv6 host: \{trimmed}")
          }
          // Bare IPv6 address (multiple colons without brackets)
          { host: trimmed.to_owned(), port: default_port, }
        } else {
          let host = trimmed[:colon].to_owned()
          if host == "" {
            raise InvalidHostPort("empty host in: \{trimmed}")
          }
          let port = parse_port_str(trimmed[colon + 1:], trimmed)
          { host, port: Some(port), }
        }
      }
      None => { host: trimmed.to_owned(), port: default_port, }
    }
  }
}

///|
/// Percent-decode a UTF-8 URI component with a zero-allocation fast path when no escapes appear.
pub fn percent_decode(
  s : StringView,
  plus_as_space~ : Bool = false,
) -> String raise UriError {
  let mut needs_decode = false
  for ch in s {
    if ch == '%' || (plus_as_space && ch == '+') {
      needs_decode = true
      break
    }
  }
  if !needs_decode {
    return s.to_owned()
  }
  let out = @buf.ByteBuf(capacity=s.length())
  let mut state = 0
  let mut hi = 0
  for ch in s {
    match state {
      1 => {
        hi = hex_digit(ch)
        state = 2
      }
      2 => {
        let lo = hex_digit(ch)
        out.write_byte(((hi << 4) | lo).to_byte())
        state = 0
      }
      _ =>
        if ch == '%' {
          state = 1
        } else if plus_as_space && ch == '+' {
          out.write_byte(b' ')
        } else {
          let cp = ch.to_int()
          if cp < 0x80 {
            out.write_byte(cp.to_byte())
          } else if cp < 0x800 {
            out.write_byte((0xC0 | (cp >> 6)).to_byte())
            out.write_byte((0x80 | (cp & 0x3F)).to_byte())
          } else if cp < 0x10000 {
            out.write_byte((0xE0 | (cp >> 12)).to_byte())
            out.write_byte((0x80 | ((cp >> 6) & 0x3F)).to_byte())
            out.write_byte((0x80 | (cp & 0x3F)).to_byte())
          } else {
            out.write_byte((0xF0 | (cp >> 18)).to_byte())
            out.write_byte((0x80 | ((cp >> 12) & 0x3F)).to_byte())
            out.write_byte((0x80 | ((cp >> 6) & 0x3F)).to_byte())
            out.write_byte((0x80 | (cp & 0x3F)).to_byte())
          }
        }
    }
  }
  if state != 0 {
    raise InvalidPercentEncoding("truncated percent-escape")
  }
  @utf8.decode(out.view()) catch {
    _ => raise InvalidPercentEncoding("invalid UTF-8 sequence in URI component")
  }
}

///|
let upper_hex : String = "0123456789ABCDEF"

///|
fn is_unreserved(b : Byte) -> Bool {
  (b >= b'A' && b <= b'Z') ||
  (b >= b'a' && b <= b'z') ||
  (b >= b'0' && b <= b'9') ||
  b == b'-' ||
  b == b'_' ||
  b == b'.' ||
  b == b'~'
}

///|
/// Percent-encode a string into UTF-8 uppercase RFC 3986 form.
pub fn percent_encode(s : StringView) -> String {
  let bytes = @utf8.encode(s)
  let sb = StringBuilder(capacity=bytes.length())
  for b in bytes {
    if is_unreserved(b) {
      sb.write_char(b.to_int().unsafe_to_char())
    } else {
      let v = b.to_int()
      sb.write_char('%')
      sb.write_char(upper_hex[v >> 4].to_int().unsafe_to_char())
      sb.write_char(upper_hex[v & 0x0f].to_int().unsafe_to_char())
    }
  }
  sb.to_string()
}

///|
/// Parse a URI of the form `scheme://[user[:pass]@]host[:port][,host2[:port2]][/path][?query][#fragment]`.
pub fn Uri::parse(raw : StringView) -> Uri raise UriError {
  let scheme_sep = match raw.find("://") {
    Some(idx) => idx
    None => raise InvalidUri("missing '://' scheme separator")
  }
  let scheme = ascii_lower(raw[:scheme_sep])
  if !is_valid_scheme(scheme) {
    raise InvalidUri("invalid URI scheme: \{scheme}")
  }
  let rest = raw[scheme_sep + 3:]
  let (before_frag, fragment) : (StringView, String?) = match rest.find("#") {
    Some(idx) => (rest[:idx], Some(percent_decode(rest[idx + 1:])))
    None => (rest, None)
  }
  let (authority_and_path, query_str) = match before_frag.find("?") {
    Some(q) => (before_frag[:q], before_frag[q + 1:])
    None => (before_frag, "")
  }
  let (authority, raw_path) = match authority_and_path.find("/") {
    Some(s) => (authority_and_path[:s], authority_and_path[s + 1:])
    None => (authority_and_path, "")
  }
  let (user_info, hosts_raw) = match authority.rev_find("@") {
    Some(at) => (Some(authority[:at]), authority[at + 1:])
    None => (None, authority)
  }
  let (username, password) : (String?, String?) = match user_info {
    None => (None, None)
    Some(ui) =>
      match ui.find(":") {
        Some(c) => {
          let u_raw = ui[:c]
          let p_raw = ui[c + 1:]
          let u = if u_raw == "" { None } else { Some(percent_decode(u_raw)) }
          let p = if p_raw == "" { None } else { Some(percent_decode(p_raw)) }
          (u, p)
        }
        None =>
          if ui == "" {
            (None, None)
          } else {
            (Some(percent_decode(ui)), None)
          }
      }
  }
  let hosts : Array[HostPort] = []
  for h in hosts_raw.split(",") {
    hosts.push(HostPort::parse(h))
  }
  if hosts.is_empty() {
    raise InvalidUri("missing host in URI")
  }
  let path = percent_decode(raw_path)
  let query : Array[(String, String)] = []
  if query_str != "" {
    for part in query_str.split("&") {
      if part == "" {
        continue
      }
      match part.find("=") {
        Some(eq) => {
          let k = percent_decode(part[:eq], plus_as_space=true)
          let v = percent_decode(part[eq + 1:], plus_as_space=true)
          query.push((k, v))
        }
        None => query.push((percent_decode(part, plus_as_space=true), ""))
      }
    }
  }
  { scheme, username, password, hosts, path, query, fragment, }
}

///|
/// Parse symmetric peers from a multi-host URI or comma-separated URIs.
/// Only the hosts may differ, so credentials and TLS settings cannot silently
/// change between peers. Commas inside a host list stay in the same URI.
pub fn Uri::parse_peers(raw : StringView) -> Uri raise UriError {
  let input = raw.trim(chars=" ,\t\r\n")
  let mut start = 0
  let mut offset = 0
  let mut first : Uri? = None
  for part in input.split(",") {
    if offset > 0 &&
      part.trim().find("://") is Some(i) &&
      is_valid_scheme(part.trim()[:i]) {
      let u = Uri::parse(input[start:offset - 1].trim())
      match first {
        None => first = Some(u)
        Some(base) => base.merge_hosts(u)
      }
      start = offset
    }
    offset += part.length() + 1
  }
  let last = Uri::parse(input[start:].trim())
  guard first is Some(base) else { return last }
  base.merge_hosts(last)
  base
}

///|
fn Uri::merge_hosts(self : Uri, other : Uri) -> Unit raise UriError {
  if { ..other, hosts: self.hosts, } != self {
    raise InvalidUri("peer URIs must share all settings except hosts")
  }
  self.hosts.append(other.hosts)
}

///|
/// Return the primary host string.
pub fn Uri::host(self : Uri) -> String {
  self.hosts[0].host
}

///|
/// Return the primary host port, falling back to `default` when unspecified.
pub fn Uri::port(self : Uri, default~ : Int32) -> Int32 {
  match self.hosts[0].port {
    Some(p) => p
    None => default
  }
}

///|
/// Return the last value associated with query parameter `key`, if present.
pub fn Uri::query_get(self : Uri, key : String) -> String? {
  let mut res : String? = None
  for pair in self.query {
    if pair.0 == key {
      res = Some(pair.1)
    }
  }
  res
}

///|
/// Return all values associated with query parameter `key` in order.
pub fn Uri::query_all(self : Uri, key : String) -> Array[String] {
  let out : Array[String] = []
  for pair in self.query {
    if pair.0 == key {
      out.push(pair.1)
    }
  }
  out
}

///|
/// Parse query parameter `key` as an integer, returning `None` if absent or invalid.
pub fn Uri::query_int(self : Uri, key : String) -> Int32? {
  match self.query_get(key) {
    Some(v) => Some(@string.parse_int(v) catch { _ => return None })
    None => None
  }
}

///|
/// Parse query parameter `key` as a boolean (`true`/`1`/`yes` vs `false`/`0`/`no`).
pub fn Uri::query_bool(self : Uri, key : String) -> Bool? {
  match self.query_get(key) {
    Some(v) =>
      match ascii_lower(v) {
        "true" | "1" | "yes" | "on" => Some(true)
        "false" | "0" | "no" | "off" => Some(false)
        _ => None
      }
    None => None
  }
}
