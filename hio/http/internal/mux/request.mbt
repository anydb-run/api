///|
/// HTTP/2 and HTTP/3 field names must already be lowercase ASCII tokens.
fn valid_name(name : String) -> Bool {
  if name.is_empty() {
    return false
  }
  for i in 0..<name.length() {
    let ch = name.code_unit_at(i).to_int()
    if (ch >= 65 && ch <= 90) || !@base.is_tchar(ch) {
      return false
    }
  }
  true
}

///|
/// Decode the four supported pseudo-fields into fixed slots. Regular fields
/// stay in wire order. Only split cookies require a second pass.
fn request(
  fields : Array[(String, String)],
  peer_ip : String,
  env : (String) -> String?,
) -> @srv.Request raise {
  let headers = @base.Headers::with_capacity(fields.length())
  let mut meth : String? = None
  let mut scheme : String? = None
  let mut path_field : String? = None
  let mut authority : String? = None
  let mut host_field : String? = None
  let mut has_length = false
  let mut cookie_count = 0
  for (k, v) in fields {
    guard !@base.has_ctl_or_crlf(v) &&
      !v.has_prefix(" ") &&
      !v.has_suffix(" ") &&
      !v.has_prefix("\t") &&
      !v.has_suffix("\t") else {
      fail("invalid field")
    }
    if k.has_prefix(":") {
      guard headers.length() == 0 else { fail("late pseudo-header") }
      match k {
        ":method" if meth is None => meth = Some(v)
        ":scheme" if scheme is None => scheme = Some(v)
        ":path" if path_field is None => path_field = Some(v)
        ":authority" if authority is None => authority = Some(v)
        _ => fail("invalid pseudo-header")
      }
    } else {
      guard valid_name(k) &&
        !forbidden(k) &&
        (k != "te" || @base.ascii_eq_ignore_case(v, "trailers")) else {
        fail("invalid connection field")
      }
      if k == "content-length" {
        guard !has_length && @base.parse_dec_nonneg(v) is Some(_) else {
          fail("invalid content length")
        }
        has_length = true
      } else if k == "host" {
        guard host_field is None else { fail("duplicate host") }
        host_field = Some(v)
      } else if k == "cookie" {
        cookie_count += 1
      }
      headers.append(k, v)
    }
  }
  guard meth is Some(m) && @base.is_token(m) && m != "CONNECT" else {
    fail("unsupported method")
  }
  guard scheme is Some("https") else { fail("scheme") }
  guard path_field is Some(target) &&
    (target.has_prefix("/") || (m == "OPTIONS" && target == "*")) &&
    !target.contains("#") &&
    !target.contains(" ") else {
    fail("path")
  }
  let host = authority.unwrap_or(host_field.unwrap_or(""))
  guard host != "" &&
    !host.contains("@") &&
    !host.contains(" ") &&
    host_field.unwrap_or(host) == host else {
    fail("authority")
  }
  if host_field is None {
    headers.append("host", host)
  }
  if cookie_count > 1 {
    headers.set("cookie", headers.get_all("cookie").join("; "))
  }
  let (path, query) = match target.split_once("?") {
    Some((a, b)) => (a.to_owned(), b.to_owned())
    None => (target, "")
  }
  @srv.Request(
    @base.Method::parse(m),
    path,
    query~,
    host~,
    headers~,
    peer_ip~,
    env~,
  )
}
