///|
test "parse_headers_wire and headers_to_wire roundtrip and CTL sanitization" {
  let h = parse_headers_wire(
    "Content-Type\u0000text/plain\nCookie\u0000i=1\nCookie\u0000j=2\n",
  )
  assert_eq(h.get("content-type"), Some("text/plain"))
  assert_eq(h.get_all("cookie"), ["i=1", "j=2"])
  let out = @base.Headers()
  out.append("Set-Cookie", "a=1; Path=/")
  out.append("Set-Cookie", "b=2\r\n; Path=/")
  let wire = headers_to_wire(out)
  assert_eq(wire, "Set-Cookie\u0000a=1; Path=/\nSet-Cookie\u0000b=2; Path=/\n")
}

///|
fn make_mock_out(events : Array[String]) -> CfOut {
  {
    send_head: (id, st, hdr) => events.push("head:\{id}:\{st}:\{hdr}"),
    send_chunk: (id, chunk) => events.push("chunk:\{id}:\{chunk.length()}"),
    send_end: id => events.push("end:\{id}"),
    send_full: (id, st, hdr, body) => {
      events.push("full:\{id}:\{st}:\{body.length()}:\{hdr}")
    },
    send_err: (id, msg) => events.push("err:\{id}:\{msg}"),
  }
}

///|
test "CfRespSink head suppression, TE guard, empty finish, and error propagation" {
  let events : Array[String] = []
  let out = make_mock_out(events)
  @exec.run_test(() => {
    // 1. HEAD send_full suppresses body
    let head_sink : CfRespSink = {
      req_id: 1,
      is_head: true,
      out,
      head_sent: false,
      finished: false,
      aborted: false,
      cancel_fn: () => (),
    }
    @srv.send_bytes(head_sink, @base.STATUS_OK, "text/plain", b"hello")
    assert_true(events[0].has_prefix("full:1:200:0:"))
    assert_true(events[0].contains("Content-Length\u00005\n"))

    // 2. Empty finish emits single http_send_full(204) without http_end
    events.clear()
    let empty_sink : CfRespSink = {
      req_id: 2,
      is_head: false,
      out,
      head_sent: false,
      finished: false,
      aborted: false,
      cancel_fn: () => (),
    }
    @srv.RespSink::finish(empty_sink)
    assert_eq(events, ["full:2:204:0:"])

    // 3. TE header prevents auto Content-Length
    events.clear()
    let te_sink : CfRespSink = {
      req_id: 3,
      is_head: false,
      out,
      head_sent: false,
      finished: false,
      aborted: false,
      cancel_fn: () => (),
    }
    let h_te = @base.Headers()
    h_te.set("Transfer-Encoding", "chunked")
    @srv.RespSink::send_full(te_sink, @base.STATUS_OK, h_te, b"hi")
    assert_false(events[0].contains("Content-Length"))

    // 4. Pre-head BodyTooLarge -> 413, BadRequest -> 400
    events.clear()
    let s4 : CfRespSink = {
      req_id: 4,
      is_head: false,
      out,
      head_sent: false,
      finished: false,
      aborted: false,
      cancel_fn: () => (),
    }
    handle_cf_request(
      @srv.FnService((_, _) => raise @srv.HttpError::BodyTooLarge(10)),
      @srv.Request(@base.Post, "/"),
      s4,
    )
    assert_true(events[0].has_prefix("full:4:413:0:"))

    let s5 : CfRespSink = {
      req_id: 5,
      is_head: false,
      out,
      head_sent: false,
      finished: false,
      aborted: false,
      cancel_fn: () => (),
    }
    handle_cf_request(
      @srv.FnService((_, _) => raise @srv.HttpError::BadRequest("bad")),
      @srv.Request(@base.Post, "/"),
      s5,
    )
    assert_true(events[1].has_prefix("full:5:400:0:"))

    // 5. Post-head BodyTooLarge propagates out instead of silent finish
    let s6 : CfRespSink = {
      req_id: 6,
      is_head: false,
      out,
      head_sent: false,
      finished: false,
      aborted: false,
      cancel_fn: () => (),
    }
    let mut propagated = false
    handle_cf_request(
      @srv.FnService((_, sink) => {
        sink.send_head(@base.STATUS_OK, @base.Headers())
        raise @srv.HttpError::BodyTooLarge(10)
      }),
      @srv.Request(@base.Post, "/"),
      s6,
    ) catch {
      @srv.HttpError::BodyTooLarge(_) => propagated = true
      _ => ()
    }
    assert_true(propagated)

    // 6. set_router registers EV_HTTP_ABORT hook and cancels active sink
    let mut abort_cancelled = false
    let s7 : CfRespSink = {
      req_id: 77,
      is_head: false,
      out,
      head_sent: false,
      finished: false,
      aborted: false,
      cancel_fn: () => abort_cancelled = true,
    }
    set_router(@srv.Router())
    active_reqs[77] = s7
    @cf_rt.on_event(@cf_rt.EV_HTTP_ABORT, 77, 0, "")
    assert_true(s7.aborted)
    assert_true(abort_cancelled)
    assert_true(active_reqs.get(77) is None)
  })
}

///|
test "Cloudflare forwarded early data never reaches the application" {
  @exec.run_test(() => {
    let events : Array[String] = []
    let sink : CfRespSink = {
      req_id: 7,
      is_head: false,
      out: make_mock_out(events),
      head_sent: false,
      finished: false,
      aborted: false,
      cancel_fn: () => (),
    }
    let app = @srv.Router().post("/", (_, sink) => @srv.send_empty(sink, 200))
    let req = @srv.Request(
      @base.Method::parse("POST"),
      "/",
      headers=parse_headers_wire("Early-Data\u00001\n"),
    )
    handle_cf_request(app, req, sink)
    assert_eq(events, ["full:7:425:0:Content-Length\u00000\n"])
  })
}
