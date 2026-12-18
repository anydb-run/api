///|
async fn sys_read_all(t : &@trait.Transport) -> Bytes {
  let out = Buffer()
  while t.read() is Some(chunk) {
    out.write_bytesview(chunk)
  }
  out.to_bytes()
}

///|
test "default_platform and DriverHooks TCP echo" {
  let plat = @sys.default_platform()
  let desc = plat.desc()
  assert_true(
    desc.os_name == "linux" ||
    desc.os_name == "macos" ||
    desc.os_name == "windows",
  )

  let rt = @sys.RuntimeBuilder::new()
    .with_pin_cpu(true)
    .with_placement(PerfCoreFirst)
    .build()
  defer rt.close()

  let listener = rt.listen_tcp("127.0.0.1", 0)
  let port = listener.local_port()
  assert_true(port > 0)

  assert_true(!@exec.is_hio_loop_active())
  assert_true(@exec.driver_hooks() is None)

  rt.run(() => {
    assert_true(@exec.is_hio_loop_active())
    assert_true(@sys.active_driver() is Some(_))
    assert_true(@sys.active_platform() is Some(_))

    // Verify DriverHooks integration (as used by hio/net in M3)
    let hooks = match @exec.driver_hooks() {
      Some(h) => h
      None => fail("expected DriverHooks registered inside @sys.run")
    }
    assert_true((hooks.is_active)())

    @exec.with_task_group() <| tg => {
      tg.spawn_bg() <| () => {
        match listener.accept() {
          Some((conn, _)) => {
            let req = conn.read().unwrap()
            assert_eq(req, b"via-hooks")
            conn.write(b"ok-hooks")
            conn.close()
          }
          None => fail("expected connection")
        }
        listener.close()
      }

      tg.spawn_bg() <| () => {
        let client = (hooks.dial)(
          "127.0.0.1",
          port,
          @trait.TlsMode::Off,
          @trait.TlsConfig::default(),
        )
        client.write(b"via-hooks")
        let resp = sys_read_all(client)
        assert_eq(resp, b"ok-hooks")
        client.close()
      }
    }
  })

  assert_true(!@exec.is_hio_loop_active())
  assert_true(@exec.driver_hooks() is None)
}

///|
test "DrainTracker graceful drain and timeout" {
  @sys.run(platform=@mock.MockPlatform::new() as &@trait.Platform, () => {
    let dt = @sys.DrainTracker()
    assert_true(!dt.is_draining())
    dt.on_conn_open()
    dt.on_req_start()
    assert_eq(dt.active_conns(), 1)
    assert_eq(dt.in_flight_reqs(), 1)

    let timed_out = dt.wait_drained(10)
    assert_true(!timed_out)
    assert_true(dt.is_draining())

    @exec.with_task_group() <| tg => {
      tg.spawn_bg() <| () => {
        @exec.sleep(10)
        dt.on_req_end()
        dt.on_conn_close()
      }
      assert_true(dt.wait_drained(500))
    }
    assert_eq(dt.active_conns(), 0)
    assert_eq(dt.in_flight_reqs(), 0)
  })
}

///|
test "run_workers single and multi-process CPU-pinned workers" {
  let mut ran_single = false
  @sys.run_workers("127.0.0.1", 0, workers=1, (listener, idx, _cpu) => {
    assert_eq(idx, 0)
    assert_true(listener.local_port() > 0)
    ran_single = true
  })
  assert_true(ran_single)

  // Multi-process workers (fork on POSIX, CreateProcessW on Windows)
  @sys.run_workers(
    "127.0.0.1",
    0,
    workers=2,
    sock_cfg={ ..@trait.SockCfg::default(), reuse_port: true, },
    (listener, idx, cpu) => {
      assert_true(idx == 0 || idx == 1)
      assert_true(cpu.id >= 0)
      assert_true(listener.local_port() > 0)
    },
  )
}

///|
priv struct TrackingMockPlatform {
  inner : @mock.MockPlatform
  mut last_drv : @mock.MockDriver?
}

///|
impl @trait.Platform for TrackingMockPlatform with fn desc(self) {
  self.inner.desc()
}

///|
impl @trait.Platform for TrackingMockPlatform with fn probe_topo(self) {
  self.inner.probe_topo()
}

///|
impl @trait.Platform for TrackingMockPlatform with fn new_driver(self, _cfg) {
  let d = @mock.MockDriver::new()
  self.last_drv = Some(d)
  d as &@trait.IoDriver
}

///|
impl @trait.Platform for TrackingMockPlatform with fn new_dialer(self, _driver) {
  ignore(self)
  @mock.MockDialer::MockDialer((_, _, _, _) => @mock.mock_pipe().0)
  as &@trait.Dialer
}

///|
impl @trait.Platform for TrackingMockPlatform with fn listen_tcp(
  self,
  driver,
  host,
  port,
  cfg,
) {
  self.inner.listen_tcp(driver, host, port, cfg)
}

///|
test "wait_signal does not spin when raced or cancelled on MockDriver" {
  let plat = { inner: @mock.MockPlatform::new(), last_drv: None, }
  @sys.run(platform=plat as &@trait.Platform, () => {
    let mut waited_completed = false
    @exec.with_task_group() <| tg => {
      tg.spawn_bg(no_wait=true, allow_failure=true, () => {
        ignore(@sys.wait_signal())
        waited_completed = true
      })
      @exec.sleep(500)
    }
    assert_true(!waited_completed)
    match plat.last_drv {
      Some(d) => assert_true(d.wait_count() <= 4)
      None => fail("expected MockDriver")
    }
  })
}
