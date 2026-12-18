///|
async fn dispatch_mem(
  svc : &@srv.Service,
  meth : @base.Method,
  path : String,
) -> @srv.MemSink {
  let req = @srv.Request(meth, path)
  let sink = @srv.MemSink()
  svc.handle(req, sink)
  sink
}

///|
async fn test_router_matching() -> Unit {
  let app = @srv.Router()
    .get("/health", (_, sink) => @srv.send_text(sink, @base.STATUS_OK, "ok"))
    .post("/echo", (req, sink) => {
      let body = req.body.read_all(max_len=1024)
      @srv.send_bytes(sink, @base.STATUS_OK, "application/octet-stream", body)
    })
    .prefix(
      "/static/",
      @srv.FnService((req, sink) => {
        @srv.send_text(sink, @base.STATUS_OK, "asset:" + req.path)
      }),
    )

  let sink = dispatch_mem(app, Get, "/health")
  assert_eq(sink.status(), @base.STATUS_OK)
  assert_eq(sink.body_text(), "ok")
  assert_true(sink.is_finished())

  let sink405 = dispatch_mem(app, Put, "/health")
  assert_eq(sink405.status(), @base.STATUS_METHOD_NOT_ALLOWED)
  assert_eq(sink405.headers().get("allow"), Some("GET"))

  let sink404 = dispatch_mem(app, Get, "/missing")
  assert_eq(sink404.status(), @base.STATUS_NOT_FOUND)

  let sink_pre = dispatch_mem(app, Get, "/static/app.js")
  assert_eq(sink_pre.status(), @base.STATUS_OK)
  assert_eq(sink_pre.body_text(), "asset:/static/app.js")

  let req_echo = @srv.Request(Post, "/echo", body=@srv.BytesBody(b"hello"))
  let sink_echo = @srv.MemSink()
  app.handle(req_echo, sink_echo)
  assert_eq(sink_echo.body_bytes(), b"hello")
}

///|
async fn test_router_layer_order() -> Unit {
  let trace : Array[String] = []
  let mk_layer = (name : String) => {
    @srv.FnLayer(next => {
      @srv.FnService((req, sink) => {
        trace.push(name + ":in")
        next.handle(req, sink)
        trace.push(name + ":out")
      })
    })
  }
  let sub = @srv.Router()
    .put("/rpc", (_, sink) => {
      trace.push("rpc")
      @srv.send_text(sink, @base.STATUS_OK, "rpc")
    })
    .layer(mk_layer("inner"))
  let app = @srv.Router()
    .get("/plain", (_, sink) => {
      trace.push("plain")
      @srv.send_text(sink, @base.STATUS_OK, "plain")
    })
    .merge(sub)
    .layer(mk_layer("outer1"))
    .layer(mk_layer("outer2"))

  let _ = dispatch_mem(app, Put, "/rpc")
  assert_eq(trace, [
    "outer2:in", "outer1:in", "inner:in", "rpc", "inner:out", "outer1:out", "outer2:out",
  ])
  trace.clear()
  let _ = dispatch_mem(app, Get, "/plain")
  assert_eq(trace, [
    "outer2:in", "outer1:in", "plain", "outer1:out", "outer2:out",
  ])
}

///|
async fn test_memsink_force_close() -> Unit {
  let sink = @srv.MemSink()
  sink.send_head(@base.STATUS_OK, @base.Headers())
  assert_true(sink.write_chunk(b"a"))
  sink.force_close()
  assert_true(sink.is_closed())
  assert_true(!sink.write_chunk(b"b"))
}

///|
async fn test_router_merge_overlap_405_and_shared_headers() -> Unit {
  let sub = @srv.Router()
    .get("/items", (_, sink) => @srv.send_text(sink, @base.STATUS_OK, "get"))
    .prefix(
      "/api/",
      @srv.FnService((_, sink) => @srv.send_text(sink, @base.STATUS_OK, "pre")),
    )
  let app = @srv.Router()
    .post("/items", (_, sink) => @srv.send_text(sink, @base.STATUS_OK, "post"))
    .get("/api/x", (_, sink) => @srv.send_text(sink, @base.STATUS_OK, "exact"))
    .merge(sub)

  // Overlapping path combines Allow methods from parent + merged child
  let s405 = dispatch_mem(app, Delete, "/items")
  assert_eq(s405.status(), @base.STATUS_METHOD_NOT_ALLOWED)
  let allow = s405.headers().get("allow").unwrap_or("")
  assert_true(allow.contains("POST") && allow.contains("GET"))

  // Parent exact route shadows child prefix on 405
  let s_api_405 = dispatch_mem(app, Post, "/api/x")
  assert_eq(s_api_405.status(), @base.STATUS_METHOD_NOT_ALLOWED)
  assert_eq(s_api_405.headers().get("allow"), Some("GET"))

  // Shared caller Headers must not be mutated by send_text
  let shared = @base.Headers()
  shared.set("X-Static", "1")
  let sink_a = @srv.MemSink()
  @srv.send_text(sink_a, @base.STATUS_OK, "hello", headers=shared)
  assert_eq(shared.length(), 1)

  // HeadHookSink calls on_head at most once and fires 204 on implicit finish()
  let seen : Array[Int32] = []
  let inner1 = @srv.MemSink()
  let hook1 = @srv.HeadHookSink(inner1, (st, hdr) => {
    seen.push(st)
    hdr.set("X-Hook", "1")
  })
  hook1.send_head(@base.STATUS_OK, @base.Headers())
  hook1.send_head(@base.STATUS_OK, @base.Headers())
  assert_eq(seen, [@base.STATUS_OK])

  let inner2 = @srv.MemSink()
  let hook2 = @srv.HeadHookSink(inner2, (st, hdr) => {
    seen.push(st)
    hdr.set("X-Implicit", "yes")
  })
  hook2.finish()
  assert_eq(seen, [@base.STATUS_OK, @base.STATUS_NO_CONTENT])
  assert_eq(inner2.status(), @base.STATUS_NO_CONTENT)
  assert_eq(inner2.headers().get("x-implicit"), Some("yes"))
}

///|
test "srv runs under @exec.run_with_driver across all targets" {
  let drv = @mock.MockDriver::new()
  let app = @srv.Router().get("/sleep", (_, sink) => {
    @exec.sleep(5)
    @srv.send_json(sink, @base.STATUS_OK, "{\"ok\":true}")
  })
  @exec.run_with_driver(drv as &@trait.IoDriver, () => {
    let sink = dispatch_mem(app, Get, "/sleep")
    assert_eq(sink.status(), @base.STATUS_OK)
    assert_eq(sink.body_text(), "{\"ok\":true}")
  })
}
