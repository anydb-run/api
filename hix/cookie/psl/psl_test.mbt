///|
test "registrable domain uses psl and validates hosts" {
  assert_eq(@psl.registrable_domain("example.com:8443"), Some("example.com"))
  assert_eq(
    @psl.registrable_domain("api.example.com.cn:8443"),
    Some("example.com.cn"),
  )
  assert_eq(
    @psl.registrable_domain("API.Example.CO.UK.:443"),
    Some("example.co.uk"),
  )
  // Wildcard and exception rules from ICANN PSL
  assert_eq(@psl.registrable_domain("a.b.c.kobe.jp"), Some("b.c.kobe.jp"))
  assert_eq(@psl.registrable_domain("www.city.kobe.jp"), Some("city.kobe.jp"))
  assert_eq(@psl.registrable_domain("a.test.ck"), Some("a.test.ck"))
  assert_eq(@psl.registrable_domain("www.www.ck"), Some("www.ck"))
  for
    bad in [
      "CO.UK", "com.cn", "test.ck", "c.kobe.jp", "localhost", "sub.localhost", "127.0.0.1:8080",
      "[::1]:8080", "single", "foo.127.0.0.1", "a.b; Domain=evil.com", "bad;evil.example.com",
      "bad..name", "api.example.com:0", "api.example.com:65536",
    ] {
    assert_eq(@psl.registrable_domain(bad), None)
  }
  assert_true(
    try {
      ignore(@psl.fixed("Shop.Example.NET"))
      true
    } catch {
      _ => false
    },
  )
  for bad_psl in ["CO.UK", "com.cn", "test.ck", "localhost", "127.0.0.1"] {
    let err : @cookie.CookieError? = try {
      ignore(@psl.fixed(bad_psl))
      None
    } catch {
      e => Some(e)
    }
    assert_eq(err, Some(BadDomain))
  }
}

///|
async fn test_auto_tld_middleware() -> Unit {
  let h_orig_xfh = @base.Headers()
  h_orig_xfh.set("Origin", "https://ui.example.org")
  h_orig_xfh.set("X-Forwarded-Host", "Api.Example.COM.CN.:8443")

  let untrusted_svc = @srv.Router()
    .get("/ping", (_req, sink) => @srv.send_text(sink, @base.STATUS_OK, "pong"))
    .layer(@cookie.CookieI().with_domain(@psl.auto_tld()))
  let s_untrusted = @srv.MemSink()
  untrusted_svc.handle(
    Request(Get, "/ping", host="backend.example.net", headers=h_orig_xfh),
    s_untrusted,
  )
  assert_true(
    s_untrusted.headers().get_all("set-cookie")[0].contains(
      "Domain=example.net;",
    ),
  )

  let trusted_svc = @srv.Router()
    .get("/ping", (_req, sink) => @srv.send_text(sink, @base.STATUS_OK, "pong"))
    .layer(
      @cookie.CookieI()
      .with_domain(@psl.auto_tld())
      .with_trusted_forwarded_host(true),
    )
  let s_trusted = @srv.MemSink()
  trusted_svc.handle(
    Request(Get, "/ping", host="backend.example.net", headers=h_orig_xfh),
    s_trusted,
  )
  let got_trusted = s_trusted.headers().get_all("set-cookie")[0]
  assert_true(got_trusted.contains("Domain=example.com.cn;"), msg=got_trusted)
}
