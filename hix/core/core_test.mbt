///|
priv struct TestHandler {
  ext_key : @core.ExtKey[String]
  mut loader_calls : Int32
  mut head_seen_by_writer_set : Bool
  mut stream_sent : Int32
}

///|
impl @core.RpcHandler for TestHandler with fn func_meta(self, uri) {
  ignore(self)
  match uri {
    "test/fast" =>
      { is_stream: false, writes_head: false, needs_captcha: false, }
    "test/slow_head" =>
      { is_stream: false, writes_head: true, needs_captcha: false, }
    "test/stream" =>
      { is_stream: true, writes_head: false, needs_captcha: false, }
    "test/cached" =>
      { is_stream: false, writes_head: false, needs_captcha: false, }
    "test/raw_stream" =>
      { is_stream: true, writes_head: false, needs_captcha: false, }
    "test/cap" => { is_stream: false, writes_head: false, needs_captcha: true, }
    _ => @core.FuncMeta::default()
  }
}

///|
impl @core.RpcHandler for TestHandler with fn call(
  self,
  ctx,
  uri,
  _call_id,
  arg,
  tx,
) {
  match uri {
    "test/fast" => {
      let s : String = @icode.decode(arg)
      tx.send_ok("fast:" + s)
    }
    "test/slow_head" => {
      @exec.sleep(20)
      @core.SetCookie(ctx).set_max("sid", "tok123")
      @core.SetHeader(ctx).set("X-Head", "1")
      self.head_seen_by_writer_set = true
      tx.send_ok("head_ok")
    }
    "test/stream" => {
      let stx : @core.StreamTx[Int32] = StreamTx(tx)
      for i in 0..<10 {
        if !stx.send(i) {
          break
        }
        self.stream_sent += 1
        @exec.sleep(5)
      }
      tx.send_status(StreamEnd)
    }
    "test/cached" => {
      let v1 = ctx.extract(self.ext_key, _ => {
        self.loader_calls += 1
        @exec.sleep(10)
        "shared:" + ctx.real_ip()
      })
      let v2 = ctx.extract(self.ext_key, _ => {
        self.loader_calls += 1
        "unexpected"
      })
      let ip_ext : @core.Ext[@core.ClientIp] = ctx.extract_ext()
      assert_eq(v1, v2)
      assert_eq(ip_ext.inner().to_string(), ctx.real_ip())
      tx.send_ok(v1)
    }
    "test/raw_stream" => {
      assert_true(!tx.send_raw_frame(StreamItem, b"bad"))
      let stx : @core.StreamTx[Bytes] = StreamTx(tx)
      assert_true(stx.send_raw(b"raw-1"))
      assert_true(stx.send_raw(b"raw-2"))
      tx.send_status(StreamEnd)
    }
    "test/cap" => tx.send_ok("cap_ok")
    _ => tx.send_status(MissFunc)
  }
}

///|
async fn test_batch_barrier_and_cache() -> Unit {
  let h : TestHandler = {
    ext_key: ExtKey(),
    loader_calls: 0,
    head_seen_by_writer_set: false,
    stream_sent: 0,
  }
  let svc = @core.RpcService(h)
  let batch = @wire.CallLi(
    [1U, 2U, 3U, 4U],
    ["test/fast", "test/slow_head", "test/cached", "test/cached"],
    [@icode.encode("hi"), b"", b"", b""],
  )
  let req = @srv.Request(
    Put,
    "/",
    peer_ip="1.2.3.4",
    body=@srv.BytesBody(batch.icode_encode()),
  )
  let sink = @srv.MemSink()
  svc.handle(req, sink)

  assert_eq(sink.status(), @base.STATUS_OK)
  assert_true(h.head_seen_by_writer_set)
  assert_eq(sink.headers().get("x-head"), Some("1"))
  assert_true(sink.headers().get_all("set-cookie")[0].has_prefix("sid=tok123;"))
  // Concurrent calls 3 and 4 shared one loader invocation!
  assert_eq(h.loader_calls, 1)

  let frames = @wire.decode_frames(sink.body_bytes())
  assert_eq(frames.length(), 4)
  // Call 1 finished before call 2 (write-head sleep)
  assert_eq(frames[0].call_id, 1U)
  assert_eq((@icode.decode(frames[0].payload) : String), "fast:hi")
  assert_eq(frames[3].call_id, 2U)
  assert_eq((@icode.decode(frames[3].payload) : String), "head_ok")

  // Captcha endpoint cannot be combined into a multi-call batch -> ArgsInvalid
  let bad_cap_batch = @wire.CallLi([1U, 2U], ["test/cap", "test/fast"], [
    b"",
    @icode.encode("x"),
  ])
  let cap_sink = @srv.MemSink()
  svc.handle(
    @srv.Request(Put, "/", body=@srv.BytesBody(bad_cap_batch.icode_encode())),
    cap_sink,
  )
  let cap_frames = @wire.decode_frames(cap_sink.body_bytes())
  assert_eq(cap_frames.length(), 1)
  assert_eq(cap_frames[0].call_id, 0U)
  assert_eq(cap_frames[0].state, ArgsInvalid)

  // Router mount serves both PUT / and PUT /<uri>, and rejects GET /<uri> with 404
  let router = svc.mount(
    @srv.Router().get("/health", (_, s) => {
      @srv.send_bytes(s, @base.STATUS_OK, "text/plain", b"ok")
    }),
  )
  let s_get_health = @srv.MemSink()
  router.handle(@srv.Request(Get, "/health"), s_get_health)
  assert_eq(s_get_health.status(), @base.STATUS_OK)
  let s_get_miss = @srv.MemSink()
  router.handle(@srv.Request(Get, "/test/fast"), s_get_miss)
  assert_eq(s_get_miss.status(), @base.STATUS_NOT_FOUND)
  let s_put_uri = @srv.MemSink()
  router.handle(
    @srv.Request(
      Put,
      "/test/fast",
      body=@srv.BytesBody(
        @wire.CallLi([1U], ["test/fast"], [@icode.encode("yo")]).icode_encode(),
      ),
    ),
    s_put_uri,
  )
  assert_eq(s_put_uri.status(), @base.STATUS_OK)
  let f_put_uri = @wire.decode_frames(s_put_uri.body_bytes())
  assert_eq((@icode.decode(f_put_uri[0].payload) : String), "fast:yo")
}

///|
async fn test_stream_and_abort() -> Unit {
  let h : TestHandler = {
    ext_key: ExtKey(),
    loader_calls: 0,
    head_seen_by_writer_set: false,
    stream_sent: 0,
  }
  let svc = @core.RpcService(h)
  let batch = @wire.CallLi([10U], ["test/stream"], [b""])
  let req = @srv.Request(
    Put,
    "/test/stream",
    body=@srv.BytesBody(batch.icode_encode()),
  )
  let sink = @srv.MemSink()
  let _ = @exec.join2(() => svc.handle(req, sink), () => {
    @exec.sleep(15)
    sink.force_close()
  })
  assert_true(h.stream_sent > 0 && h.stream_sent < 10)
}

///|
priv struct RetryExtHandler {
  ext_key : @core.ExtKey[String]
  mut calls : Int32
  mut silent_cancelled : Bool
}

///|
impl @core.RpcHandler for RetryExtHandler with fn func_meta(self, uri) {
  ignore(self)
  match uri {
    "r/timed_out_loader" =>
      { is_stream: false, writes_head: false, needs_captcha: false, }
    "r/patient_stream" =>
      { is_stream: true, writes_head: false, needs_captcha: false, }
    "r/bad_stream_item" =>
      { is_stream: false, writes_head: false, needs_captcha: false, }
    "r/lingering_stream" =>
      { is_stream: true, writes_head: false, needs_captcha: false, }
    _ => @core.FuncMeta::default()
  }
}

///|
impl @core.RpcHandler for RetryExtHandler with fn call(
  self,
  ctx,
  uri,
  _call_id,
  _arg,
  tx,
) {
  match uri {
    "r/timed_out_loader" => {
      let v = ctx.extract(self.ext_key, _ => {
        self.calls += 1
        @exec.sleep(15)
        "ok:" + self.calls.to_string()
      })
      tx.send_ok(v)
    }
    "r/patient_stream" => {
      let v = ctx.extract(self.ext_key, _ => {
        self.calls += 1
        @exec.sleep(15)
        "ok:" + self.calls.to_string()
      })
      tx.send_ok(v)
    }
    "r/bad_stream_item" => {
      // Unary call trying to push StreamItem directly must be rejected cleanly
      let rejected = !tx.send_raw_frame(StreamItem, b"x")
      tx.send_ok(rejected)
    }
    "r/lingering_stream" => {
      let stx : @core.StreamTx[Int32] = StreamTx(tx)
      let _ = stx.send(1)
      defer (if @exec.is_being_cancelled() { self.silent_cancelled = true })
      // Sleep without checking is_closed; writer abort must cancel this task
      for _ in 0..<50 {
        @exec.sleep(20)
      }
      tx.send_status(StreamEnd)
    }
    _ => tx.send_status(MissFunc)
  }
}

///|
async fn test_extract_retry_and_writer_cancel() -> Unit {
  let cfg : @core.RpcConfig = {
    ..@core.RpcConfig::default(),
    call_timeout_ms: 5,
    stream_timeout_ms: 200,
  }
  assert_eq({ ..cfg, max_body_len: 0x7FFF_FFFF, }.max_raw_len(), 0x7FFF_FFFF)

  let h : RetryExtHandler = {
    ext_key: ExtKey(),
    calls: 0,
    silent_cancelled: false,
  }
  let svc = @core.RpcService(h, cfg~)
  let batch = @wire.CallLi(
    [1U, 2U, 3U],
    ["r/timed_out_loader", "r/patient_stream", "r/bad_stream_item"],
    [b"", b"", b""],
  )
  let req = @srv.Request(Put, "/", body=@srv.BytesBody(batch.icode_encode()))
  let sink = @srv.MemSink()
  svc.handle(req, sink)
  assert_eq(h.calls, 2)
  let frames = @wire.decode_frames(sink.body_bytes())
  let by_id : Map[UInt32, @wire.Frame] = Map([])
  for f in frames {
    by_id[f.call_id] = f
  }
  assert_eq(by_id[1U].state, Timeout)
  assert_eq(by_id[2U].state, Ok)
  assert_eq((@icode.decode(by_id[2U].payload) : String), "ok:2")
  assert_eq(by_id[3U].state, Ok)
  assert_eq((@icode.decode(by_id[3U].payload) : Bool), true)

  // Streaming batch where writer aborts early cancels lingering call task
  let h2 : RetryExtHandler = {
    ext_key: ExtKey(),
    calls: 0,
    silent_cancelled: false,
  }
  let svc2 = @core.RpcService(h2, cfg={
    ..@core.RpcConfig::default(),
    stream_timeout_ms: 1000,
  })
  // Use batch of [4U (unary-mode) + Stream?]: func 4 is non-stream -> call stream func 2U alongside 4U
  // Wait: func 2U has is_stream=true so streaming batch path is entered; func 4U runs in call_tasks!
  let b2 = @wire.CallLi(
    [10U, 11U],
    ["r/patient_stream", "r/lingering_stream"],
    [b"", b""],
  )
  let req2 = @srv.Request(Put, "/", body=@srv.BytesBody(b2.icode_encode()))
  let sink2 = @srv.MemSink()
  let _ = @exec.join2(() => svc2.handle(req2, sink2), () => {
    @exec.sleep(10)
    sink2.force_close()
  })
  assert_true(h2.silent_cancelled)

  // Single-call batch must also cache repeated extractors
  let h_single : TestHandler = {
    ext_key: ExtKey(),
    loader_calls: 0,
    head_seen_by_writer_set: false,
    stream_sent: 0,
  }
  let svc_single = @core.RpcService(h_single)
  let b_single = @wire.CallLi([1U], ["test/cached"], [b""])
  let s_single = @srv.MemSink()
  svc_single.handle(
    Request(
      Put,
      "/test/cached",
      peer_ip="9.9.9.9",
      body=@srv.BytesBody(b_single.icode_encode()),
    ),
    s_single,
  )
  assert_eq(h_single.loader_calls, 1)
  let f_single = @wire.decode_frames(s_single.body_bytes())
  assert_eq((@icode.decode(f_single[0].payload) : String), "shared:9.9.9.9")

  // Standalone StreamTx::send_raw in DirectStream and Queued batch-stream modes
  let h_raw : TestHandler = {
    ext_key: ExtKey(),
    loader_calls: 0,
    head_seen_by_writer_set: false,
    stream_sent: 0,
  }
  let svc_raw = @core.RpcService(h_raw)
  let s_dir = @srv.MemSink()
  svc_raw.handle(
    Request(
      Put,
      "/test/raw_stream",
      body=@srv.BytesBody(
        @wire.CallLi([7U], ["test/raw_stream"], [b""]).icode_encode(),
      ),
    ),
    s_dir,
  )
  let f_dir = @wire.decode_frames(s_dir.body_bytes())
  assert_eq(f_dir.length(), 3)
  assert_eq(f_dir[0].state, StreamItem)
  assert_eq(f_dir[0].payload, b"raw-1")
  assert_eq(f_dir[1].payload, b"raw-2")
  assert_eq(f_dir[2].state, StreamEnd)

  let s_queued = @srv.MemSink()
  svc_raw.handle(
    Request(
      Put,
      "/",
      body=@srv.BytesBody(
        @wire.CallLi([1U, 2U], ["test/raw_stream", "test/fast"], [
          b"",
          @icode.encode("ok"),
        ]).icode_encode(),
      ),
    ),
    s_queued,
  )
  let f_queued = @wire.decode_frames(s_queued.body_bytes())
  let mut got_raw = 0
  let mut got_ok = false
  for f in f_queued {
    if f.call_id == 1U && f.state == StreamItem {
      got_raw += 1
    } else if f.call_id == 2U && f.state == Ok {
      got_ok = true
    }
  }
  assert_eq(got_raw, 2)
  assert_true(got_ok)
}
