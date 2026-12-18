///|
async fn read_pipe_all(t : &@trait.Transport) -> Bytes {
  let buf = Buffer()
  while t.read() is Some(chunk) {
    buf.write_bytesview(chunk)
  }
  buf.to_bytes()
}

///|
async fn test_h1_keepalive_and_streaming() -> Unit {
  let (client, server) = @net.mock_pipe()
  let app = @srv.Router()
    .get("/hello", (req, sink) => {
      @srv.send_text(sink, @base.STATUS_OK, req.path + "?" + req.query)
    })
    .put("/stream", (req, sink) => {
      let body = req.body.read_all(max_len=1024)
      let h = @base.Headers()
      h.set("Content-Type", "application/octet-stream")
      sink.send_head(@base.STATUS_OK, h)
      let _ = sink.write_chunk(body)
      let _ = sink.write_chunk(b":two")
      sink.finish()
    })

  let (_, raw_resp) = @exec.join2(
    () => @h1.serve_conn(server, "127.0.0.1", app),
    () => {
      client.write(
        b"GET /hello?x=1 HTTP/1.1\r\nHost: localhost\r\n\r\nPUT /stream HTTP/1.1\r\nHost: localhost\r\nTransfer-Encoding: chunked\r\nConnection: close\r\n\r\n3\r\none\r\n0\r\n\r\n",
      )
      let raw = read_pipe_all(client)
      client.close()
      raw
    },
  )
  let text = @utf8.decode(raw_resp)
  assert_true(text.contains("HTTP/1.1 200 OK\r\n"))
  assert_true(text.contains("Content-Length: 10\r\n"))
  assert_true(text.contains("/hello?x=1"))
  assert_true(text.contains("Transfer-Encoding: chunked\r\n"))
  assert_true(text.contains("3\r\none\r\n4\r\n:two\r\n0\r\n\r\n"))
}

///|
async fn test_h1_errors_and_drain() -> Unit {
  let (client, server) = @net.mock_pipe()
  let mut draining = false
  let app = @srv.Router()
    .post("/up", (req, sink) => {
      let _ = req.body.read_all(max_len=1024)
      @srv.send_text(sink, @base.STATUS_OK, "ok")
    })
    .get("/drain", (_, sink) => {
      draining = true
      @srv.send_text(sink, @base.STATUS_OK, "bye")
    })
  let cfg = { ..@h1.H1Config::default(), max_body_len: 4, }
  let (_, raw_413) = @exec.join2(
    () => @h1.serve_conn(server, "127.0.0.1", app, cfg~),
    () => {
      client.write(
        b"POST /up HTTP/1.1\r\nHost: localhost\r\nContent-Length: 5\r\n\r\n12345",
      )
      let raw = read_pipe_all(client)
      client.close()
      raw
    },
  )
  let text_413 = @utf8.decode(raw_413)
  assert_true(text_413.contains("HTTP/1.1 413 Content Too Large\r\n"))
  assert_true(text_413.contains("Connection: close\r\n"))

  let (c2, s2) = @net.mock_pipe()
  let (_, raw_400) = @exec.join2(() => @h1.serve_conn(s2, "127.0.0.1", app), () => {
    c2.write(
      b"POST /up HTTP/1.1\r\nHost: localhost\r\nContent-Length: 2\r\nTransfer-Encoding: chunked\r\n\r\n",
    )
    let raw = read_pipe_all(c2)
    c2.close()
    raw
  })
  let text_400 = @utf8.decode(raw_400)
  assert_true(text_400.contains("HTTP/1.1 400 Bad Request\r\n"))

  let (c3, s3) = @net.mock_pipe()
  let (_, raw_drain) = @exec.join2(
    () => @h1.serve_conn(s3, "127.0.0.1", app, is_draining=() => draining),
    () => {
      c3.write(b"GET /drain HTTP/1.1\r\nHost: localhost\r\n\r\n")
      let raw = read_pipe_all(c3)
      c3.close()
      raw
    },
  )
  let text_drain = @utf8.decode(raw_drain)
  assert_true(text_drain.contains("HTTP/1.1 200 OK\r\n"))
  assert_true(text_drain.contains("bye"))
}

///|
async fn test_h1_timeouts_and_minimal_head() -> Unit {
  let app = @srv.Router().get("/hi", (_, sink) => {
    @srv.send_text(sink, @base.STATUS_OK, "hi")
  })
  // Minimal HTTP/1.0 head with zero headers
  let (c0, s0) = @net.mock_pipe()
  let (_, raw_min) = @exec.join2(() => @h1.serve_conn(s0, "127.0.0.1", app), () => {
    c0.write(b"GET /hi HTTP/1.0\r\n\r\n")
    let raw = match c0.read() {
      Some(b) => b
      None => b""
    }
    c0.close()
    raw
  })
  assert_true(@utf8.decode(raw_min).contains("HTTP/1.1 200 OK\r\n"))

  // HTTP/1.1 without Host -> 400
  let (c_nh, s_nh) = @net.mock_pipe()
  let (_, raw_nh) = @exec.join2(() => @h1.serve_conn(s_nh, "127.0.0.1", app), () => {
    c_nh.write(b"GET /hi HTTP/1.1\r\n\r\n")
    let raw = read_pipe_all(c_nh)
    c_nh.close()
    raw
  })
  assert_true(@utf8.decode(raw_nh).contains("HTTP/1.1 400 Bad Request\r\n"))

  // Slowloris head timeout -> 408
  let (c1, s1) = @net.mock_pipe()
  let cfg_head = {
    ..@h1.H1Config::default(),
    head_timeout_ms: 20,
    read_timeout_ms: 0,
  }
  let (_, raw_408) = @exec.join2(
    () => @h1.serve_conn(s1, "127.0.0.1", app, cfg=cfg_head),
    () => {
      c1.write(b"GET /hi HTTP/1.1\r\nHost: local")
      let raw = read_pipe_all(c1)
      c1.close()
      raw
    },
  )
  assert_true(
    @utf8.decode(raw_408).contains("HTTP/1.1 408 Request Timeout\r\n"),
  )

  // Idle read watchdog closes stalled connection
  let (c2, s2) = @net.mock_pipe()
  let cfg_idle = {
    ..@h1.H1Config::default(),
    head_timeout_ms: 0,
    read_timeout_ms: 20,
  }
  @exec.join2(() => @h1.serve_conn(s2, "127.0.0.1", app, cfg=cfg_idle), () => {
    let raw = read_pipe_all(c2)
    assert_eq(raw, b"")
  })
  |> ignore
}

///|
async fn test_h1_head_and_smuggling_checks() -> Unit {
  let app = @srv.Router()
    .route(
      Head,
      "/doc",
      @srv.FnService((_, sink) => {
        @srv.send_bytes(sink, @base.STATUS_OK, "text/plain", b"secret-body")
      }),
    )
    .post("/", (req, sink) => {
      let _ = req.body.read_all(max_len=1024)
      @srv.send_empty(sink, @base.STATUS_OK)
    })
  let (c0, s0) = @net.mock_pipe()
  let (_, raw_head) = @exec.join2(() => @h1.serve_conn(s0, "127.0.0.1", app), () => {
    c0.write(
      b"HEAD /doc HTTP/1.1\r\nHost: localhost\r\nConnection: close\r\n\r\n",
    )
    let raw = read_pipe_all(c0)
    c0.close()
    raw
  })
  let txt_head = @utf8.decode(raw_head)
  assert_true(txt_head.contains("HTTP/1.1 200 OK\r\n"))
  assert_true(txt_head.contains("Content-Length: 11\r\n"))
  assert_true(!txt_head.contains("secret-body"))

  let bad_reqs : Array[Bytes] = [
    b"GET / HTTP/1.1\r\nHost: a\r\nHost: b\r\n\r\n", b"POST / HTTP/1.1\r\nHost: a\r\nTransfer-Encoding: xchunked\r\n\r\n",
    b"POST / HTTP/1.1\r\nHost: a\r\nTransfer-Encoding: chunked, gzip\r\n\r\n", b"POST / HTTP/1.0\r\nTransfer-Encoding: chunked\r\n\r\n",
    b"GET /a\nb HTTP/1.1\r\nHost: a\r\n\r\n", b"POST / HTTP/1.1\r\nHost: a\r\nTransfer-Encoding: chunked\r\n\r\n0\r\nX-A: 1\r\nX-B: 2\r\nX-C: 3\r\n\r\n",
  ]
  let cfg_tr = { ..@h1.H1Config::default(), max_header_cnt: 2, }
  for raw_req in bad_reqs {
    let (cb, sb) = @net.mock_pipe()
    let (_, resp) = @exec.join2(
      () => @h1.serve_conn(sb, "127.0.0.1", app, cfg=cfg_tr),
      () => {
        cb.write(raw_req)
        let r = read_pipe_all(cb)
        cb.close()
        r
      },
    )
    let txt = @utf8.decode(resp)
    assert_true(txt.contains("HTTP/1.1 400 Bad Request\r\n"))
  }

  // Slowloris head with read_timeout_ms <= head_timeout_ms still returns 408
  let (c_rto, s_rto) = @net.mock_pipe()
  let cfg_rto = {
    ..@h1.H1Config::default(),
    head_timeout_ms: 50,
    read_timeout_ms: 20,
  }
  let (_, resp_rto) = @exec.join2(
    () => @h1.serve_conn(s_rto, "127.0.0.1", app, cfg=cfg_rto),
    () => {
      c_rto.write(b"GET / HTTP/1.1\r\nHost: local")
      let r = read_pipe_all(c_rto)
      c_rto.close()
      r
    },
  )
  assert_true(
    @utf8.decode(resp_rto).contains("HTTP/1.1 408 Request Timeout\r\n"),
  )

  // 413 on oversized unconsumed Content-Length (>65536) emits Connection: close
  let (c_413, s_413) = @net.mock_pipe()
  let app_413 = @srv.Router().post("/", (req, sink) => {
    let _ = req.body.read_all(max_len=64)
    @srv.send_empty(sink, @base.STATUS_OK)
  })
  let (_, resp_413) = @exec.join2(
    () => @h1.serve_conn(s_413, "127.0.0.1", app_413),
    () => {
      c_413.write(
        b"POST / HTTP/1.1\r\nHost: localhost\r\nContent-Length: 100000\r\n\r\n",
      )
      let r = read_pipe_all(c_413)
      c_413.close()
      r
    },
  )
  let txt_413 = @utf8.decode(resp_413)
  assert_true(txt_413.contains("HTTP/1.1 413 "))
  assert_true(txt_413.contains("Connection: close\r\n"))

  // Content-Length: -0 is rejected with 400 Bad Request
  let (c_neg, s_neg) = @net.mock_pipe()
  let (_, resp_neg) = @exec.join2(
    () => @h1.serve_conn(s_neg, "127.0.0.1", app),
    () => {
      c_neg.write(
        b"POST / HTTP/1.1\r\nHost: localhost\r\nContent-Length: -0\r\n\r\n",
      )
      let r = read_pipe_all(c_neg)
      c_neg.close()
      r
    },
  )
  assert_true(@utf8.decode(resp_neg).contains("HTTP/1.1 400 Bad Request\r\n"))

  // Handler setting Connection: close closes pipelined keep-alive connection
  let app_close = @srv.Router()
    .get("/close", (_req, sink) => {
      let h = @base.Headers()
      h.set("Connection", "keep-alive, close")
      sink.send_full(@base.STATUS_OK, h, b"bye")
    })
    .get("/next", (_req, sink) => @srv.send_text(sink, @base.STATUS_OK, "next"))
  let (cc, sc) = @net.mock_pipe()
  let (_, resp_close) = @exec.join2(
    () => @h1.serve_conn(sc, "127.0.0.1", app_close),
    () => {
      cc.write(
        b"GET /close HTTP/1.1\r\nHost: a\r\n\r\nGET /next HTTP/1.1\r\nHost: a\r\n\r\n",
      )
      let r = read_pipe_all(cc)
      cc.close()
      r
    },
  )
  let txt_close = @utf8.decode(resp_close)
  assert_true(txt_close.contains("bye"))
  assert_true(!txt_close.contains("next"))

  // 204 via send_head suppresses subsequent write_chunk & chunk terminator
  let app_204 = @srv.Router().get("/nc", (_req, sink) => {
    sink.send_head(@base.STATUS_NO_CONTENT, @base.Headers())
    let _ = sink.write_chunk(b"ignored")
    sink.finish()
  })
  let (c204, s204) = @net.mock_pipe()
  let (_, resp_204) = @exec.join2(
    () => @h1.serve_conn(s204, "127.0.0.1", app_204),
    () => {
      c204.write(b"GET /nc HTTP/1.1\r\nHost: a\r\nConnection: close\r\n\r\n")
      let r = read_pipe_all(c204)
      c204.close()
      r
    },
  )
  let txt_204 = @utf8.decode(resp_204)
  assert_true(txt_204.contains("HTTP/1.1 204 No Content\r\n"))
  assert_true(!txt_204.contains("ignored"))
  assert_true(!txt_204.contains("0\r\n\r\n"))

  // write_chunk before send_head auto-sends 200 chunked head
  let app_auto = @srv.Router().get("/auto", (_req, sink) => {
    assert_true(sink.write_chunk(b"hi"))
    sink.finish()
  })
  let (ca, sa) = @net.mock_pipe()
  let (_, resp_auto) = @exec.join2(
    () => @h1.serve_conn(sa, "127.0.0.1", app_auto),
    () => {
      ca.write(b"GET /auto HTTP/1.1\r\nHost: a\r\nConnection: close\r\n\r\n")
      let r = read_pipe_all(ca)
      ca.close()
      r
    },
  )
  let txt_auto = @utf8.decode(resp_auto)
  assert_true(txt_auto.contains("HTTP/1.1 200 OK\r\n"))
  assert_true(txt_auto.contains("Transfer-Encoding: chunked\r\n"))
  assert_true(txt_auto.contains("2\r\nhi\r\n0\r\n\r\n"))

  // Bare CR in chunk line returns 400 Bad Request; pipelined oversized chunk returns 413 + close
  let (cr_c, cr_s) = @net.mock_pipe()
  let (_, resp_cr) = @exec.join2(() => @h1.serve_conn(cr_s, "127.0.0.1", app), () => {
    cr_c.write(
      b"POST / HTTP/1.1\r\nHost: a\r\nTransfer-Encoding: chunked\r\n\r\n3\rx\r\nabc\r\n0\r\n\r\n",
    )
    let r = read_pipe_all(cr_c)
    cr_c.close()
    r
  })
  assert_true(@utf8.decode(resp_cr).contains("HTTP/1.1 400 Bad Request\r\n"))

  let (cp, sp) = @net.mock_pipe()
  let (_, resp_p413) = @exec.join2(
    () => @h1.serve_conn(sp, "127.0.0.1", app_413),
    () => {
      cp.write(
        b"POST / HTTP/1.1\r\nHost: a\r\nTransfer-Encoding: chunked\r\n\r\n30000\r\n" +
        Bytes::make(1024, b'a') +
        b"GET /next HTTP/1.1\r\nHost: a\r\n\r\n",
      )
      let r = read_pipe_all(cp)
      cp.close()
      r
    },
  )
  let txt_p413 = @utf8.decode(resp_p413)
  assert_true(txt_p413.contains("HTTP/1.1 413 "))
  assert_true(txt_p413.contains("Connection: close\r\n"))
  assert_true(!txt_p413.contains("next"))

  // Mixed read_chunk + read_all counts max_len over remaining bytes, not total_read
  let (c_mix, s_mix) = @net.mock_pipe()
  let app_mix = @srv.Router().post("/mix", (req, sink) => {
    let first = req.body.read_chunk().unwrap()
    let rest = req.body.read_all(max_len=4)
    @srv.send_bytes(sink, @base.STATUS_OK, "text/plain", first + rest)
  })
  let (_, resp_mix) = @exec.join2(
    () => @h1.serve_conn(s_mix, "127.0.0.1", app_mix),
    () => {
      c_mix.write(
        b"POST /mix HTTP/1.1\r\nHost: localhost\r\nTransfer-Encoding: chunked\r\nConnection: close\r\n\r\n6\r\nhello \r\n",
      )
      @exec.sleep(5)
      c_mix.write(b"3\r\nhi!\r\n0\r\n\r\n")
      let r = read_pipe_all(c_mix)
      c_mix.close()
      r
    },
  )
  let txt_mix = @utf8.decode(resp_mix)
  assert_true(txt_mix.contains("HTTP/1.1 200 OK\r\n"))
  assert_true(txt_mix.contains("hello hi!"))
}

///|
async fn test_h1_expect_continue_and_drain_cond() -> Unit {
  // 1) Expect: 100-continue sends 100 Continue when handler reads body
  let app = @srv.Router()
    .post("/upload", (req, sink) => {
      let body = req.body.read_all(max_len=1024)
      @srv.send_bytes(sink, @base.STATUS_OK, "text/plain", body)
    })
    .post("/reject", (_req, sink) => {
      @srv.send_text(sink, @base.STATUS_UNAUTHORIZED, "nope")
    })
  let (c1, s1) = @net.mock_pipe()
  let (_, resp1) = @exec.join2(() => @h1.serve_conn(s1, "127.0.0.1", app), () => {
    c1.write(
      b"POST /upload HTTP/1.1\r\nHost: localhost\r\nExpect: 100-continue\r\nContent-Length: 5\r\nConnection: close\r\n\r\n",
    )
    let first = c1.read().unwrap()
    assert_eq(@utf8.decode(first), "HTTP/1.1 100 Continue\r\n\r\n")
    c1.write(b"hello")
    let rest = read_pipe_all(c1)
    c1.close()
    rest
  })
  let txt1 = @utf8.decode(resp1)
  assert_true(txt1.contains("HTTP/1.1 200 OK\r\n"))
  assert_true(txt1.contains("hello"))

  // 2) Expect: 100-continue does NOT send 100 Continue when handler rejects early
  let (c2, s2) = @net.mock_pipe()
  let (_, resp2) = @exec.join2(() => @h1.serve_conn(s2, "127.0.0.1", app), () => {
    c2.write(
      b"POST /reject HTTP/1.1\r\nHost: localhost\r\nExpect: 100-continue\r\nContent-Length: 5\r\nConnection: close\r\n\r\n",
    )
    let rest = read_pipe_all(c2)
    c2.close()
    rest
  })
  let txt2 = @utf8.decode(resp2)
  assert_true(!txt2.contains("100 Continue"))
  assert_true(txt2.contains("HTTP/1.1 401 Unauthorized\r\n"))

  // 3) Unknown Expect returns 417 Expectation Failed
  let (c3, s3) = @net.mock_pipe()
  let (_, resp3) = @exec.join2(() => @h1.serve_conn(s3, "127.0.0.1", app), () => {
    c3.write(
      b"POST /upload HTTP/1.1\r\nHost: localhost\r\nExpect: unknown-token\r\nContent-Length: 5\r\n\r\n",
    )
    let r = read_pipe_all(c3)
    c3.close()
    r
  })
  assert_true(@utf8.decode(resp3).contains("HTTP/1.1 417 "))

  // 4) drain_cond wakes idle keep-alive loop cleanly without waiting for read_timeout_ms
  let (c4, s4) = @net.mock_pipe()
  let mut draining = false
  let drain_cond = @exec.Cond()
  let mut inflight = 0
  let cfg_dc = {
    ..@h1.H1Config::default(),
    head_timeout_ms: 5000,
    read_timeout_ms: 5000,
  }
  @exec.with_task_group(tg => {
    tg.spawn_bg(() => {
      @h1.serve_conn(
        s4,
        "127.0.0.1",
        app,
        cfg=cfg_dc,
        is_draining=() => draining,
        drain_cond~,
        on_req_start=() => inflight += 1,
        on_req_end=() => inflight -= 1,
      )
    })
    tg.spawn_bg(() => {
      c4.write(
        b"POST /upload HTTP/1.1\r\nHost: localhost\r\nContent-Length: 2\r\n\r\nok",
      )
      // The response head and body can arrive in separate reads.
      let resp = Buffer()
      while !resp.to_bytes()[:].has_suffix(b"\r\n\r\nok") {
        resp.write_bytesview(c4.read().unwrap())
      }
      @exec.sleep(5)
      draining = true
      drain_cond.broadcast()
      let eof = c4.read()
      assert_true(eof is None)
      c4.close()
    })
  })
  assert_eq(inflight, 0)
}

///|
test "h1 keep-alive, chunked request and streaming response (cross-target)" {
  let drv = @mock.MockDriver::new()
  @exec.run_with_driver(drv as &@trait.IoDriver, () => {
    test_h1_keepalive_and_streaming()
  })
}

///|
test "h1 body limit 413 and smuggling 400 (cross-target)" {
  let drv = @mock.MockDriver::new()
  @exec.run_with_driver(drv as &@trait.IoDriver, () => {
    test_h1_errors_and_drain()
  })
}

///|
test "h1 timeouts and minimal head (cross-target)" {
  let drv = @mock.MockDriver::new()
  @exec.run_with_driver(drv as &@trait.IoDriver, () => {
    test_h1_timeouts_and_minimal_head()
  })
}

///|
test "h1 head suppression and smuggling rejection (cross-target)" {
  let drv = @mock.MockDriver::new()
  @exec.run_with_driver(drv as &@trait.IoDriver, () => {
    test_h1_head_and_smuggling_checks()
  })
}

///|
test "h1 expect 100-continue and drain_cond exit (cross-target)" {
  let drv = @mock.MockDriver::new()
  @exec.run_with_driver(drv as &@trait.IoDriver, () => {
    test_h1_expect_continue_and_drain_cond()
  })
}
