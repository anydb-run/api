///|
/// Pure `@trait`-only platform wrapper simulating an unimplemented OS backend
/// (`ReactorKind::Custom("harmony-mock")`) without any OS `#cfg`.
priv struct HarmonyMockPlatform {
  inner : @mock.MockPlatform
}

///|
fn HarmonyMockPlatform::new() -> HarmonyMockPlatform {
  let desc : @trait.PlatformDesc = {
    os_name: "openharmony",
    arch: "aarch64",
    reactor: Custom("harmony-mock"),
    version: "5.0.0",
  }
  let topo = @mock.MockTopology::new(cpus=[
    { id: 0, kind: Perf, numa: NumaId(0), smt_group: 0, },
    { id: 1, kind: Perf, numa: NumaId(0), smt_group: 0, },
    { id: 2, kind: Eff, numa: NumaId(0), smt_group: 1, },
  ])
  { inner: @mock.MockPlatform::new(desc~, topo~), }
}

///|
impl @trait.Platform for HarmonyMockPlatform with fn desc(self) {
  self.inner.desc()
}

///|
impl @trait.Platform for HarmonyMockPlatform with fn probe_topo(self) {
  self.inner.probe_topo()
}

///|
impl @trait.Platform for HarmonyMockPlatform with fn new_driver(self, cfg) {
  self.inner.new_driver(cfg)
}

///|
impl @trait.Platform for HarmonyMockPlatform with fn new_dialer(self, driver) {
  self.inner.new_dialer(driver)
}

///|
impl @trait.Platform for HarmonyMockPlatform with fn listen_tcp(
  self,
  driver,
  host,
  port,
  cfg,
) {
  self.inner.listen_tcp(driver, host, port, cfg)
}

///|
async fn read_all_chunks(t : &@trait.Transport) -> Bytes {
  let buf = Buffer()
  while t.read() is Some(chunk) {
    buf.write_bytesview(chunk)
  }
  buf.to_bytes()
}

///|
/// Pure upper-layer service/client function taking ONLY `&@trait.Platform`
/// with zero concrete OS `#cfg` or `@mock` references.
async fn run_trait_only_workload(
  plat : &@trait.Platform,
  driver : &@trait.IoDriver,
) -> Unit {
  let listener = plat.listen_tcp(
    driver,
    "127.0.0.1",
    0,
    @trait.SockCfg::default(),
  )
  let port = listener.local_port()
  assert_true(port > 0)
  let dialer = plat.new_dialer(driver)

  @exec.with_task_group() <| tg => {
    // Accept two sequential/concurrent client connections and echo payloads.
    tg.spawn_bg() <| () => {
      for _ in 0..<2 {
        match listener.accept() {
          Some((conn, peer)) => {
            assert_true(peer.has_prefix("127.0.0.1:"))
            tg.spawn_bg() <| () => {
              let msg = conn.read().unwrap()
              conn.write(b"ack:")
              conn.write(msg)
              conn.close()
            }
          }
          None => fail("expected connection on listener")
        }
      }
      listener.close()
      // Subsequent accept on closed listener yields None.
      let after_close = listener.accept()
      assert_true(after_close is None)
    }

    // Client 1: plaintext echo
    tg.spawn_bg() <| () => {
      let c1 = dialer.dial(
        "127.0.0.1",
        port,
        tls=Off,
        tls_config=@trait.TlsConfig::default(),
      )
      c1.write(b"harmony-one")
      assert_eq(read_all_chunks(c1), b"ack:harmony-one")
      c1.close()
      assert_true(c1.is_closed())
    }

    // Client 2: StartTls + echo
    tg.spawn_bg() <| () => {
      let c2 = dialer.dial("127.0.0.1", port, tls=StartTls, tls_config={
        ..@trait.TlsConfig::default(),
        server_name: Some("svc.local"),
      })
      c2.start_tls(host="svc.local", tls_config=@trait.TlsConfig::default())
      c2.write(b"harmony-two")
      assert_eq(read_all_chunks(c2), b"ack:harmony-two")
      c2.close()
    }
  }
}

///|
test "custom &@trait.Platform (ReactorKind::Custom(harmony-mock)) end-to-end via @exec.run_with_driver" {
  let plat = HarmonyMockPlatform::new() as &@trait.Platform
  let desc = plat.desc()
  assert_eq(desc.os_name, "openharmony")
  assert_eq(desc.reactor, @trait.ReactorKind::Custom("harmony-mock"))

  let topo = plat.probe_topo()
  let cores = topo.select_cores(2, PerfCoreFirst)
  assert_eq(cores.map(c => c.id), [0, 2])
  assert_true(topo.pin_current(cores[0]))
  assert_true(topo.pin_verify(cores[0].id))
  assert_true(!topo.pin_verify(cores[1].id))

  let cfg = @trait.DriverCfg::default()
  cfg.validate()
  let driver = plat.new_driver(cfg)
  assert_eq(driver.platform_desc().reactor, Custom("harmony-mock"))
  assert_eq(driver.cap().reactor, Custom("harmony-mock"))

  @exec.run_with_driver(driver, () => run_trait_only_workload(plat, driver))
  driver.reclaim_idle()
  driver.close()
}

///|
test "MockDialer, MockListener::push_conn, MockPipe errors, and MockDriver lifecycle" {
  let drv = @mock.MockDriver::new()
  let driver = drv as &@trait.IoDriver
  let listener = @mock.MockListener::new(19090)
  let dialer = @mock.MockDialer((host, port, _tls, _cfg) => {
    raise @trait.NetError::ConnectFailed("unregistered \{host}:\{port}")
  })

  @exec.run_with_driver(driver, () => {
    // 1) MockDialer error propagation
    try {
      let _ = (dialer as &@trait.Dialer).dial(
        "127.0.0.1",
        9999,
        tls=Off,
        tls_config=@trait.TlsConfig::default(),
      )
      fail("expected ConnectFailed")
    } catch {
      @trait.NetError::ConnectFailed(msg) =>
        assert_true(msg.contains("127.0.0.1:9999"))
      err => raise err
    }

    // 2) MockListener::push_conn with MockPipe pair + timeout + error injection
    let (srv_ep, cli_ep) = @mock.mock_pipe_pair()
    listener.push_conn(srv_ep as &@trait.Transport, "10.0.0.2:50001")

    @exec.with_task_group() <| tg => {
      tg.spawn_bg() <| () => {
        match (listener as &@trait.Listener).accept() {
          Some((conn, peer)) => {
            assert_eq(peer, "10.0.0.2:50001")
            assert_eq(conn.read(), Some(b"ping"))
            conn.write(b"pong")
            // Stalled read times out cleanly under @exec.with_timeout_opt
            let timed = @exec.with_timeout_opt(15, () => conn.read())
            assert_eq(timed, None)
            conn.close()
          }
          None => fail("expected pushed connection")
        }
        listener.close()
      }

      tg.spawn_bg() <| () => {
        let cli = cli_ep as &@trait.Transport
        cli.write(b"ping")
        assert_eq(cli.read(), Some(b"pong"))
        assert_eq(cli.read(), None)

        // Writing after remote closed raises NetError::Closed
        try {
          cli.write(b"after-close")
          fail("expected Closed")
        } catch {
          @trait.NetError::Closed => ()
          err => raise err
        }
      }
    }

    // 3) MockTransport write and TLS error injection on fresh mock_pipe_pair
    let (p1, p2) = @mock.mock_pipe_pair()
    p1.inject_write_error("disk full")
    try {
      (p1 as &@trait.Transport).write(b"x")
      fail("expected write error")
    } catch {
      @trait.NetError::IoError(msg) => assert_eq(msg, "disk full")
      err => raise err
    }
    p2.inject_tls_error("bad cert")
    try {
      (p2 as &@trait.Transport).start_tls(
        host="bad.example",
        tls_config=@trait.TlsConfig::default(),
      )
      fail("expected tls error")
    } catch {
      @trait.NetError::TlsError(msg) => assert_eq(msg, "bad cert")
      err => raise err
    }
    p1.close()
    p2.close()
  })

  driver.reclaim_idle()
  assert_eq(drv.reclaim_count(), 1)
  driver.close()
  assert_true(drv.is_closed())
  try {
    let _ = driver.flush_submit()
    fail("expected IoError after MockDriver::close")
  } catch {
    @trait.IoError::IoError(kind~, ..) =>
      assert_eq(kind, @trait.ErrorKind::InvalidInput)
    err => raise err
  }
}
