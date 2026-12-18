///|
async fn net_read_all(t : &@net.Transport) -> Bytes {
  let out = Buffer()
  while t.read() is Some(chunk) {
    out.write_bytesview(chunk)
  }
  out.to_bytes()
}

///|
async fn native_request(port : Int32, request : Bytes) -> Bytes {
  let cli = @net.dial("127.0.0.1", port, timeout_ms=5000)
  defer cli.close()
  cli.write(request)
  net_read_all(cli)
}

///|
test "native server serves pipelined HTTP and drains a request at the connection limit" {
  let shutdown = @native.DrainTracker()
  let entered : @exec.Waiter[Unit] = @exec.Waiter()
  let release : @exec.Waiter[Unit] = @exec.Waiter()
  let app = @srv.Router()
    .get("/ping", (req, sink) => {
      let mode = req.env_get("MODE").unwrap_or("missing")
      @srv.send_text(
        sink,
        @base.STATUS_OK,
        "pong-\{mode}:conns=\{shutdown.active_conns()}:reqs=\{shutdown.in_flight_reqs()}",
      )
    })
    .post("/echo", (req, sink) => {
      let body = req.body.read_all(max_len=1024)
      entered.resolve(())
      release.wait()
      @srv.send_bytes(sink, @base.STATUS_OK, "application/octet-stream", body)
    })
  let ready_path = "_build/hio_http_native_ready_\{@time.mono_ms()}.port"
  let cfg : @native.ServerConfig = {
    ..@native.ServerConfig::default(),
    ready_file: Some(ready_path),
    max_connections: 1,
    drain_timeout_ms: 2000,
    env: k => if k == "MODE" { Some("sys") } else { None },
  }
  @sys.run(() => {
    assert_true(@exec.is_hio_loop_active())
    let ready : @exec.Waiter[Int32] = @exec.Waiter()
    @exec.with_task_group(tg => {
      tg.spawn_bg(() => {
        @native.serve("127.0.0.1", 0, app as &@srv.Service, cfg~, shutdown~, on_ready=p => {
          ready.resolve(p)
        })
      })
      let port = ready.wait()
      assert_true(port > 0)
      let response = tg.spawn(() => {
        native_request(
          port, b"GET /ping HTTP/1.1\r\nHost: 127.0.0.1\r\n\r\nPOST /echo HTTP/1.1\r\nHost: 127.0.0.1\r\nContent-Length: 5\r\nConnection: close\r\n\r\nhello",
        )
      })
      entered.wait()
      assert_eq(shutdown.in_flight_reqs(), 1)
      shutdown.trigger()
      release.resolve(())
      let raw = @utf8.decode(response.wait())
      assert_true(raw.contains("HTTP/1.1 200 OK\r\n"))
      assert_true(raw.contains("pong-sys:conns=1:reqs=1"))
      assert_true(raw.has_suffix("hello"))
      assert_true(shutdown.wait_drained(2000))
      assert_eq(shutdown.active_conns(), 0)
      assert_eq(shutdown.in_flight_reqs(), 0)
    })
  })
}

///|
test "native server TLS/kTLS and force_software_tls inside @sys.run" {
  let (srv_cfg, ca_pem) = @tls.generate_test_server_cfg(
    "_build/hio_http_native_tls",
    common_name="localhost",
  ).unwrap()
  let app = @srv.Router()
    .get("/tls", (_, sink) => @srv.send_text(sink, @base.STATUS_OK, "secure-ok"))
    .post("/https-echo", (req, sink) => {
      let body = req.body.read_all(max_len=1024)
      @srv.send_bytes(sink, @base.STATUS_OK, "text/plain", body)
    })
  for force_sw in [false, true] {
    let cfg : @native.ServerConfig = {
      ..@native.ServerConfig::default(),
      tls: Some({ ..srv_cfg, force_software_tls: force_sw, }),
    }
    let cli_cfg : @net.TlsConfig = {
      server_name: Some("localhost"),
      verify: true,
      ca_pem_path: Some(ca_pem),
      allow_ktls: true,
      force_software_tls: force_sw,
    }
    @sys.run(() => {
      let shutdown = @native.DrainTracker()
      let ready : @exec.Waiter[Int32] = @exec.Waiter()
      @exec.with_task_group(tg => {
        tg.spawn_bg(() => {
          @native.serve_router("127.0.0.1", 0, app, cfg~, shutdown~, on_ready=p => {
            ready.resolve(p)
          })
        })
        let port = ready.wait()
        let cli = @net.dial(
          "127.0.0.1",
          port,
          tls=On,
          tls_config=cli_cfg,
          timeout_ms=5000,
        )
        cli.write(
          b"GET /tls HTTP/1.1\r\nHost: localhost\r\n\r\n" +
          b"POST /https-echo HTTP/1.1\r\nHost: localhost\r\nContent-Length: 4\r\nConnection: close\r\n\r\ntls!",
        )
        let raw = @utf8.decode(net_read_all(cli))
        cli.close()
        assert_true(raw.contains("HTTP/1.1 200 OK\r\n"))
        assert_true(raw.contains("secure-ok"))
        assert_true(raw.has_suffix("tls!"))
        shutdown.trigger()
        assert_true(shutdown.wait_drained(1000))
      })
    })
  }
}

///|
#cfg(not(platform="windows"))
test "native server scm_rights zero-downtime handover (@sys.run)" {
  @sys.run(() => {
    let uds_path = "/tmp/hio_native_handover_\{@time.mono_ms()}.sock"
    let app1 = @srv.Router().get("/ver", (_, sink) => {
      @srv.send_text(sink, @base.STATUS_OK, "v1")
    })
    let app2 = @srv.Router().get("/ver", (_, sink) => {
      @srv.send_text(sink, @base.STATUS_OK, "v2")
    })
    let app3 = @srv.Router().get("/ver", (_, sink) => {
      @srv.send_text(sink, @base.STATUS_OK, "v3")
    })
    let cfg : @native.ServerConfig = {
      ..@native.ServerConfig::default(),
      ctrl_uds: Some(uds_path),
      reuse_port: true,
    }
    let s1_shut = @native.DrainTracker()
    let s2_shut = @native.DrainTracker()
    let s3_shut = @native.DrainTracker()
    let ready1 : @exec.Waiter[Int32] = @exec.Waiter()
    let ready2 : @exec.Waiter[Int32] = @exec.Waiter()
    let ready3 : @exec.Waiter[Int32] = @exec.Waiter()

    async fn fetch_ver(port : Int32) -> String {
      @utf8.decode(
        native_request(
          port, b"GET /ver HTTP/1.1\r\nHost: 127.0.0.1\r\nConnection: close\r\n\r\n",
        ),
      )
    }

    @exec.with_task_group(tg => {
      let t1 = tg.spawn(() => {
        @native.Server::serve_addr(
          "127.0.0.1",
          0,
          app1,
          cfg~,
          shutdown=s1_shut,
          on_ready=p => ready1.resolve(p),
        )
      })
      let port = ready1.wait()
      assert_true(fetch_ver(port).contains("v1"))

      let t2 = tg.spawn(() => {
        @native.Server::serve_addr(
          "127.0.0.1",
          0,
          app2,
          cfg~,
          shutdown=s2_shut,
          on_ready=p => ready2.resolve(p),
        )
      })
      let port2 = ready2.wait()
      assert_eq(port2, port)
      t1.wait()
      assert_true(fetch_ver(port).contains("v2"))

      tg.spawn_bg(() => {
        @native.Server::serve_addr(
          "127.0.0.1",
          0,
          app3,
          cfg~,
          shutdown=s3_shut,
          on_ready=p => ready3.resolve(p),
        )
      })
      let port3 = ready3.wait()
      assert_eq(port3, port)
      t2.wait()
      assert_true(fetch_ver(port).contains("v3"))
      s3_shut.trigger()
    })
  })
}

///|
test "native server serve_workers single mock worker" {
  let shutdown1 = @native.DrainTracker()
  let app1 = @srv.Router().get("/stop", (_, sink) => {
    @srv.send_text(sink, @base.STATUS_OK, "stopping")
    shutdown1.trigger()
  })
  let mock_plat = @mock.MockPlatform::new() as &@trait.Platform
  let mut seen_w : Int32 = -1
  let mut seen_port : Int32 = 0
  let mut seen_cpu : Int32 = -1
  let mut seen_body = ""
  @native.serve_workers(
    "127.0.0.1",
    0,
    app1,
    workers=1,
    platform=mock_plat,
    shutdown=shutdown1,
    on_ready=(w, port, cpu) => {
      seen_w = w
      seen_port = port
      seen_cpu = cpu.id
      @exec.spawn_root(
        () => {
          let c = @net.dial("127.0.0.1", port)
          c.write(
            b"GET /stop HTTP/1.1\r\nHost: 127.0.0.1\r\nConnection: close\r\n\r\n",
          )
          seen_body = @utf8.decode(net_read_all(c))
          c.close()
        },
        on_ok=() => (),
        on_err=_ => (),
      )
    },
  )
  assert_eq(seen_w, 0)
  assert_true(seen_port > 0)
  assert_true(seen_cpu >= 0)
  assert_true(seen_body.contains("stopping"))
}
