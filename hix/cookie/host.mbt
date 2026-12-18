///|
/// Lowercase ASCII uppercase characters in `s` (zero-copy when already lowercase).
pub fn ascii_to_lower(s : StringView) -> String {
  let len = s.length()
  let mut has_upper = false
  for i in 0..<len {
    let c = s.unsafe_get(i).to_int()
    if c >= 65 && c <= 90 {
      has_upper = true
      break
    }
  }
  if !has_upper {
    return s.to_owned()
  }
  let sb = StringBuilder()
  for ch in s {
    if ch >= 'A' && ch <= 'Z' {
      sb.write_char((ch.to_int() + 32).to_byte().to_char())
    } else {
      sb.write_char(ch)
    }
  }
  sb.to_string()
}

///|
fn parse_port_str(raw : StringView) -> UInt16? {
  let len = raw.length()
  if len == 0 || len > 5 {
    return None
  }
  let mut val = 0
  for i in 0..<len {
    let c = raw.unsafe_get(i).to_int()
    if c < 48 || c > 57 {
      return None
    }
    val = val * 10 + (c - 48)
  }
  if val <= 0 || val > 65535 {
    return None
  }
  Some(val.to_uint16())
}

///|
fn split_port(authority : StringView) -> (StringView, UInt16?)? {
  if authority.is_empty() {
    return None
  }
  if authority.has_prefix("[") {
    match authority.find("]") {
      Some(close) => {
        let host = authority[:close + 1]
        let tail = authority[close + 1:]
        if tail.is_empty() {
          return Some((host, None))
        }
        if !tail.has_prefix(":") {
          return None
        }
        match parse_port_str(tail[1:]) {
          Some(port) => Some((host, Some(port)))
          None => None
        }
      }
      None => None
    }
  } else {
    match authority.rev_find(":") {
      Some(colon) =>
        match parse_port_str(authority[colon + 1:]) {
          Some(port) => Some((authority[:colon], Some(port)))
          None => None
        }
      None => Some((authority, None))
    }
  }
}

///|
/// Extract the normalized host part from an HTTP `Host` / `X-Forwarded-Host` authority, stripping port and trailing dot.
pub fn parse_authority_host(authority : StringView) -> StringView? {
  match split_port(authority) {
    Some((name, _)) =>
      if name.has_suffix(".") {
        Some(name[:name.length() - 1])
      } else {
        Some(name)
      }
    None => None
  }
}

///|
fn is_domain(name : StringView) -> Bool {
  let len = name.length()
  if len == 0 || len > 253 {
    return false
  }
  let mut label_len = 0
  let mut prev_hyphen = false
  let mut last_all_digits = true
  for i in 0..<len {
    let ch = name.unsafe_get(i).to_int()
    if ch == 46 {
      if label_len == 0 || label_len > 63 || prev_hyphen {
        return false
      }
      label_len = 0
      prev_hyphen = false
      last_all_digits = true
    } else {
      let is_digit = ch >= 48 && ch <= 57
      let is_alpha = (ch >= 97 && ch <= 122) || (ch >= 65 && ch <= 90)
      let is_hyphen = ch == 45
      if !is_digit && !is_alpha && !is_hyphen {
        return false
      }
      if label_len == 0 && is_hyphen {
        return false
      }
      label_len += 1
      if label_len > 63 {
        return false
      }
      prev_hyphen = is_hyphen
      if !is_digit {
        last_all_digits = false
      }
    }
  }
  if label_len == 0 || label_len > 63 || prev_hyphen {
    return false
  }
  !last_all_digits
}

///|
/// Validate that `host` is a syntactically valid multi-label DNS domain suitable for a cookie `Domain` attribute
/// (rejecting IP literals, single-label names, `localhost`, and trailing dots).
pub fn is_valid_cookie_domain(host : StringView) -> Bool {
  if !is_domain(host) || !host.contains(".") {
    return false
  }
  let lower = ascii_to_lower(host)
  lower != "localhost" && !lower.has_suffix(".localhost")
}

///|
fn parse_ipv4_pair(s : StringView) -> (Int32, Int32)? {
  let mut o0 = 0
  let mut o1 = 0
  let mut o2 = 0
  let mut octet_idx = 0
  let mut cur = 0
  let mut digits = 0
  let mut leading_zero = false
  for i in 0..<s.length() {
    let ch = s.unsafe_get(i).to_int()
    if ch == 46 {
      if digits == 0 || octet_idx >= 3 {
        return None
      }
      if octet_idx == 0 {
        o0 = cur
      } else if octet_idx == 1 {
        o1 = cur
      } else {
        o2 = cur
      }
      octet_idx += 1
      cur = 0
      digits = 0
      leading_zero = false
    } else if ch >= 48 && ch <= 57 {
      let d = ch - 48
      if digits == 0 {
        leading_zero = d == 0
      } else if leading_zero {
        return None
      }
      digits += 1
      if digits > 3 {
        return None
      }
      cur = cur * 10 + d
      if cur > 255 {
        return None
      }
    } else {
      return None
    }
  }
  if digits == 0 || octet_idx != 3 {
    return None
  }
  Some(((o0 << 8) | o1, (o2 << 8) | cur))
}

///|
fn is_valid_ipv4(name : StringView) -> Bool {
  parse_ipv4_pair(name) is Some(_)
}

///|
fn parse_hex_group(s : StringView) -> Int32? {
  let len = s.length()
  if len == 0 || len > 4 {
    return None
  }
  let mut val = 0
  for i in 0..<len {
    let ch = s.unsafe_get(i).to_int()
    let digit = if ch >= 48 && ch <= 57 {
      ch - 48
    } else if ch >= 97 && ch <= 102 {
      ch - 87
    } else if ch >= 65 && ch <= 70 {
      ch - 55
    } else {
      return None
    }
    val = (val << 4) | digit
  }
  Some(val)
}

///|
fn parse_ipv6_segments_into(
  s : StringView,
  allow_ipv4 : Bool,
  groups : FixedArray[Int32],
  offset : Int32,
  max_count : Int32,
) -> Int32? {
  if s.is_empty() {
    return Some(0)
  }
  let mut start = 0
  let mut count = 0
  let len = s.length()
  let mut idx = 0
  while idx <= len {
    let at_end = idx == len
    let at_colon = !at_end && s.unsafe_get(idx).to_int() == 58
    if at_end || at_colon {
      let part = s[start:idx]
      if part.is_empty() {
        return None
      }
      if at_end && allow_ipv4 && part.contains(".") {
        match parse_ipv4_pair(part) {
          Some((hi, lo)) => {
            if count + 2 > max_count {
              return None
            }
            groups[offset + count] = hi
            groups[offset + count + 1] = lo
            count += 2
          }
          None => return None
        }
      } else {
        match parse_hex_group(part) {
          Some(g) => {
            if count + 1 > max_count {
              return None
            }
            groups[offset + count] = g
            count += 1
          }
          None => return None
        }
      }
      start = idx + 1
    }
    idx += 1
  }
  Some(count)
}

///|
fn hex_digit_char(nibble : Int32) -> Char {
  let d = nibble & 0xF
  if d < 10 {
    (48 + d).to_byte().to_char()
  } else {
    (87 + d).to_byte().to_char()
  }
}

///|
fn write_hex_group(sb : StringBuilder, val : Int32) -> Unit {
  if val >= 0x1000 {
    sb.write_char(hex_digit_char(val >> 12))
  }
  if val >= 0x100 {
    sb.write_char(hex_digit_char(val >> 8))
  }
  if val >= 0x10 {
    sb.write_char(hex_digit_char(val >> 4))
  }
  sb.write_char(hex_digit_char(val))
}

///|
fn format_ipv6_canonical(groups : FixedArray[Int32]) -> String {
  // RFC 5952: compress longest consecutive run of >=2 zero groups (leftmost wins ties).
  let mut best_start = -1
  let mut best_len = 0
  let mut cur_start = -1
  let mut cur_len = 0
  for i in 0..<8 {
    if groups[i] == 0 {
      if cur_start < 0 {
        cur_start = i
        cur_len = 1
      } else {
        cur_len += 1
      }
      if cur_len > best_len {
        best_start = cur_start
        best_len = cur_len
      }
    } else {
      cur_start = -1
      cur_len = 0
    }
  }
  if best_len < 2 {
    best_start = -1
    best_len = 0
  }
  let sb = StringBuilder()
  let mut i = 0
  while i < 8 {
    if i == best_start {
      sb.write_string("::")
      i += best_len
    } else {
      if i > 0 && !(best_start >= 0 && i == best_start + best_len) {
        sb.write_char(':')
      }
      write_hex_group(sb, groups[i])
      i += 1
    }
  }
  sb.to_string()
}

///|
fn parse_ipv6_canonical(raw : StringView) -> String? {
  if raw.is_empty() {
    return None
  }
  let groups : FixedArray[Int32] = FixedArray::make(8, 0)
  match raw.find("::") {
    Some(dbl) => {
      let left_raw = raw[:dbl]
      let right_raw = raw[dbl + 2:]
      if right_raw.contains("::") {
        return None
      }
      let left_cnt = match
        parse_ipv6_segments_into(left_raw, false, groups, 0, 7) {
        Some(v) => v
        None => return None
      }
      let right_cnt = match
        parse_ipv6_segments_into(
          right_raw,
          true,
          groups,
          left_cnt,
          7 - left_cnt,
        ) {
        Some(v) => v
        None => return None
      }
      if right_cnt > 0 {
        let right_base = 8 - right_cnt
        for j in 0..<right_cnt {
          let i = right_cnt - 1 - j
          groups[right_base + i] = groups[left_cnt + i]
        }
        for i in left_cnt..<right_base {
          groups[i] = 0
        }
      }
    }
    None =>
      match parse_ipv6_segments_into(raw, true, groups, 0, 8) {
        Some(cnt) if cnt == 8 => ()
        _ => return None
      }
  }
  Some(format_ipv6_canonical(groups))
}

///|
fn req_authority(req : @srv.Request) -> String? {
  if !req.host.is_empty() {
    return Some(req.host)
  }
  match req.headers.get("host") {
    Some(h) if !h.is_empty() => Some(h)
    _ => None
  }
}

///|
fn cookie_host(
  req : @srv.Request,
  trusted_forwarded_host~ : Bool = false,
) -> StringView? {
  if trusted_forwarded_host {
    let forwarded = req.headers.get_all("x-forwarded-host")
    if forwarded.length() > 1 {
      return None
    }
    if forwarded.length() == 1 {
      return parse_authority_host(forwarded[0])
    }
  }
  match req_authority(req) {
    Some(auth) => parse_authority_host(auth)
    None => None
  }
}

///|
fn request_host(req : @srv.Request) -> String? {
  let auth = match req_authority(req) {
    Some(a) => a
    None => return None
  }
  let name = match parse_authority_host(auth) {
    Some(n) => n
    None => return None
  }
  if name.has_prefix("[") {
    if !name.has_suffix("]") || name.length() < 2 {
      return None
    }
    return parse_ipv6_canonical(name[1:name.length() - 1])
  }
  if is_domain(name) {
    Some(ascii_to_lower(name))
  } else if is_valid_ipv4(name) {
    Some(name.to_owned())
  } else {
    None
  }
}
