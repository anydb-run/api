///|
fn is_all_ascii_digits(s : StringView) -> Bool {
  if s.is_empty() {
    return false
  }
  for i in 0..<s.length() {
    let ch = s.unsafe_get(i).to_int()
    if ch < 48 || ch > 57 {
      return false
    }
  }
  true
}

///|
fn has_port_colon(s : StringView) -> Int32? {
  let len = s.length()
  let mut i = len - 1
  while i >= 0 {
    let ch = s.unsafe_get(i).to_int()
    if ch == 58 {
      return Some(i)
    }
    if ch < 48 || ch > 57 {
      return None
    }
    i -= 1
  }
  None
}

///|
fn strip_host_port(host : StringView) -> StringView {
  if host.has_prefix("[") {
    match host.find("]") {
      Some(end_idx) => host[:end_idx + 1]
      None => host
    }
  } else {
    match has_port_colon(host) {
      Some(idx) => {
        // Ensure there isn't another ':' (bare IPv6 without brackets)
        let prefix = host[:idx]
        if prefix.contains(":") {
          host
        } else {
          prefix
        }
      }
      None => host
    }
  }
}

///|
/// Extract the registrable domain from a domain name (e.g. `a.b.example.com` -> `example.com`),
/// returning the input unchanged for IPv4 addresses, bare suffixes, or invalid inputs (matching `xtld::tld`).
pub fn tld(domain : StringView) -> StringView {
  match icann_table().domain_bounds(domain) {
    Some((dom_start, suf_start, end_idx, _)) => {
      let suf = domain[suf_start:end_idx]
      if is_all_ascii_digits(suf) {
        domain
      } else {
        domain[dom_start:]
      }
    }
    None => domain
  }
}

///|
/// Strip an optional `:port` and reduce the host to its registrable domain
/// (e.g. `a.b.example.com:8080` -> `example.com`).
pub fn host_port_tld(host : StringView) -> StringView {
  tld(strip_host_port(host))
}

///|
/// Extract the `host[:port]` authority from a URL.
pub fn url_host_port(url : StringView) -> StringView {
  let after_scheme = match url.find("://") {
    Some(idx) => url[idx + 3:]
    None => url
  }
  let mut end = after_scheme.length()
  for sep in ["/", "?", "#"] {
    if after_scheme.find(sep) is Some(idx) && idx < end {
      end = idx
    }
  }
  let authority = after_scheme[:end]
  match authority.rev_find("@") {
    Some(at) => authority[at + 1:]
    None => authority
  }
}

///|
/// Extract the registrable domain from a URL.
pub fn url_tld(url : StringView) -> StringView {
  host_port_tld(url_host_port(url))
}

///|
fn is_valid_domain_chars(host : StringView) -> Bool {
  if host.is_empty() || host.length() > 253 {
    return false
  }
  for i in 0..<host.length() {
    let ch = host.unsafe_get(i).to_int()
    if ch <= 32 || ch == 127 {
      return false
    }
    match ch {
      34
      | 35
      | 39
      | 44
      | 47
      | 58
      | 59
      | 60
      | 61
      | 62
      | 63
      | 64
      | 91
      | 92
      | 93 => return false
      _ => ()
    }
  }
  true
}

///|
fn ends_with_ascii_ci(s : StringView, suffix : StringView) -> Bool {
  let sl = s.length()
  let fl = suffix.length()
  if sl < fl {
    return false
  }
  let base = sl - fl
  for i in 0..<fl {
    let mut a = s.unsafe_get(base + i).to_int()
    let b = suffix.unsafe_get(i).to_int()
    if a >= 65 && a <= 90 {
      a = a + 32
    }
    if a != b {
      return false
    }
  }
  true
}

///|
/// Strictly extract the registrable internet domain suitable for `Set-Cookie` `Domain`
/// attributes, rejecting IP literals, `localhost`/`*.localhost`, and bare public suffixes.
pub fn registrable(host : StringView) -> StringView? {
  if !is_valid_domain_chars(host) {
    return None
  }
  let bare = if host.has_suffix(".") { host[:host.length() - 1] } else { host }
  if ends_with_ascii_ci(bare, "localhost") &&
    (bare.length() == 9 || bare.unsafe_get(bare.length() - 10).to_int() == 46) {
    return None
  }
  match icann_table().domain_bounds(host) {
    Some((dom_start, suf_start, end_idx, _)) => {
      let suf = host[suf_start:end_idx]
      if is_all_ascii_digits(suf) {
        return None
      }
      Some(host[dom_start:])
    }
    None => None
  }
}
