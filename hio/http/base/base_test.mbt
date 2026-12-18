///|
test "method parse and formatting" {
  assert_eq(@base.Method::parse("GET"), Get)
  assert_eq(@base.Method::parse("PUT"), Put)
  assert_eq(@base.Method::parse("POST"), Post)
  assert_eq(@base.Method::parse("DELETE"), Delete)
  assert_eq(@base.Method::parse("OPTIONS"), Options)
  assert_eq(@base.Method::parse("CUSTOM"), Other("CUSTOM"))
  assert_eq(@base.Method::parse_bytes(b"GET"), Get)
  assert_eq(@base.Method::parse_bytes(b"PUT"), Put)
  assert_eq(@base.Method::parse_bytes(b"POST"), Post)
  assert_eq(@base.Method::parse_bytes(b"DELETE"), Delete)
  assert_eq(@base.Method::parse_bytes(b"PATCH"), Patch)
  assert_eq(@base.Method::parse_bytes(b"HEAD"), Head)
  assert_eq(@base.Method::parse_bytes(b"OPTIONS"), Options)
  assert_eq(@base.Method::parse_bytes(b"CUSTOM"), Other("CUSTOM"))
  assert_eq(@base.Method::Put.to_string(), "PUT")
  assert_eq(@base.status_reason(@base.STATUS_OK), "OK")
  assert_eq(
    @base.status_line_bytes(@base.STATUS_OK),
    Some(b"HTTP/1.1 200 OK\r\n"),
  )
  assert_eq(
    @base.status_reason(@base.STATUS_PAYLOAD_TOO_LARGE),
    "Content Too Large",
  )
  assert_eq(@base.parse_dec_nonneg(" 42 "), Some(42))
  assert_eq(@base.parse_dec_nonneg("-1"), None)
}

///|
test "headers case-insensitive and multi-value" {
  let h = @base.Headers()
  h.set("Content-Type", "application/json")
  assert_eq(h.get("content-type"), Some("application/json"))
  assert_true(h.has("CONTENT-TYPE"))

  h.append("Set-Cookie", "a=1; Path=/")
  h.append("set-cookie", "b=2; Path=/")
  assert_eq(h.get_all("SET-COOKIE"), ["a=1; Path=/", "b=2; Path=/"])

  h.set("Set-Cookie", "c=3")
  assert_eq(h.get_all("set-cookie"), ["c=3"])
  h.remove("CONTENT-TYPE")
  assert_eq(h.get("content-type"), None)
}

///|
test "cookie parse and set-cookie format" {
  let h = @base.Headers()
  h.append("Cookie", "foo=bar; i=\"abc123\"; empty=")
  h.append("Cookie", "extra=42")
  assert_eq(@base.cookie_get(h, "foo"), Some("bar"))
  assert_eq(@base.cookie_get(h, "i"), Some("abc123"))
  assert_eq(@base.cookie_get(h, "extra"), Some("42"))
  assert_eq(@base.cookie_get(h, "missing"), None)

  let attr = @base.CookieAttr::{
    ..@base.CookieAttr("i", "xyz"),
    domain: Some("example.com"),
    max_age: Some(3600),
  }
  assert_eq(
    attr.to_header_value(),
    "i=xyz; Domain=example.com; Path=/; Max-Age=3600; HttpOnly; Secure; SameSite=Lax",
  )
  let evil_attr = @base.CookieAttr::CookieAttr("i", "abc\r\nSet-Cookie: x=1")
  assert_true(!@base.has_ctl_or_crlf(evil_attr.to_header_value()))
  assert_eq(@base.parse_dec_nonneg(" \t42\t "), Some(42))
  assert_eq(@base.parse_dec_nonneg("\n42"), None)
}

///|
test "attr map heterogeneous storage" {
  let k_str : @base.AttrKey[String] = @base.AttrKey()
  let k_int : @base.AttrKey[Int32] = @base.AttrKey()
  let map = @base.AttrMap()
  assert_eq(map.get(k_str), None)
  map.set(k_str, "127.0.0.1")
  map.set(k_int, 42)
  assert_true(map.has(k_str))
  assert_eq(map.get(k_str), Some("127.0.0.1"))
  assert_eq(map.get(k_int), Some(42))
  map.remove(k_str)
  assert_eq(map.get(k_str), None)
  assert_eq(map.get(k_int), Some(42))
  assert_eq(@base.Method::parse_bytes(b"\x80\x81\x82\x83\x84"), Other("?????"))
  assert_eq(@base.Method::parse_bytes(b"PROPFIND"), Other("PROPFIND"))
  assert_true(@base.is_token("Content-Type"))
  assert_true(!@base.is_token(""))
  assert_true(!@base.is_token("Bad Header"))
  assert_true(!@base.is_token("Bad:Header"))
  let emoji_cookie = @base.CookieAttr::CookieAttr("k", "hi😀;\r\nok")
  assert_eq(
    emoji_cookie.to_header_value(),
    "k=hi😀ok; Path=/; HttpOnly; Secure; SameSite=Lax",
  )
}

///|
test "token byte validation in hio/http/base" {
  assert_true(@base.is_token_bytes(b"X-Custom-Header-123"))
  assert_true(!@base.is_token_bytes(b""))
  assert_true(!@base.is_token_bytes(b"Bad Header"))
}
