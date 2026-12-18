///|
async fn mac_read_all(t : &@trait.Transport) -> Bytes {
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
test "macos topology, P/E cores, QoS/affinity pin, and clock" {
  if !@mac.is_host() {
    return
  }
  let topo = @mac.MacTopology::probe()
  let cpus = topo.allowed_cpus()
  assert_true(cpus.length() >= 1)
  assert_true(@mac.cpu_count() >= 1)
  let topo_trait = topo as &@trait.Topology
  let picked = topo_trait.select_cores(1, PerfCoreFirst)
  assert_eq(picked.length(), 1)
  assert_true(topo.pin_current(picked[0]))
  assert_true(topo.pin_verify(picked[0].id))

  let clk = @mac.MacClock::new()
  let t0 = clk.mono_now_ns()
  let t1 = clk.mono_now_ns()
  assert_true(t1 >= t0)
  assert_true(clk.wall_now_ms() > 0L)
}

///|
test "macos kqueue driver: remote wake, tcp echo, timeout, and cancellation" {
  if !@mac.is_host() {
    return
  }
  let plat = @mac.MacPlatform::new()
  let drv = @mac.MacDriver::new(@trait.DriverCfg::default())
  let driver = drv as &@trait.IoDriver
  assert_eq(driver.platform_desc().os_name, "macos")
  assert_eq(driver.cap().reactor, @trait.ReactorKind::Kqueue)

  // RemoteWake from C pthread via EVFILT_USER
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
            assert_eq(req, b"hello-kqueue")
            conn.write(b"reply-kqueue")
            conn.close()
          }
          None => fail("expected connection")
        }
        let timed_out = @exec.with_timeout_opt(20, () => listener.accept())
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
        client.write(b"hello-kqueue")
        let resp = mac_read_all(client)
        assert_eq(resp, b"reply-kqueue")
        client.close()
      }
    }
  })

  // Test poll_fd readiness on listening socket (EVFILT_READ before accept)
  let l2 = @mac.MacTcpListener::bind(
    drv,
    "127.0.0.1",
    0,
    @trait.SockCfg::default(),
  )
  let p2 = l2.local_port()
  let d2 = @mac.MacDialer::new(drv)
  @exec.run_with_driver(driver, () => {
    @exec.with_task_group() <| tg => {
      tg.spawn_bg() <| () => {
        let rev = drv.poll_fd(l2.raw_fd(), 1)
        assert_true((rev & 1) != 0)
        match l2.accept() {
          Some((c, _)) => {
            c.write(b"mac-poll")
            c.close()
          }
          None => fail("expected poll_fd connection")
        }
        l2.close()
      }
      tg.spawn_bg() <| () => {
        @exec.sleep(5)
        let c = d2.dial(
          "127.0.0.1",
          p2,
          tls=Off,
          tls_config=@trait.TlsConfig::default(),
        )
        assert_eq(mac_read_all(c), b"mac-poll")
        c.close()
      }
    }
  })

  assert_eq(drv.in_flight_count(), 0)
  driver.close()
}

///|
test "regression: cancelled immediate accept does not leak fd" {
  if !@mac.is_host() {
    return
  }
  let drv = @mac.MacDriver::new(@trait.DriverCfg::default())
  let driver = drv as &@trait.IoDriver
  let plat = @mac.MacPlatform::new()
  let listener = plat.listen_tcp(
    driver,
    "127.0.0.1",
    0,
    @trait.SockCfg::default(),
  )
  let port = listener.local_port()
  let dialer = plat.new_dialer(driver)

  let mut p1_fd = -1
  let mut p2_fd = -1
  @exec.run_with_driver(driver, () => {
    for _ in 0..<10 {
      let cli = dialer.dial(
        "127.0.0.1",
        port,
        tls=Off,
        tls_config=@trait.TlsConfig::default(),
      )
      @exec.sleep(1)
      @exec.with_task_group() <| tg => {
        let t1 = tg.spawn(() => {
          match listener.accept() {
            Some((c, _)) => c.close()
            None => ()
          }
        })
        tg.spawn_bg(() => t1.cancel())
      }
      cli.close()
    }
    let p1 = @mac.MacTcpListener::bind(
      drv,
      "127.0.0.1",
      0,
      @trait.SockCfg::default(),
    )
    let p2 = @mac.MacTcpListener::bind(
      drv,
      "127.0.0.1",
      0,
      @trait.SockCfg::default(),
    )
    p1_fd = p1.raw_fd()
    p2_fd = p2.raw_fd()
    (p1 as &@trait.Listener).close()
    (p2 as &@trait.Listener).close()
  })

  listener.close()
  driver.close()
  assert_eq(p2_fd, p1_fd + 1)
}
