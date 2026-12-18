///|
async fn test_real_ip_untrusted_and_trusted() -> Unit {
  let seen : Array[String] = []
  let app = @srv.Router().get("/ip", (req, sink) => {
    seen.push(@mw.real_ip_of(req))
    @srv.send_text(sink, @base.STATUS_OK, @mw.real_ip_of(req))
  })
  let untrusted = @srv.Router().merge(app).layer(@mw.RealIp())
  let trusted = @srv.Router().merge(app).layer(@mw.RealIp().trusted())

  let h = @base.Headers()
  h.set("X-Forwarded-For", "1.2.3.4, 5.6.7.8")
  let req1 = @srv.Request(@base.Get, "/ip", headers=h, peer_ip="10.0.0.1")
  let s1 = @srv.MemSink()
  untrusted.handle(req1, s1)
  assert_eq(s1.body_text(), "10.0.0.1")

  let req2 = @srv.Request(@base.Get, "/ip", headers=h, peer_ip="10.0.0.1")
  let s2 = @srv.MemSink()
  trusted.handle(req2, s2)
  assert_eq(s2.body_text(), "1.2.3.4")

  h.set("CF-Connecting-IP", "9.9.9.9")
  let req3 = @srv.Request(@base.Get, "/ip", headers=h, peer_ip="10.0.0.1")
  let s3 = @srv.MemSink()
  trusted.handle(req3, s3)
  assert_eq(s3.body_text(), "9.9.9.9")

  // with_trusted_proxies walks XFF right-to-left and rejects spoofed leftmost entries
  let multi_hop = @srv.Router()
    .merge(app)
    .layer(@mw.RealIp().with_trusted_proxies(["10.0.0.1", "10.0.0.2"]))
  let h_spoof = @base.Headers()
  h_spoof.set("X-Forwarded-For", "99.99.99.99, 1.2.3.4, 10.0.0.2")
  let s4 = @srv.MemSink()
  multi_hop.handle(
    @srv.Request(@base.Get, "/ip", headers=h_spoof, peer_ip="10.0.0.1"),
    s4,
  )
  assert_eq(s4.body_text(), "1.2.3.4")

  // Untrusted direct peer cannot spoof forwarding headers when proxies are pinned
  let s5 = @srv.MemSink()
  multi_hop.handle(
    @srv.Request(@base.Get, "/ip", headers=h_spoof, peer_ip="203.0.113.5"),
    s5,
  )
  assert_eq(s5.body_text(), "203.0.113.5")
}

///|
async fn test_cors_and_body_limit_and_trace() -> Unit {
  let logs : Array[@mw.TraceRecord] = []
  let app = @srv.Router()
    .post("/echo", (req, sink) => {
      let body = req.body.read_all(max_len=1024)
      @srv.send_bytes(sink, @base.STATUS_OK, "text/plain", body)
    })
    .layer(@mw.BodyLimit(4))
    .layer(
      @mw.Cors()
      .with_origin(@mw.CorsOrigin::Fixed(["https://app.test"]))
      .with_credential(true),
    )
    .layer(@mw.RealIp().trusted())
    .layer(@mw.TraceLog(on_log=r => logs.push(r)))

  // OPTIONS preflight
  let h_opt = @base.Headers()
  h_opt.set("Origin", "https://app.test")
  let s_opt = @srv.MemSink()
  app.handle(@srv.Request(@base.Options, "/echo", headers=h_opt), s_opt)
  assert_eq(s_opt.status(), @base.STATUS_NO_CONTENT)
  assert_eq(
    s_opt.headers().get("access-control-allow-origin"),
    Some("https://app.test"),
  )
  assert_eq(
    s_opt.headers().get("access-control-allow-credentials"),
    Some("true"),
  )

  // Body too large via BytesBody
  let h_big = @base.Headers()
  h_big.set("Origin", "https://app.test")
  let s_big = @srv.MemSink()
  app.handle(
    @srv.Request(
      @base.Post,
      "/echo",
      headers=h_big,
      body=@srv.BytesBody(b"12345"),
    ),
    s_big,
  )
  assert_eq(s_big.status(), @base.STATUS_PAYLOAD_TOO_LARGE)

  // Valid body
  let s_ok = @srv.MemSink()
  app.handle(
    @srv.Request(
      @base.Post,
      "/echo",
      headers=h_big,
      body=@srv.BytesBody(b"ok"),
      peer_ip="127.0.0.1",
    ),
    s_ok,
  )
  assert_eq(s_ok.status(), @base.STATUS_OK)
  assert_eq(s_ok.body_text(), "ok")
  assert_eq(
    s_ok.headers().get("access-control-allow-origin"),
    Some("https://app.test"),
  )
  assert_eq(logs.length(), 3)
  assert_eq(logs[2].status, @base.STATUS_OK)
  assert_eq(logs[2].meth, "POST")

  // Rejected fixed origin still emits Vary: Origin, and non-CORS OPTIONS passes through
  let h_bad = @base.Headers()
  h_bad.set("Origin", "https://evil.test")
  let s_rej = @srv.MemSink()
  app.handle(
    @srv.Request(@base.Post, "/echo", headers=h_bad, body=@srv.BytesBody(b"hi")),
    s_rej,
  )
  assert_eq(s_rej.headers().get("vary"), Some("Origin"))
  assert_eq(s_rej.headers().get("access-control-allow-origin"), None)

  let s_opt_plain = @srv.MemSink()
  app.handle(@srv.Request(@base.Options, "/echo"), s_opt_plain)
  assert_eq(s_opt_plain.status(), @base.STATUS_METHOD_NOT_ALLOWED)

  // Non-BodyTooLarge errors propagate out of BodyLimit instead of returning 204
  let failing = @srv.FnService((_, _) => {
    raise @srv.HttpError::BadRequest("bad chunk")
  })
  let wrapped_fail = @mw.BodyLimit(64).wrap(failing)
  let mut caught = false
  wrapped_fail.handle(@srv.Request(@base.Post, "/bad"), @srv.MemSink()) catch {
    @srv.HttpError::BadRequest(_) => caught = true
    _ => ()
  }
  assert_true(caught)

  // Vary deduplication is case-insensitive across comma-separated lists
  let vary_svc = @mw.Cors()
    .with_origin(@mw.CorsOrigin::Fixed(["https://app.example"]))
    .wrap(
      @srv.FnService((_, sink) => {
        let h = @base.Headers()
        h.set("Vary", "accept-encoding, origin")
        @srv.send_bytes(sink, @base.STATUS_OK, "text/plain", b"ok", headers=h)
      }),
    )
  let h_orig = @base.Headers()
  h_orig.set("Origin", "https://app.example")
  let s_vary = @srv.MemSink()
  vary_svc.handle(@srv.Request(@base.Get, "/v", headers=h_orig), s_vary)
  assert_eq(s_vary.headers().get_all("vary"), ["accept-encoding, origin"])
}
