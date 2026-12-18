///|
test "hio/http/cf set_router, set_router_factory, and http_abort registration" {
  let factory_calls : Ref[Int32] = { val: 0, }
  @cf.set_router_factory(() => {
    factory_calls.val += 1
    @srv.Router().get("/factory", (_, sink) => {
      @srv.send_text(sink, @base.STATUS_OK, "from-factory")
    })
  })

  let router = @srv.Router()
    .get("/stream", (_, sink) => {
      let h = @base.Headers()
      h.set("Content-Type", "text/plain")
      sink.send_head(@base.STATUS_OK, h)
      assert_true(sink.write_chunk(b"hello "))
      assert_true(sink.write_chunk(b"cf"))
      sink.finish()
    })
    .post("/err", (req, sink) => {
      let body = req.body.read_all(max_len=4)
      @srv.send_bytes(sink, @base.STATUS_OK, "application/octet-stream", body)
    })
  @cf.set_router(router)

  @exec.run_test(() => {
    // Streaming response through HeadHookSink + MemSink
    let mem_stream = @srv.MemSink()
    let seen_head : Array[Int32] = []
    let hook_sink = @srv.HeadHookSink(mem_stream, (st, hdr) => {
      seen_head.push(st)
      hdr.set("X-CF", "1")
    })
    router.handle(@srv.Request(@base.Get, "/stream"), hook_sink)
    assert_eq(seen_head, [@base.STATUS_OK])
    assert_eq(mem_stream.status(), @base.STATUS_OK)
    assert_eq(mem_stream.headers().get("x-cf"), Some("1"))
    assert_eq(mem_stream.chunks().length(), 2)
    assert_eq(mem_stream.body_text(), "hello cf")
    assert_true(mem_stream.is_finished())

    // BodyTooLarge error path
    let mem_err = @srv.MemSink()
    let mut caught_large = false
    router.handle(
      @srv.Request(@base.Post, "/err", body=@srv.BytesBody(b"12345")),
      mem_err,
    ) catch {
      @srv.HttpError::BodyTooLarge(lim) => {
        assert_eq(lim, 4)
        caught_large = true
      }
      err => raise err
    }
    assert_true(caught_large)

    // Mid-stream abort via MemSink::force_close stops further chunks
    let mem_abort = @srv.MemSink()
    mem_abort.send_head(@base.STATUS_OK, @base.Headers())
    assert_true(mem_abort.write_chunk(b"part1"))
    mem_abort.force_close()
    assert_true(mem_abort.is_closed())
    assert_true(!mem_abort.write_chunk(b"part2"))
    assert_eq(mem_abort.body_bytes(), b"part1")
  })

  // Unknown request IDs in http_abort and EV_HTTP_ABORT remain safe no-ops
  @cf.http_abort(123456)
  @cf_rt.on_event(@cf_rt.EV_HTTP_ABORT, 123456, 0, "")
  assert_eq(factory_calls.val, 0)
}
