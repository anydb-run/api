///|
priv struct CapTestApi {}

///|
impl @core.RpcHandler for CapTestApi with fn func_meta(self, uri) {
  ignore(self)
  if uri == "cap/clear" {
    { is_stream: false, writes_head: false, needs_captcha: true, }
  } else {
    @core.FuncMeta::default()
  }
}

///|
impl @core.RpcHandler for CapTestApi with fn call(
  self,
  ctx,
  uri,
  _call_id,
  _arg,
  tx,
) {
  ignore(self)
  if uri != "cap/clear" {
    tx.send_status(MissFunc)
    return
  }
  let _ : @core.Ext[@captcha.Captcha] = ctx.extract_ext()
  tx.send_ok("cleared")
}

///|
async fn test_captcha_endpoint_and_verify() -> Unit {
  let salt = Bytes::make(@cap_core.SALT_LEN, b'\x42')
  let cfg = { ..@cap_core.Config::default(), width: 240, height: 240, }
  let store = @cap_core.MemStore()
  let cap = @cap_core.Captcha(store, salt, config=cfg)
  let app = @srv.Router()
    .route(Put, "/rpc", @core.RpcService(CapTestApi::{ }))
    .layer(@captcha.CaptchaLayer(cap))

  // 1. POST /captcha returns icode-encoded WireChallenge
  let s_get = @srv.MemSink()
  app.handle(Request(Post, "/captcha"), s_get)
  assert_eq(s_get.status(), @base.STATUS_OK)
  assert_eq(s_get.headers().get("cache-control"), Some("no-store"))
  let ch = @captcha.WireChallenge::icode_decode(s_get.body_bytes())
  assert_eq(ch.seed.bytes.length(), 16)
  assert_eq(ch.round_li.length(), 1)

  // 2. Missing answer -> State::Captcha with fresh challenge
  let b_missing = @wire.CallLi([1U], ["cap/clear"], [b""])
  let s_missing = @srv.MemSink()
  app.handle(
    Request(Put, "/rpc", body=@srv.BytesBody(b_missing.icode_encode())),
    s_missing,
  )
  let f_missing = @wire.decode_frames(s_missing.body_bytes())
  assert_eq(f_missing.length(), 1)
  assert_eq(f_missing[0].state, Captcha)
  let ch2 = @captcha.WireChallenge::icode_decode(f_missing[0].payload)
  assert_eq(ch2.seed.bytes.length(), 16)

  // 3. Wrong clicks -> State::Captcha
  let bad_ans : @captcha.ClickAnswer = {
    seed: ch.seed.bytes,
    clicks: [(0, 0), (0, 0), (0, 0)],
  }
  let b_bad = @wire.CallLi([1U], ["cap/clear"], [b""], extra_li=[
    CallExtra(CaptchaAnswer, @icode.encode(bad_ans)),
  ])
  let s_bad = @srv.MemSink()
  app.handle(
    Request(Put, "/rpc", body=@srv.BytesBody(b_bad.icode_encode())),
    s_bad,
  )
  let f_bad = @wire.decode_frames(s_bad.body_bytes())
  assert_eq(f_bad[0].state, Captcha)

  // 4. Valid clicks on ch2 -> State::Ok, replay -> State::Captcha
  let targets = @cap_core.targets(cfg, salt, ch2.seed.bytes, cfg.round_count)
  let pts : Array[(UInt16, UInt16)] = targets.map(t => {
    (
      t.cx.reinterpret_as_uint().to_uint16(),
      t.cy.reinterpret_as_uint().to_uint16(),
    )
  })
  let good_ans : @captcha.ClickAnswer = { seed: ch2.seed.bytes, clicks: pts, }
  let ans_bytes = @icode.encode(good_ans)
  let b_good = @wire.CallLi([1U], ["cap/clear"], [b""], extra_li=[
    CallExtra(CaptchaAnswer, ans_bytes),
  ])
  let s_good = @srv.MemSink()
  app.handle(
    Request(Put, "/rpc", body=@srv.BytesBody(b_good.icode_encode())),
    s_good,
  )
  let f_good = @wire.decode_frames(s_good.body_bytes())
  assert_eq(f_good[0].state, Ok)
  assert_eq((@icode.decode(f_good[0].payload) : String), "cleared")

  let s_replay = @srv.MemSink()
  app.handle(
    Request(Put, "/rpc", body=@srv.BytesBody(b_good.icode_encode())),
    s_replay,
  )
  let f_replay = @wire.decode_frames(s_replay.body_bytes())
  assert_eq(f_replay[0].state, Captcha)
}
