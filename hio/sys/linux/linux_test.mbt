///|
async fn linux_read_all(t : &@trait.Transport) -> Bytes {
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
test "linux topology, CPU pinning, clock, and kTLS probe" {
  if !@linux.is_host() {
    return
  }
  let topo = @linux.LinuxTopology::probe()
  let cpus = topo.allowed_cpus()
  assert_true(cpus.length() >= 1)
  assert_true(@linux.cpu_count() >= 1)
  let topo_trait = topo as &@trait.Topology
  let picked = topo_trait.select_cores(1, PerfCoreFirst)
  assert_eq(picked.length(), 1)
  assert_true(topo.pin_current(picked[0]))
  assert_true(topo.pin_verify(picked[0].id))

  let clk = @linux.LinuxClock::new()
  let t0 = clk.mono_now_ns()
  let t1 = clk.mono_now_ns()
  assert_true(t1 >= t0)
  assert_true(clk.wall_now_ms() > 0L)

  // Probe returns cleanly without panic regardless of module availability
  let _ = @linux.ktls_probe()
}

///|
test "linux io_uring driver: tcp echo, timeout, cancellation safety, and remote wake" {
  if !@linux.is_host() {
    return
  }
  let plat = @linux.LinuxPlatform::new(backend=Auto)
  let drv = @linux.LinuxDriver::new(
    @trait.DriverCfg::default(),
    backend=IoUring,
  )
  let driver = drv as &@trait.IoDriver
  assert_eq(driver.platform_desc().os_name, "linux")
  assert_eq(driver.cap().reactor, @trait.ReactorKind::IoUring)

  // Test RemoteWake from foreign C thread
  let _ = driver.wake_handle()
  assert_true(drv.spawn_wake_test_thread(10))
  let _ = driver.submit_wait(-1)

  // Test TCP echo + timeout + cancellation safety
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
      // Server accepts one client, echoes, then tries a second accept that gets cancelled
      tg.spawn_bg() <| () => {
        match listener.accept() {
          Some((conn, _peer)) => {
            let msg = conn.read().unwrap()
            assert_eq(msg, b"ping-uring")
            conn.write(b"pong-uring")
            conn.close()
          }
          None => fail("expected client connection")
        }
        // Second accept will block and be cancelled via timeout
        let timed_out = @exec.with_timeout_opt(20, () => listener.accept())
        assert_true(timed_out is None)
        listener.close()
      }

      // Client
      tg.spawn_bg() <| () => {
        let client = dialer.dial(
          "127.0.0.1",
          port,
          tls=Off,
          tls_config=@trait.TlsConfig::default(),
        )
        client.write(b"ping-uring")
        let resp = linux_read_all(client)
        assert_eq(resp, b"pong-uring")
        client.close()
      }
    }
  })

  // Test poll_fd readiness on listening socket (POLLIN before accept)
  let l2 = @linux.LinuxTcpListener::bind(
    drv,
    "127.0.0.1",
    0,
    @trait.SockCfg::default(),
  )
  let p2 = l2.local_port()
  let d2 = @linux.LinuxDialer::new(drv)
  @exec.run_with_driver(driver, () => {
    @exec.with_task_group() <| tg => {
      tg.spawn_bg() <| () => {
        let rev = drv.poll_fd(l2.raw_fd(), 1)
        assert_true((rev & 1) != 0)
        match l2.accept() {
          Some((c, _)) => {
            c.write(b"poll-ready")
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
        assert_eq(linux_read_all(c), b"poll-ready")
        c.close()
      }
    }
  })

  // Cancelled accept CQE must be reaped cleanly without leaking slots or UAF
  let _ = driver.submit_wait(10)
  assert_eq(drv.in_flight_count(), 0)
  assert_eq(drv.leaked_slot_count(), 0)
  driver.close()
}

///|
test "linux epoll fallback and SqPoll graceful EPERM handling" {
  if !@linux.is_host() {
    return
  }
  // Explicit epoll fallback
  let epoll_drv = @linux.LinuxDriver::new(
    @trait.DriverCfg::default(),
    backend=Epoll,
  )
  let epoll_driver = epoll_drv as &@trait.IoDriver
  assert_eq(epoll_driver.cap().reactor, @trait.ReactorKind::Epoll)

  let plat_ep = @linux.LinuxPlatform::new(backend=Epoll)
  let listener = plat_ep.listen_tcp(
    epoll_driver,
    "127.0.0.1",
    0,
    @trait.SockCfg::default(),
  )
  let port = listener.local_port()
  let dialer = plat_ep.new_dialer(epoll_driver)

  @exec.run_with_driver(epoll_driver, () => {
    @exec.with_task_group() <| tg => {
      tg.spawn_bg() <| () => {
        match listener.accept() {
          Some((conn, _)) => {
            let b = conn.read().unwrap()
            conn.write(b)
            conn.close()
          }
          None => fail("expected epoll connection")
        }
        listener.close()
      }
      tg.spawn_bg() <| () => {
        let c = dialer.dial(
          "127.0.0.1",
          port,
          tls=Off,
          tls_config=@trait.TlsConfig::default(),
        )
        c.write(b"epoll-ok")
        assert_eq(linux_read_all(c), b"epoll-ok")
        c.close()
      }
    }
  })
  assert_eq(epoll_drv.in_flight_count(), 0)
  epoll_driver.close()

  // SqPoll must handle unprivileged EPERM gracefully without crashing
  let sqpoll_cfg : @trait.DriverCfg = {
    ..@trait.DriverCfg::default(),
    poll_mode: SqPoll(idle_us=1000),
  }
  let sq_drv = @linux.LinuxDriver::new(sqpoll_cfg, backend=IoUring)
  sq_drv.close()
}

///|
test "regression: io_uring cancelled accept does not eat subsequent connection" {
  if !@linux.is_host() {
    return
  }
  let drv = @linux.LinuxDriver::new(
    @trait.DriverCfg::default(),
    backend=IoUring,
  )
  let driver = drv as &@trait.IoDriver
  let plat = @linux.LinuxPlatform::new(backend=IoUring)
  let listener = plat.listen_tcp(
    driver,
    "127.0.0.1",
    0,
    @trait.SockCfg::default(),
  )
  let port = listener.local_port()
  let dialer = plat.new_dialer(driver)

  let mut echo_ok : Bytes? = None
  @exec.run_with_driver(driver, () => {
    for _ in 0..<20 {
      assert_true(@exec.with_timeout_opt(0, () => listener.accept()) is None)
      assert_true(@exec.with_timeout_opt(1, () => listener.accept()) is None)
    }
    echo_ok = @exec.with_timeout_opt(1000, () => {
      let mut got = b""
      @exec.with_task_group() <| tg => {
        tg.spawn_bg() <| () => {
          match listener.accept() {
            Some((c, _)) => {
              let msg = c.read().unwrap()
              c.write(msg)
              c.close()
            }
            None => fail("expected connection")
          }
        }
        tg.spawn_bg() <| () => {
          let cli = dialer.dial(
            "127.0.0.1",
            port,
            tls=Off,
            tls_config=@trait.TlsConfig::default(),
          )
          cli.write(b"after-cancel")
          got = linux_read_all(cli)
          cli.close()
        }
      }
      got
    })
  })

  listener.close()
  let _ = driver.submit_wait(20)
  driver.close()
  assert_eq(echo_ok, Some(b"after-cancel"))
}
