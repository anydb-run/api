///|
/// Cross-target benchmark scenarios (`exec/*`, `simd/*`, `http/h1_parse_pipelined`,
/// `http/router_mw_dispatch`) running identically on `native` and `wasm-gc`.

///|
pub fn all_scenario_ids() -> Array[String] {
  [
    "exec/spawn_join", "exec/yield", "exec/timer_wheel", "time/coarse_vs_precise/coarse",
    "time/coarse_vs_precise/precise", "simd/scan_crlf2_4k/simd", "simd/scan_crlf2_4k/scalar",
    "simd/scan_field_value_1k/simd", "simd/scan_field_value_1k/scalar", "simd/hash64_1k/simd",
    "simd/hash64_1k/scalar", "http/h1_parse_pipelined", "http/h1_parse_head", "http/router_mw_dispatch",
    "net/tcp_loopback_echo", "http/tcp_loopback_server", "tls/loopback_stream/ktls",
    "tls/loopback_stream/sw_tls",
  ]
}

///|
fn make_crlf2_buf_4k() -> Bytes {
  let len = 4096
  let arr = FixedArray::make(len, b'a')
  for i in 0..<(len - 4) {
    arr[i] = match i % 64 {
      62 => b'\r'
      63 => b'\n'
      _ => (b'a'.to_int() + i % 26).to_byte()
    }
  }
  arr[len - 4] = b'\r'
  arr[len - 3] = b'\n'
  arr[len - 2] = b'\r'
  arr[len - 1] = b'\n'
  Bytes::from_array(arr[:])
}

///|
fn make_field_val_buf_1k() -> Bytes {
  Bytes::makei(1024, i => {
    if i % 32 == 0 {
      b' '
    } else {
      (b'A'.to_int() + i % 26).to_byte()
    }
  })
}

///|
fn make_eq_ci_pair_1k() -> (Bytes, Bytes) {
  let a = FixedArray::make(1024, b'A')
  let b = FixedArray::make(1024, b'a')
  for i in 0..<1024 {
    let offset = i % 26
    a[i] = (b'A'.to_int() + offset).to_byte()
    b[i] = (b'a'.to_int() + offset).to_byte()
  }
  (Bytes::from_array(a[:]), Bytes::from_array(b[:]))
}

///|
fn make_test_headers() -> @base.Headers {
  @base.Headers::from_array([
    ("Host", "api.example.com"),
    ("User-Agent", "hio-bench/1.0"),
    ("Accept", "application/json"),
    ("Origin", "https://app.example.com"),
    ("Cookie", "a=1; b=two; theme=dark; sid=xyz123"),
    ("X-Forwarded-For", "198.51.100.77, 10.0.0.1"),
    ("Content-Type", "application/octet-stream"),
    ("Content-Length", "64"),
    ("Connection", "keep-alive"),
  ])
}

///|
fn make_router_16() -> &@srv.Service {
  let r = @srv.Router()
  for i in 0..<15 {
    let idx = i
    let _ = r.get("/r/\{idx}", (_req, sink) => {
      @srv.send_bytes(sink, @base.STATUS_OK, "text/plain", b"ok")
    })
  }
  let _ = r.put("/todo", (req, sink) => {
    let body = req.body.read_all(max_len=1024)
    @srv.send_bytes(sink, @base.STATUS_OK, "application/octet-stream", body)
  })
  r
  .layer(@mw.Cors().with_credential(true))
  .layer(@mw.RealIp().trusted())
  .layer(@mw.TraceLog())
}

///|
fn make_h1_get_pipeline(n : Int32) -> Bytes {
  let one = "GET /r/14?v=1 HTTP/1.1\r\nHost: api.example.com\r\nAccept: */*\r\nUser-Agent: bench\r\n\r\n"
  let last = "GET /r/14?v=1 HTTP/1.1\r\nHost: api.example.com\r\nAccept: */*\r\nConnection: close\r\n\r\n"
  let sb = StringBuilder(capacity=one.length() * n)
  for i in 0..<n {
    if i + 1 == n {
      sb.write_string(last)
    } else {
      sb.write_string(one)
    }
  }
  @utf8.encode(sb.to_string())
}

///|
async fn drain_transport_len(t : &@trait.Transport) -> Int32 {
  let mut total = 0
  for ;; {
    match t.read() {
      Some(chunk) => total += chunk.length()
      None => break
    }
  }
  total
}

///|
pub fn run_simd_scenarios(
  opt : BenchOpt,
  backend : String,
  pinned_cpu : String,
  rows : Array[BenchRow],
) -> Unit {
  let crlf2_buf = make_crlf2_buf_4k()
  let fv_buf = make_field_val_buf_1k()
  let (eq_a, eq_b) = make_eq_ci_pair_1k()

  let run_pair = (scene : String, byte_len : Int64, kernel : () -> Int64) => {
    for force_scalar in [false, true] {
      let variant = if force_scalar { "scalar" } else { "simd" }
      let id = "\{scene}/\{variant}"
      if !opt_matches(opt, id) {
        continue
      }
      @simd.set_forced_fallback(force_scalar)
      let lvl = simd_level_str(@simd.active_level())
      let row = measure_sync(
        id,
        scene,
        variant,
        opt,
        iter => {
          let mut acc = 0L
          for _ in 0..<iter {
            acc = acc ^ kernel()
          }
          (iter, iter.to_int64() * byte_len, acc)
        },
        backend~,
        simd_level=lvl,
        pinned_cpu~,
      )
      @simd.set_forced_fallback(false)
      rows.push(row)
    }
  }

  run_pair("simd/scan_crlf2_4k", 4096L, () => {
    match @simd.find_crlf2(crlf2_buf[:]) {
      Some(idx) => idx.to_int64()
      None => -1L
    }
  })

  run_pair("simd/scan_field_value_1k", 1024L, () => {
    let s = @simd.scan_field_value(fv_buf[:])
    let b0 = if s.bad_ctl { 1L } else { 0L }
    let b1 = if s.non_ascii { 2L } else { 0L }
    b0 | b1
  })

  run_pair("simd/eq_ci_1k", 1024L, () => {
    if @simd.eq_ascii_ignore_case(eq_a[:], eq_b[:]) {
      1L
    } else {
      0L
    }
  })
}

///|
async fn drain_h1_keepalive_responses(
  t : &@trait.Transport,
  rb : @buf.ReadBuf,
  count : Int32,
  body_len : Int32,
) -> Unit {
  for _ in 0..<count {
    let mut head_end = -1
    for ;; {
      match rb.find_crlf2(0) {
        Some(idx) => {
          head_end = idx
          break
        }
        None => ()
      }
      match t.read() {
        Some(ch) => rb.push(ch)
        None => fail("unexpected EOF in http/h1_parse_head")
      }
    }
    let need = head_end + 4 + body_len
    while rb.length() < need {
      match t.read() {
        Some(ch) => rb.push(ch)
        None => fail("unexpected EOF in http/h1_parse_head body")
      }
    }
    rb.consume(need)
  }
}

///|
fn make_h1_head_rich_pipeline(n : Int32) -> Bytes {
  let one = "GET /r/14?v=1 HTTP/1.1\r\nHost: api.example.com\r\nUser-Agent: hio-bench/1.0\r\nAccept: application/json\r\nAccept-Encoding: zstd, gzip\r\nCache-Control: no-cache\r\nOrigin: https://app.example.com\r\nX-Forwarded-For: 198.51.100.77\r\nX-Request-Id: req-0123456789\r\n\r\n"
  let sb = StringBuilder(capacity=one.length() * n)
  for _ in 0..<n {
    sb.write_string(one)
  }
  @utf8.encode(sb.to_string())
}

///|
pub async fn run_exec_and_http_scenarios(
  opt : BenchOpt,
  backend : String,
  simd_level : String,
  pinned_cpu : String,
  rows : Array[BenchRow],
) -> Unit {
  if opt_matches(opt, "time/coarse_vs_precise/coarse") {
    let batch = 64
    let row = measure_sync(
      "time/coarse_vs_precise/coarse",
      "time/coarse_vs_precise",
      "coarse",
      opt,
      iter => {
        let mut acc = 0L
        for _ in 0..<iter {
          for _ in 0..<batch {
            acc += @time.recent_ms()
          }
        }
        (iter * batch, 0L, acc)
      },
      backend~,
      simd_level~,
      pinned_cpu~,
      iter_max=65536,
    )
    rows.push(row)
  }

  if opt_matches(opt, "time/coarse_vs_precise/precise") {
    let batch = 64
    let row = measure_sync(
      "time/coarse_vs_precise/precise",
      "time/coarse_vs_precise",
      "precise",
      opt,
      iter => {
        let mut acc = 0L
        for _ in 0..<iter {
          for _ in 0..<batch {
            acc += @time.mono_ns()
          }
        }
        (iter * batch, 0L, acc)
      },
      backend~,
      simd_level~,
      pinned_cpu~,
      iter_max=65536,
    )
    rows.push(row)
  }
  if opt_matches(opt, "exec/spawn_join") {
    let batch = 32
    let row = measure_async(
      "exec/spawn_join",
      "exec/spawn_join",
      "default",
      opt,
      iter => {
        let mut acc = 0L
        for _ in 0..<iter {
          @exec.with_task_group(tg => {
            let tasks : Array[@exec.Task[Int32]] = []
            for j in 0..<batch {
              let v = j
              tasks.push(tg.spawn(() => v + 1))
            }
            for t in tasks {
              acc += t.wait().to_int64()
            }
          })
        }
        (iter * batch, 0L, acc)
      },
      backend~,
      simd_level~,
      pinned_cpu~,
      iter_max=8192,
    )
    rows.push(row)
  }

  if opt_matches(opt, "exec/yield") {
    let row = measure_async(
      "exec/yield",
      "exec/yield",
      "default",
      opt,
      iter => {
        for _ in 0..<iter {
          @exec.pause()
        }
        (iter, 0L, iter.to_int64())
      },
      backend~,
      simd_level~,
      pinned_cpu~,
      iter_max=65536,
    )
    rows.push(row)
  }

  if opt_matches(opt, "http/h1_parse_pipelined") {
    let svc = make_router_16()
    let pipe_n = 16
    let wire_req = make_h1_get_pipeline(pipe_n)
    let wire_len = wire_req.length().to_int64()
    let row = measure_async(
      "http/h1_parse_pipelined",
      "http/h1_parse_pipelined",
      "default",
      opt,
      iter => {
        let mut acc = 0L
        for _ in 0..<iter {
          let (client, server) = @net.mock_pipe()
          let (_, resp_len) = @exec.join2(
            () => @h1.serve_conn(server, "127.0.0.1", svc),
            () => {
              client.write(wire_req)
              let n = drain_transport_len(client)
              client.close()
              n
            },
          )
          acc += resp_len.to_int64()
        }
        (iter * pipe_n, iter.to_int64() * wire_len, acc)
      },
      backend~,
      simd_level~,
      pinned_cpu~,
      iter_max=2048,
    )
    rows.push(row)
  }

  if opt_matches(opt, "http/h1_parse_head") {
    let svc = make_router_16()
    let pipe_n = 16
    let wire_req = make_h1_head_rich_pipeline(pipe_n)
    let wire_len = wire_req.length().to_int64()
    let cfg = { ..@h1.H1Config::default(), emit_date: true, }
    let (client, server) = @net.mock_pipe()
    let rb = @buf.ReadBuf::ReadBuf(warm_capacity=4096)
    @exec.with_task_group(tg => {
      let srv_task = tg.spawn(
        () => @h1.serve_conn(server, "127.0.0.1", svc, cfg~),
        allow_failure=true,
      )
      let row = measure_async(
        "http/h1_parse_head",
        "http/h1_parse_head",
        "default",
        opt,
        iter => {
          let mut acc = 0L
          for _ in 0..<iter {
            client.write(wire_req)
            drain_h1_keepalive_responses(client, rb, pipe_n, 2)
            acc += pipe_n.to_int64()
          }
          (iter * pipe_n, iter.to_int64() * wire_len, acc)
        },
        backend~,
        simd_level~,
        pinned_cpu~,
        iter_max=2048,
      )
      client.close()
      srv_task.wait() catch {
        _ => ()
      }
      rows.push(row)
    })
  }

  if opt_matches(opt, "http/router_mw_dispatch") {
    let svc = make_router_16()
    let hdr = make_test_headers()
    let payload = Bytes::make(64, b'\x41')
    let batch = 16
    let row = measure_async(
      "http/router_mw_dispatch",
      "http/router_mw_dispatch",
      "default",
      opt,
      iter => {
        let mut acc = 0L
        for _ in 0..<iter {
          for _ in 0..<batch {
            let sink = @srv.MemSink()
            let req = @srv.Request(
              Put,
              "/todo",
              host="api.example.com",
              headers=hdr,
              peer_ip="127.0.0.1",
              body=@srv.BytesBody(payload),
            )
            svc.handle(req, sink)
            acc += sink.status().to_int64()
          }
        }
        (iter * batch, 0L, acc)
      },
      backend~,
      simd_level~,
      pinned_cpu~,
      iter_max=8192,
    )
    rows.push(row)
  }
}

///|
pub fn run_timer_wheel_scenario(
  opt : BenchOpt,
  simd_level : String,
  pinned_cpu : String,
  rows : Array[BenchRow],
) -> Unit {
  if !opt_matches(opt, "exec/timer_wheel") {
    return
  }
  let drv = @mock.MockDriver::new()
  defer drv.close()
  let batch = 32
  let mut measured_row : BenchRow? = None
  @exec.run_with_driver(drv as &@trait.IoDriver, () => {
    let r = measure_async(
      "exec/timer_wheel",
      "exec/timer_wheel",
      "virtual_clock",
      opt,
      iter => {
        let mut acc = 0L
        for _ in 0..<iter {
          @exec.with_task_group(tg => {
            for j in 0..<batch {
              let ms = j % 8 + 1
              tg.spawn_bg(() => {
                @exec.sleep(ms)
                acc += 1L
              })
            }
          })
        }
        (iter * batch, 0L, acc)
      },
      backend="mock_timer",
      simd_level~,
      pinned_cpu~,
      iter_max=1024,
    )
    measured_row = Some(r)
  }) catch {
    err => {
      rows.push(
        BenchRow::skipped_row(
          "exec/timer_wheel",
          "exec/timer_wheel",
          "virtual_clock",
          "mock_timer",
          simd_level,
          "n/a",
          pinned_cpu,
          1,
          "\{err}",
        ),
      )
      return
    }
  }
  if measured_row is Some(r) {
    rows.push(r)
  }
}
