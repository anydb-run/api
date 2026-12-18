///|
/// Shared RPC configuration for `demo`.
pub fn rpc_config() -> @core.RpcConfig {
  {
    ..@core.RpcConfig::default(),
    batch_limit: 16,
    max_arg_len: 4096,
    max_body_len: 16384,
  }
}

///|
fn parse_u64_dec(s : String) -> UInt64 {
  let mut acc = 0UL
  if s.is_empty() {
    return 0UL
  }
  for ch in s {
    if ch < '0' || ch > '9' {
      return 0UL
    }
    acc = acc * 10UL + (ch.to_int() - 48).to_uint64()
  }
  acc
}

///|
/// Build the `demo` HTTP service with standalone middleware configuration.
pub fn build_app(rpc : @core.RpcService) -> &@srv.Service {
  let router = rpc.mount(
    @srv.Router().get("/health", (_, sink) => {
      @srv.send_bytes(sink, @base.STATUS_OK, "text/plain", b"ok")
    }),
  )
  let cap_store = @cap_core.MemStore()
  let cap_engine = try! @cap_core.Captcha(
    cap_store,
    @crypto.random_bytes(@cap_core.SALT_LEN),
  )
  let cookie_layer = @cookie.CookieI::uid_head((_dev, _host, req) => {
    match req.attrs.get(@mod_demo.uid_lookup_key) {
      Some(counter) => counter.val += 1U
      None => ()
    }
    match req.headers.get("x-demo-uid") {
      Some(raw) => parse_u64_dec(raw.trim().to_owned())
      None => 0UL
    }
  })
  let count_layer = @srv.FnLayer(next => {
    @srv.FnService((req, sink) => {
      req.attrs.set(@mod_demo.uid_lookup_key, { val: 0U, })
      next.handle(req, sink)
    })
  })
  router
  .layer(cookie_layer)
  .layer(count_layer)
  .layer(@captcha.CaptchaLayer(cap_engine))
  .layer(@http_mw.RealIp().trusted())
  .layer(
    @http_mw.Cors()
    .with_credential(true)
    .with_headers("Content-Type, Accept-Language, X-Demo-Uid"),
  )
}
