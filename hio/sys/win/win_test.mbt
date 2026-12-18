///|
async fn win_read_all(t : &@trait.Transport) -> Bytes {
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
test "windows topology, CPU pinning, and QPC clock" {
  if !@win.is_host() {
    return
  }
  let topo = @win.WinTopology::probe()
  let cpus = topo.allowed_cpus()
  assert_true(cpus.length() >= 1)
  assert_true(@win.cpu_count() >= 1)
  let topo_trait = topo as &@trait.Topology
  let picked = topo_trait.select_cores(1, PerfCoreFirst)
  assert_eq(picked.length(), 1)
  assert_true(topo.pin_current(picked[0]))
  assert_true(topo.pin_verify(picked[0].id))

  let clk = @win.WinClock::new()
  let t0 = clk.mono_now_ns()
  let t1 = clk.mono_now_ns()
  assert_true(t1 >= t0)
  assert_true(clk.wall_now_ms() > 0L)
}

///|
test "windows IOCP driver: remote wake, tcp echo, timeout, and CancelIoEx safety" {
  if !@win.is_host() {
    return
  }
  let plat = @win.WinPlatform::new()
  let drv = @win.WinDriver::new(@trait.DriverCfg::default())
  let driver = drv as &@trait.IoDriver
  assert_eq(driver.platform_desc().os_name, "windows")
  assert_eq(driver.cap().reactor, @trait.ReactorKind::Iocp)

  // Test RemoteWake from Windows worker thread via PostQueuedCompletionStatus
  let _ = driver.wake_handle()
  assert_true(drv.spawn_wake_test_thread(10))
  let _ = driver.submit_wait(-1)

  let listener = plat.listen_tcp(
    driver,
    "127.0.0.1",
    0,
    @trait.SockCfg::default(),
  )
  let port = listener.local_port()
  assert_true(port > 0)
  let dialer = plat.new_dialer(driver)

  @exec.run_with_driver(driver, () => {
    @exec.with_task_group() <| tg => {
      tg.spawn_bg() <| () => {
        match listener.accept() {
          Some((conn, peer)) => {
            assert_true(peer.length() > 0)
            let req = conn.read().unwrap()
            assert_eq(req, b"ping-iocp")
            conn.write(b"pong-iocp")
            conn.close()
          }
          None => fail("expected IOCP connection")
        }
        // Second accept cancelled via CancelIoEx while in-flight
        let timed_out = @exec.with_timeout_opt(25, () => listener.accept())
        assert_true(timed_out is None)
        listener.close()
      }

      tg.spawn_bg() <| () => {
        let client = dialer.dial(
          "127.0.0.1",
          port,
          tls=Off,
          tls_config=@trait.TlsConfig::default(),
        )
        client.write(b"ping-iocp")
        let resp = win_read_all(client)
        assert_eq(resp, b"pong-iocp")
        client.close()
      }
    }
  })

  // Cancelled OVERLAPPED slot must be reaped cleanly without leaking or premature free
  let _ = driver.submit_wait(15)
  assert_eq(drv.in_flight_count(), 0)
  assert_eq(drv.leaked_slot_count(), 0)
  driver.close()
}
