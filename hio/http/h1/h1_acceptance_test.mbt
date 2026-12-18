///|
async fn h1_acc_read_all(t : &@trait.Transport) -> Bytes {
  let out : Array[Byte] = []
  for ;; {
    match t.read() {
      Some(chunk) =>
        for b in chunk {
          out.push(b)
        }
      None => break
    }
  }
  Bytes::from_array(out[:])
}

///|
async fn run_h1_acceptance_suite() -> Unit {
  // 1) Keep-alive pipelined requests + chunked request/response + env + on_req_start/end
  let mut req_starts = 0
  let mut req_ends = 0
  let app = @srv.Router()
    .get("/env", (req, sink) => {
      let tag = req.env_get("APP_TAG").unwrap_or("none")
      @srv.send_text(sink, @base.STATUS_OK, "tag=" + tag)
    })
    .post("/chunk", (req, sink) => {
      let body = req.body.read_all(max_len=1024)
      let h = @base.Headers()
      h.set("Content-Type", "text/plain")
      sink.send_head(@base.STATUS_OK, h)
      let _ = sink.write_chunk(b"[")
      let _ = sink.write_chunk(body)
      let _ = sink.write_chunk(b"]")
      sink.finish()
    })
    .post("/upload", (req, sink) => {
      let body = req.body.read_all(max_len=1024)
      @srv.send_bytes(sink, @base.STATUS_OK, "text/plain", body)
    })
    .post("/reject", (_req, sink) => {
      @srv.send_text(sink, @base.STATUS_FORBIDDEN, "blocked")
    })

  let (c1, s1) = @net.mock_pipe()
  let (_, raw1) = @exec.join2(
    () => {
      @h1.serve_conn(
        s1,
        "127.0.0.1",
        app,
        env=k => if k == "APP_TAG" { Some("h1-acc") } else { None },
        on_req_start=() => req_starts += 1,
        on_req_end=() => req_ends += 1,
      )
    },
    () => {
      c1.write(
        b"GET /env HTTP/1.1\r\nHost: localhost\r\n\r\n" +
        b"POST /chunk HTTP/1.1\r\nHost: localhost\r\nTransfer-Encoding: chunked\r\n\r\n5\r\nhello\r\n6\r\n world\r\n0\r\nX-Trailer: 1\r\n\r\n" +
        b"GET /env HTTP/1.1\r\nHost: localhost\r\nConnection: close\r\n\r\n",
      )
      let raw = h1_acc_read_all(c1)
      c1.close()
      raw
    },
  )
  assert_eq(req_starts, 3)
  assert_eq(req_ends, 3)
  let txt1 = @utf8.decode(raw1)
  assert_true(txt1.contains("tag=h1-acc"))
  assert_true(txt1.contains("Transfer-Encoding: chunked\r\n"))
  assert_true(txt1.contains("1\r\n[\r\n"))
  assert_true(txt1.contains("b\r\nhello world\r\n"))
  assert_true(txt1.contains("1\r\n]\r\n0\r\n\r\n"))

  // 2) Expect: 100-continue (accepted vs early-rejected)
  let (c_exp, s_exp) = @net.mock_pipe()
  let (_, resp_exp) = @exec.join2(
    () => @h1.serve_conn(s_exp, "127.0.0.1", app),
    () => {
      c_exp.write(
        b"POST /upload HTTP/1.1\r\nHost: localhost\r\nExpect: 100-continue\r\nContent-Length: 4\r\n\r\n",
      )
      assert_eq(
        @utf8.decode(c_exp.read().unwrap()),
        "HTTP/1.1 100 Continue\r\n\r\n",
      )
      c_exp.write(b"data")
      let r = h1_acc_read_all(c_exp)
      c_exp.close()
      r
    },
  )
  assert_true(@utf8.decode(resp_exp).contains("HTTP/1.1 200 OK\r\n"))
  assert_true(@utf8.decode(resp_exp).contains("data"))

  let (c_rej, s_rej) = @net.mock_pipe()
  let (_, resp_rej) = @exec.join2(
    () => @h1.serve_conn(s_rej, "127.0.0.1", app),
    () => {
      c_rej.write(
        b"POST /reject HTTP/1.1\r\nHost: localhost\r\nExpect: 100-continue\r\nContent-Length: 4\r\nConnection: close\r\n\r\n",
      )
      let r = h1_acc_read_all(c_rej)
      c_rej.close()
      r
    },
  )
  let txt_rej = @utf8.decode(resp_rej)
  assert_true(!txt_rej.contains("100 Continue"))
  assert_true(txt_rej.contains("HTTP/1.1 403 Forbidden\r\n"))

  // 3) Content-Length mismatch / smuggling rejection -> 400 Bad Request
  let smuggling_cases : Array[Bytes] = [
    b"POST /upload HTTP/1.1\r\nHost: a\r\nContent-Length: 4\r\nContent-Length: 5\r\n\r\n",
    b"POST /upload HTTP/1.1\r\nHost: a\r\nContent-Length: 4\r\nTransfer-Encoding: chunked\r\n\r\n",
    b"POST /upload HTTP/1.1\r\nHost: a\r\nContent-Length: +4\r\n\r\n", b"GET /env HTTP/1.1\r\nHost: a\r\nHost: b\r\n\r\n",
    b"GET /env HTTP/1.1\r\n\r\n",
  ]
  for raw_bad in smuggling_cases {
    let (cb, sb) = @net.mock_pipe()
    let (_, resp_bad) = @exec.join2(
      () => @h1.serve_conn(sb, "127.0.0.1", app),
      () => {
        cb.write(raw_bad)
        let r = h1_acc_read_all(cb)
        cb.close()
        r
      },
    )
    assert_true(@utf8.decode(resp_bad).contains("HTTP/1.1 400 Bad Request\r\n"))
  }

  // 4) Oversized head (max_head_len -> 400), header count (max_header_cnt -> 400), body (max_body_len -> 413)
  let cfg_tight : @h1.H1Config = {
    ..@h1.H1Config::default(),
    max_head_len: 64,
    max_header_cnt: 2,
    max_body_len: 8,
  }
  let (c_head, s_head) = @net.mock_pipe()
  let (_, resp_head) = @exec.join2(
    () => @h1.serve_conn(s_head, "127.0.0.1", app, cfg=cfg_tight),
    () => {
      c_head.write(
        b"GET /env HTTP/1.1\r\nHost: localhost\r\nX-Very-Long-Header: 0123456789abcdef0123456789abcdef\r\n\r\n",
      )
      let r = h1_acc_read_all(c_head)
      c_head.close()
      r
    },
  )
  assert_true(@utf8.decode(resp_head).contains("HTTP/1.1 400 Bad Request\r\n"))

  let (c_hcnt, s_hcnt) = @net.mock_pipe()
  let (_, resp_hcnt) = @exec.join2(
    () => @h1.serve_conn(s_hcnt, "127.0.0.1", app, cfg=cfg_tight),
    () => {
      c_hcnt.write(b"GET / HTTP/1.1\r\nHost: a\r\nX-1: 1\r\nX-2: 2\r\n\r\n")
      let r = h1_acc_read_all(c_hcnt)
      c_hcnt.close()
      r
    },
  )
  assert_true(@utf8.decode(resp_hcnt).contains("HTTP/1.1 400 Bad Request\r\n"))

  let (c_body, s_body) = @net.mock_pipe()
  let (_, resp_body) = @exec.join2(
    () => @h1.serve_conn(s_body, "127.0.0.1", app, cfg=cfg_tight),
    () => {
      c_body.write(
        b"POST /upload HTTP/1.1\r\nHost: a\r\nContent-Length: 9\r\n\r\n123456789",
      )
      let r = h1_acc_read_all(c_body)
      c_body.close()
      r
    },
  )
  assert_true(@utf8.decode(resp_body).contains("HTTP/1.1 413 "))

  // 5) is_draining graceful connection close after current request (and pipelined next request ignored)
  let mut draining = false
  let drain_app = @srv.Router()
    .get("/first", (_, sink) => {
      draining = true
      @srv.send_text(sink, @base.STATUS_OK, "first-ok")
    })
    .get("/second", (_, sink) => @srv.send_text(sink, @base.STATUS_OK, "second"))

  let (cd, sd) = @net.mock_pipe()
  let (_, resp_d) = @exec.join2(
    () => @h1.serve_conn(sd, "127.0.0.1", drain_app, is_draining=() => draining),
    () => {
      cd.write(
        b"GET /first HTTP/1.1\r\nHost: a\r\n\r\nGET /second HTTP/1.1\r\nHost: a\r\n\r\n",
      )
      let r = h1_acc_read_all(cd)
      cd.close()
      r
    },
  )
  let txt_d = @utf8.decode(resp_d)
  assert_true(txt_d.contains("first-ok"))
  assert_true(!txt_d.contains("second"))
}

///|
test "h1 acceptance suite via run_with_driver (cross-target)" {
  let drv = @mock.MockDriver::new()
  @exec.run_with_driver(drv as &@trait.IoDriver, () => run_h1_acceptance_suite())
}
