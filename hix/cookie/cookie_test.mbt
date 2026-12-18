///|
priv struct CookieTestApi {}

///|
impl @core.RpcHandler for CookieTestApi with fn func_meta(self, uri) {
  ignore(self)
  ignore(uri)
  @core.FuncMeta::default()
}

///|
impl @core.RpcHandler for CookieTestApi with fn call(
  self,
  ctx,
  uri,
  _call_id,
  _arg,
  tx,
) {
  ignore(self)
  match uri {
    "cookie/who" => {
      let dev : @core.Ext[@cookie.DeviceId] = ctx.extract_ext()
      let dev = dev.inner()
      let new_flag = if dev.is_new() { "1" } else { "0" }
      let ren_flag = if dev.is_renewed() { "1" } else { "0" }
      tx.send_ok(dev.to_base64() + ":" + new_flag + ":" + ren_flag)
    }
    "cookie/me" => {
      let uid : @core.Ext[@cookie.Uid] = ctx.extract_ext()
      tx.send_ok(uid.inner().val())
    }
    "cookie/guest" => {
      let g : @core.Ext[@cookie.GuestUid] = ctx.extract_ext()
      tx.send_ok(g.inner().val())
    }
    "cookie/pub_ok" => tx.send_unit_ok()
    _ => tx.send_status(MissFunc)
  }
}

///|
fn extract_device_cookie_parts(
  sink : @srv.MemSink,
) -> (String, String, String, String) raise {
  let set_cookies = sink.headers().get_all("set-cookie")
  assert_eq(set_cookies.length(), 1)
  let sc = set_cookies[0]
  let eq_idx = sc.find("=").unwrap()
  let semi_idx = sc.find(";").unwrap()
  let name = sc[:eq_idx].to_owned()
  let val = sc[eq_idx + 1:semi_idx].to_owned()
  assert_eq(val.length(), 26)
  (name, val[:22].to_owned(), val[22:].to_owned(), sc[semi_idx:].to_owned())
}

///|
fn decode_by_call_id(sink : @srv.MemSink) -> Map[UInt32, @wire.Frame] raise {
  let frames = @wire.decode_frames(sink.body_bytes())
  let by_id : Map[UInt32, @wire.Frame] = Map([])
  for f in frames {
    by_id[f.call_id] = f
  }
  by_id
}

///|
fn rpc_call_req(
  host : String,
  headers : @base.Headers,
  func_ids : Array[UInt32],
) -> @srv.Request {
  let call_ids : Array[UInt32] = []
  let uris : Array[String] = []
  let args : Array[Bytes] = []
  for i in 0..<func_ids.length() {
    call_ids.push((i + 1).reinterpret_as_uint())
    let uri = match func_ids[i] {
      1U => "cookie/who"
      2U => "cookie/me"
      3U => "cookie/guest"
      4U => "cookie/pub_ok"
      _ => "cookie/unknown"
    }
    uris.push(uri)
    args.push(b"")
  }
  Request(
    Put,
    "/rpc",
    host~,
    headers~,
    body=@srv.BytesBody(@wire.CallLi(call_ids, uris, args).icode_encode()),
  )
}

///|
test "cookie name and syntactic domain validation" {
  let ok_name = try {
    ignore(@cookie.CookieI().with_name("sid"))
    true
  } catch {
    _ => false
  }
  assert_true(ok_name)
  for bad_name in ["", "bad name", "a;b", "中文"] {
    let err_res : @cookie.CookieError? = try {
      ignore(@cookie.CookieI().with_name(bad_name))
      None
    } catch {
      e => Some(e)
    }
    assert_eq(err_res, Some(BadName))
  }
  let ok_dom = try {
    ignore(@cookie.CookieDomain::fixed("Shop.Example.NET"))
    true
  } catch {
    _ => false
  }
  assert_true(ok_dom)
  for
    bad_dom in [
      "single", "localhost", "sub.localhost", "bad..name", "127.0.0.1", "example.com.",
      "a.b; Domain=evil.com",
    ] {
    let err_res : @cookie.CookieError? = try {
      ignore(@cookie.CookieDomain::fixed(bad_dom))
      None
    } catch {
      e => Some(e)
    }
    assert_eq(err_res, Some(BadDomain))
  }
}

///|
async fn test_cookie_issue_renew_and_malformed() -> Unit {
  let day_ms = 86_400_000L
  let mut cur_day = 20_000L
  let api : CookieTestApi = CookieTestApi::{ }
  let layer = @cookie.CookieI()
    .with_domain(@cookie.CookieDomain::fixed("a.com"))
    .with_clock(() => cur_day * day_ms)
  let svc = @srv.Router().route(Put, "/rpc", @core.RpcService(api)).layer(layer)

  // 1. Issue once and verify attributes
  let s1 = @srv.MemSink()
  svc.handle(rpc_call_req("api.a.com", Headers(), [1U]), s1)
  let (cname, id, day, attr) = extract_device_cookie_parts(s1)
  assert_eq(cname, "i")
  assert_true(attr.contains("Domain=a.com;"))
  assert_true(attr.contains("Max-Age=34560000"))
  assert_true(attr.contains("Path=/"))
  assert_true(attr.contains("HttpOnly"))
  assert_true(attr.contains("Secure"))
  assert_true(attr.contains("SameSite=Lax"))
  assert_false(attr.contains("Partitioned"))
  let f1 = decode_by_call_id(s1)[1U]
  assert_eq((@icode.decode(f1.payload) : String), id + ":1:0")

  // 2. Reuse plain, RFC 6265 quoted, and malformed duplicate before valid quoted
  cur_day = 20_005L
  let h_plain = @base.Headers()
  h_plain.set("Cookie", "i=" + id + day)
  let h_quoted = @base.Headers()
  h_quoted.set("Cookie", "i=\"" + id + day + "\"")
  let h_dup = @base.Headers()
  h_dup.append("Cookie", "i=AAAA")
  h_dup.append("Cookie", "i=\"" + id + day + "\"")
  for hdr in [h_plain, h_quoted, h_dup] {
    let s_reuse = @srv.MemSink()
    svc.handle(rpc_call_req("api.a.com", hdr, [1U]), s_reuse)
    assert_eq(s_reuse.headers().get_all("set-cookie").length(), 0)
    let f = decode_by_call_id(s_reuse)[1U]
    assert_eq((@icode.decode(f.payload) : String), id + ":0:0")
  }

  // 3. Stale ("AAAA") and implausibly future ("____") issue day both renew while keeping same id & scope
  for bad_day in ["AAAA", "____"] {
    let hdr = @base.Headers()
    hdr.set("Cookie", "i=" + id + bad_day)
    let s_ren = @srv.MemSink()
    svc.handle(rpc_call_req("api.a.com", hdr, [1U]), s_ren)
    let (_, ren_id, new_day, ren_attr) = extract_device_cookie_parts(s_ren)
    assert_eq(ren_id, id)
    assert_true(new_day != bad_day)
    assert_eq(ren_attr, attr)
    let f = decode_by_call_id(s_ren)[1U]
    assert_eq((@icode.decode(f.payload) : String), id + ":0:1")
  }

  // 4. 12-day renewal window expires on day +12 relative to initial day
  cur_day = 20_012L
  let s_exp = @srv.MemSink()
  svc.handle(rpc_call_req("api.a.com", h_plain, [1U]), s_exp)
  let (_, exp_id, _, _) = extract_device_cookie_parts(s_exp)
  assert_eq(exp_id, id)
  let f_exp = decode_by_call_id(s_exp)[1U]
  assert_eq((@icode.decode(f_exp.payload) : String), id + ":0:1")

  // 5. with_renew_sec(0) renews on every request across subdomains keeping same Domain=a.com
  let svc_zero = @srv.Router()
    .route(Put, "/rpc", @core.RpcService(api))
    .layer(
      @cookie.CookieI()
      .with_domain(@cookie.CookieDomain::fixed("a.com"))
      .with_renew_sec(0U)
      .with_clock(() => cur_day * day_ms),
    )
  let s_zero = @srv.MemSink()
  svc_zero.handle(rpc_call_req("xxx.a.com", h_plain, [1U]), s_zero)
  let (_, zero_id, _, zero_attr) = extract_device_cookie_parts(s_zero)
  assert_eq(zero_id, id)
  assert_eq(zero_attr, attr)

  // 6. Malformed ids (short, bad chars, non-ASCII straddling boundary) are discarded and replaced
  let non_ascii_1 = "AAAAAAAAAAAAAAAAAAAAAéAAA"
  let non_ascii_2 = "AAAAAAAAAAAAAAAAAAAAAŁAAA"
  for bad_val in [id, id + "!!!!", non_ascii_1, non_ascii_2] {
    let hdr = @base.Headers()
    hdr.set("Cookie", "i=" + bad_val)
    let s_bad = @srv.MemSink()
    svc.handle(rpc_call_req("api.a.com", hdr, [1U]), s_bad)
    let (_, fresh_id, _, _) = extract_device_cookie_parts(s_bad)
    assert_true(fresh_id != id)
    let f = decode_by_call_id(s_bad)[1U]
    assert_eq((@icode.decode(f.payload) : String), fresh_id + ":1:0")
  }
}

///|
async fn test_cookie_domain_and_forwarded_host() -> Unit {
  let api : CookieTestApi = CookieTestApi::{ }

  // 1. Named cookie
  let named_layer = @cookie.CookieI().with_name("sid")
  let named_svc = @srv.Router()
    .route(Put, "/rpc", @core.RpcService(api))
    .layer(named_layer)
  let s_named = @srv.MemSink()
  named_svc.handle(rpc_call_req("api.a.com", Headers(), [1U]), s_named)
  let (cname, _, _, _) = extract_device_cookie_parts(s_named)
  assert_eq(cname, "sid")

  // 2. Default CookieI is host_only; custom resolver + trusted X-Forwarded-Host works; Origin is never trusted
  let host_only_default_svc = @srv.Router()
    .route(Put, "/rpc", @core.RpcService(api))
    .layer(@cookie.CookieI())
  let h_orig_xfh = @base.Headers()
  h_orig_xfh.set("Origin", "https://ui.example.org")
  h_orig_xfh.set("X-Forwarded-Host", "Api.Example.COM.CN.:8443")
  let s_ho_default = @srv.MemSink()
  host_only_default_svc.handle(
    rpc_call_req("backend.example.net", h_orig_xfh, [1U]),
    s_ho_default,
  )
  assert_false(extract_device_cookie_parts(s_ho_default).3.contains("Domain="))

  let custom_pol = @cookie.CookieDomain::custom(h => {
    if @cookie.is_valid_cookie_domain(h) {
      Some(@cookie.ascii_to_lower(h))
    } else {
      None
    }
  })
  let untrusted_custom_svc = @srv.Router()
    .route(Put, "/rpc", @core.RpcService(api))
    .layer(@cookie.CookieI().with_domain(custom_pol))
  let s_xfh_untrusted = @srv.MemSink()
  untrusted_custom_svc.handle(
    rpc_call_req("backend.example.net", h_orig_xfh, [1U]),
    s_xfh_untrusted,
  )
  assert_true(
    extract_device_cookie_parts(s_xfh_untrusted).3.contains(
      "Domain=backend.example.net;",
    ),
  )

  let default_svc = @srv.Router()
    .route(Put, "/rpc", @core.RpcService(api))
    .layer(
      @cookie.CookieI()
      .with_domain(custom_pol)
      .with_trusted_forwarded_host(true),
    )
  let s_xfh = @srv.MemSink()
  default_svc.handle(
    rpc_call_req("backend.example.net", h_orig_xfh, [1U]),
    s_xfh,
  )
  assert_true(
    extract_device_cookie_parts(s_xfh).3.contains("Domain=api.example.com.cn;"),
  )

  let h_orig_only = @base.Headers()
  h_orig_only.set("Origin", "https://ui.example.org")
  let s_orig = @srv.MemSink()
  default_svc.handle(
    rpc_call_req("backend.example.net", h_orig_only, [1U]),
    s_orig,
  )
  assert_true(
    extract_device_cookie_parts(s_orig).3.contains(
      "Domain=backend.example.net;",
    ),
  )

  let fixed_dom = @cookie.CookieDomain::fixed("Shop.Example.NET")
  let fixed_svc = @srv.Router()
    .route(Put, "/rpc", @core.RpcService(api))
    .layer(@cookie.CookieI().with_domain(fixed_dom))
  let s_fixed = @srv.MemSink()
  fixed_svc.handle(
    rpc_call_req("api.shop.example.net", Headers(), [1U]),
    s_fixed,
  )
  assert_true(
    extract_device_cookie_parts(s_fixed).3.contains("Domain=shop.example.net;"),
  )

  // 3. Ambiguous or invalid X-Forwarded-Host stays host-only
  let h_multi = @base.Headers()
  h_multi.append("X-Forwarded-Host", "api.example.com")
  h_multi.append("X-Forwarded-Host", "other.example.org")
  let invalid_xfh_values = [
    "api.example.com, other.example.org", "api.example.com:65536", "https://api.example.com",
    "127.0.0.1:443", "api.example.com; Domain=other.org",
  ]
  let bad_headers : Array[@base.Headers] = [h_multi]
  for v in invalid_xfh_values {
    let h = @base.Headers()
    h.set("X-Forwarded-Host", v)
    bad_headers.push(h)
  }
  for h in bad_headers {
    let s_bad = @srv.MemSink()
    default_svc.handle(rpc_call_req("backend.example.net", h, [1U]), s_bad)
    assert_false(extract_device_cookie_parts(s_bad).3.contains("Domain="))
  }
}

///|
async fn test_uid_lookup_and_isolation() -> Unit {
  let valid_cookie = "i=AQIDBAUGBwgJCgsMDQ4PEAAAAA"
  let api : CookieTestApi = CookieTestApi::{ }

  // 1. Lazy & batch-deduplicated lookup
  let mut call_seq = 0UL
  let mut seen_host = ""
  let mut seen_bin = b""
  let mut seen_renewed = false
  let mut seen_new = false
  let lazy_layer = @cookie.CookieI::uid((dev, host) => {
    seen_host = host
    seen_bin = dev.to_bytes()
    seen_renewed = dev.is_renewed()
    seen_new = dev.is_new()
    call_seq += 1UL
    call_seq
  }).with_clock(() => 20_000L * 86_400_000L)
  let lazy_svc = @srv.Router()
    .route(Put, "/rpc", @core.RpcService(api))
    .layer(lazy_layer)
  let h_cookie = @base.Headers()
  h_cookie.set("Cookie", valid_cookie)

  // Public call does not trigger lookup
  let s_pub = @srv.MemSink()
  lazy_svc.handle(rpc_call_req("example.com", h_cookie, [4U]), s_pub)
  assert_eq(decode_by_call_id(s_pub)[1U].state, Ok)
  assert_eq(call_seq, 0UL)

  // Me + Guest in one batch call lookup once and share result
  for expected in [1UL, 2UL] {
    let s_batch = @srv.MemSink()
    lazy_svc.handle(rpc_call_req("example.com", h_cookie, [2U, 3U]), s_batch)
    assert_eq(call_seq, expected)
    assert_eq(seen_host, "example.com")
    assert_eq(
      seen_bin, b"\x01\x02\x03\x04\x05\x06\x07\x08\x09\x0a\x0b\x0c\x0d\x0e\x0f\x10",
    )
    assert_true(seen_renewed)
    assert_false(seen_new)
    let m = decode_by_call_id(s_batch)
    assert_eq(m[1U].state, Ok)
    assert_eq((@icode.decode(m[1U].payload) : UInt64), expected)
    assert_eq(m[2U].state, Ok)
    assert_eq((@icode.decode(m[2U].payload) : UInt64), expected)
  }

  // 2. Guest (0) -> GuestUid Ok(0), Uid NeedSignin, lookup errors never swallowed
  let guest_svc = @srv.Router()
    .route(Put, "/rpc", @core.RpcService(api))
    .layer(@cookie.CookieI::uid((_dev, _host) => 0UL))
  let s_guest = @srv.MemSink()
  guest_svc.handle(
    rpc_call_req("example.com", Headers(), [2U, 3U, 4U]),
    s_guest,
  )
  let m_guest = decode_by_call_id(s_guest)
  assert_eq(m_guest[1U].state, NeedSignin)
  assert_eq(m_guest[2U].state, Ok)
  assert_eq((@icode.decode(m_guest[2U].payload) : UInt64), 0UL)
  assert_eq(m_guest[3U].state, Ok)

  let mut head_host = ""
  let mut head_auth : String? = None
  let err_svc = @srv.Router()
    .route(Put, "/rpc", @core.RpcService(api))
    .layer(
      @cookie.CookieI::uid_head((_dev, host, req) => {
        head_host = host
        head_auth = req.headers.get("authorization")
        raise Status(NoPermission, @icode.encode(42U))
      }),
    )
  let h_auth = @base.Headers()
  h_auth.set("Authorization", "test")
  let s_err = @srv.MemSink()
  err_svc.handle(rpc_call_req("example.com", h_auth, [3U]), s_err)
  assert_eq(head_host, "example.com")
  assert_eq(head_auth, Some("test"))
  let f_err = decode_by_call_id(s_err)[1U]
  assert_eq(f_err.state, NoPermission)
  assert_eq((@icode.decode(f_err.payload) : UInt32), 42U)

  // Missing lookup yields Internal
  let no_lookup_svc = @srv.Router()
    .route(Put, "/rpc", @core.RpcService(api))
    .layer(@cookie.CookieI())
  let s_missing = @srv.MemSink()
  no_lookup_svc.handle(
    rpc_call_req("example.com", Headers(), [2U, 3U]),
    s_missing,
  )
  let m_miss = decode_by_call_id(s_missing)
  assert_eq(m_miss[1U].state, Internal)
  assert_eq(m_miss[2U].state, Internal)

  // 3. Lookup uses normalized request_host and never trusts X-Forwarded-Host
  let mut saw_any_new = false
  let host_svc = @srv.Router()
    .route(Put, "/rpc", @core.RpcService(api))
    .layer(
      @cookie.CookieI::uid((dev, host) => {
        if dev.is_new() {
          saw_any_new = true
        }
        match host {
          "a.example.com" => 10UL
          "b.example.com" => 20UL
          "127.0.0.1" | "::1" => 30UL
          _ => 0UL
        }
      }),
    )
  let h_xfh = @base.Headers()
  h_xfh.set("Cookie", valid_cookie)
  h_xfh.set("X-Forwarded-Host", "other.example.com")
  for
    pair in [
      ("A.Example.COM.:8443", 10UL),
      ("b.example.com", 20UL),
      ("127.0.0.1:8080", 30UL),
      ("[::1]:8080", 30UL),
      ("[0:0:0:0:0:0:0:1]", 30UL),
    ] {
    let s_h = @srv.MemSink()
    host_svc.handle(rpc_call_req(pair.0, h_xfh, [2U]), s_h)
    let f = decode_by_call_id(s_h)[1U]
    assert_eq(f.state, Ok)
    assert_eq((@icode.decode(f.payload) : UInt64), pair.1)
  }
  assert_false(saw_any_new)

  // 4. Invalid request host does not reach lookup and yields ArgsInvalid
  let mut reached = false
  let guard_svc = @srv.Router()
    .route(Put, "/rpc", @core.RpcService(api))
    .layer(
      @cookie.CookieI::uid((_dev, _host) => {
        reached = true
        7UL
      }),
    )
  for
    bad_host in [
      "bad..example.com", "example.com:0", "example.com:65536", "[not-an-ip]", "[192.0.2.1::]",
    ] {
    let s_bh = @srv.MemSink()
    guard_svc.handle(rpc_call_req(bad_host, Headers(), [2U]), s_bh)
    assert_false(reached)
    assert_eq(decode_by_call_id(s_bh)[1U].state, ArgsInvalid)
  }

  // 4b. Custom domain resolver ignores X-Forwarded-Host unless with_trusted_forwarded_host(true)
  let h_evil_xfh = @base.Headers()
  h_evil_xfh.set("X-Forwarded-Host", "evil.org")
  let custom_4b = @cookie.CookieDomain::custom(h => {
    if @cookie.is_valid_cookie_domain(h) {
      Some(@cookie.ascii_to_lower(h))
    } else {
      None
    }
  })
  let untrusted_svc = @srv.Router()
    .route(Put, "/rpc", @core.RpcService(api))
    .layer(@cookie.CookieI().with_domain(custom_4b))
  let s_untrusted = @srv.MemSink()
  untrusted_svc.handle(
    rpc_call_req("api.example.com", h_evil_xfh, [4U]),
    s_untrusted,
  )
  let (_n1, _p1, _d1, attrs1) = extract_device_cookie_parts(s_untrusted)
  assert_true(attrs1.contains("Domain=api.example.com"))

  let trusted_svc = @srv.Router()
    .route(Put, "/rpc", @core.RpcService(api))
    .layer(
      @cookie.CookieI().with_domain(custom_4b).with_trusted_forwarded_host(true),
    )
  let s_trusted = @srv.MemSink()
  trusted_svc.handle(
    rpc_call_req("api.example.com", h_evil_xfh, [4U]),
    s_trusted,
  )
  let (_n2, _p2, _d2, attrs2) = extract_device_cookie_parts(s_trusted)
  assert_true(attrs2.contains("Domain=evil.org"))

  // 4c. Malformed first i cookie followed by valid second i cookie uses valid cookie
  let (_cn1, cp1, cd1, _ca1) = extract_device_cookie_parts(s_untrusted)
  let fresh_valid_cookie = "i=" + cp1 + cd1
  let h_dup = @base.Headers()
  h_dup.set("Cookie", "i=bad; " + fresh_valid_cookie)
  let s_dup = @srv.MemSink()
  host_svc.handle(rpc_call_req("a.example.com", h_dup, [1U]), s_dup)
  assert_eq(s_dup.headers().get_all("set-cookie").length(), 0)
  let dup_rep : String = @icode.decode(decode_by_call_id(s_dup)[1U].payload)
  assert_eq(dup_rep, cp1 + ":0:0")

  // 5. Inner CookieI without lookup never inherits outer CookieI's lookup
  let inner_svc = @srv.Router()
    .route(Put, "/rpc", @core.RpcService(api))
    .layer(@cookie.CookieI().with_name("inner"))
    .layer(@cookie.CookieI::uid((_dev, _host) => 7UL))
  let s_inner = @srv.MemSink()
  inner_svc.handle(rpc_call_req("example.com", h_cookie, [2U]), s_inner)
  assert_eq(decode_by_call_id(s_inner)[1U].state, Internal)

  // 6. Without CookieI middleware, extract_device yields a fresh DeviceId instead of failing
  let no_mw_svc = @srv.Router().route(Put, "/rpc", @core.RpcService(api))
  let s_nomw = @srv.MemSink()
  no_mw_svc.handle(rpc_call_req("example.com", h_cookie, [1U]), s_nomw)
  assert_eq(s_nomw.headers().get_all("set-cookie").length(), 0)
  let rep : String = @icode.decode(decode_by_call_id(s_nomw)[1U].payload)
  assert_true(rep.has_suffix(":1:0"))
}
