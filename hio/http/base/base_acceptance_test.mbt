///|
test "Headers case-insensitive lookup, multi-value, clone, and from_array" {
  let h = @base.Headers::with_capacity(4)
  h.set("X-Request-Id", "req-1")
  assert_eq(h.length(), 1)
  assert_true(h.has("x-request-id"))
  assert_eq(h.get("X-REQUEST-ID"), Some("req-1"))

  h.append("Accept", "application/json")
  h.append("accept", "text/plain")
  assert_eq(h.get("ACCEPT"), Some("application/json"))
  assert_eq(h.get_all("AcCePt"), ["application/json", "text/plain"])
  assert_eq(h.length(), 3)

  // Clone isolation
  let copy = h.clone()
  copy.set("accept", "text/html")
  copy.remove("x-request-id")
  assert_eq(copy.get_all("accept"), ["text/html"])
  assert_eq(copy.get("x-request-id"), None)
  assert_eq(h.get_all("accept"), ["application/json", "text/plain"])
  assert_eq(h.get("x-request-id"), Some("req-1"))

  let from = @base.Headers::from_array([
    ("Host", "api.example"),
    ("X-Tag", "a"),
    ("x-tag", "b"),
  ])
  assert_eq(from.entries().length(), 3)
  assert_eq(from.get_all("X-TAG"), ["a", "b"])
}

///|
test "Cookie parsing and CookieAttr serialization (SameSite, HttpOnly, Secure)" {
  let raw_cookie = " a = 1 ; sid=\"abc=123\" ; empty= ; a=2 "
  let parsed = @base.parse_cookie_header(raw_cookie)
  assert_eq(parsed, [("a", "1"), ("sid", "abc=123"), ("empty", ""), ("a", "2")])
  assert_eq(@base.cookie_get_in_header(raw_cookie, "sid"), Some("abc=123"))
  assert_eq(@base.cookie_get_in_header(raw_cookie, "missing"), None)

  let collected : Array[String] = []
  @base.cookie_iter_in_header(raw_cookie, "a", v => {
    collected.push(v.to_owned())
    false
  })
  assert_eq(collected, ["1", "2"])

  let first_only : Array[String] = []
  @base.cookie_iter_in_header(raw_cookie, "a", v => {
    first_only.push(v.to_owned())
    true
  })
  assert_eq(first_only, ["1"])

  let hdrs = @base.Headers()
  hdrs.append("Cookie", "k1=v1; k2=v2")
  hdrs.append("cookie", "k3=\"v3\"")
  assert_eq(@base.cookie_get(hdrs, "k2"), Some("v2"))
  assert_eq(@base.cookie_get(hdrs, "k3"), Some("v3"))

  let strict_attr : @base.CookieAttr = {
    name: "sid",
    value: "tok",
    domain: Some("auth.example"),
    path: Some("/app"),
    max_age: Some(600),
    http_only: true,
    secure: true,
    same_site: Some(Strict),
  }
  assert_eq(
    strict_attr.to_header_value(),
    "sid=tok; Domain=auth.example; Path=/app; Max-Age=600; HttpOnly; Secure; SameSite=Strict",
  )

  let none_attr : @base.CookieAttr = {
    name: "pub",
    value: "1",
    domain: None,
    path: None,
    max_age: None,
    http_only: false,
    secure: true,
    same_site: Some(None),
  }
  assert_eq(none_attr.to_header_value(), "pub=1; Secure; SameSite=None")

  let lax_attr : @base.CookieAttr = {
    ..@base.CookieAttr("pref", "dark;evil\r\n"),
    http_only: false,
    secure: false,
    same_site: Some(Lax),
  }
  assert_eq(lax_attr.to_header_value(), "pref=darkevil; Path=/; SameSite=Lax")
}

///|
test "is_token_bytes SIMD vs scalar parity" {
  defer @simd.set_forced_fallback(false)

  let samples : Array[Bytes] = [
    b"", b"a", b"Content-Type", b"bad\x00null", b"bad\x7fdel", b"utf8-caf\xc3\xa9",
  ]
  for raw in samples {
    let padded = b"XYZ" + raw + b"W"
    for v in [raw[:], padded[3:3 + raw.length()]] {
      @simd.set_forced_fallback(false)
      let s_tok = @base.is_token_bytes(v)
      @simd.set_forced_fallback(true)
      let f_tok = @base.is_token_bytes(v)
      @simd.set_forced_fallback(false)
      assert_eq(s_tok, f_tok)
    }
  }
  assert_true(@base.is_token_bytes(b"!#$%&'*+-.^_`|~09AZaz"))
  assert_true(!@base.is_token_bytes(b""))
  assert_true(!@base.is_token_bytes(b"bad/slash"))
  assert_true(!@base.is_token_bytes(b"bad:colon"))
}
