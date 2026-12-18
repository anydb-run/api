///|
test "hio/sys topology probe, cpu_count, select_cores, and pin_current_cpu" {
  let topo = @sys.probe_topology()
  let cpus = topo.allowed_cpus()
  assert_true(cpus.length() >= 1)
  assert_true(@sys.cpu_count() >= 1)

  let perf_picked = topo.select_cores(2, PerfCoreFirst)
  assert_true(perf_picked.length() >= 1)
  assert_true(perf_picked.length() <= cpus.length())

  let auto_picked = topo.select_cores(2, Auto)
  assert_true(auto_picked.length() >= 1)
  assert_true(auto_picked.length() <= cpus.length())

  let first_id = cpus[0].id
  let pin_picked = topo.select_cores(2, PinList([99999, first_id, first_id]))
  assert_eq(pin_picked.map(c => c.id), [first_id])

  assert_true(@sys.pin_current_cpu(first_id))
  assert_true(topo.pin_current(cpus[0]))
  let _ = topo.pin_verify(cpus[0].id)
}

///|
test "hio/sys RuntimeBuilder with custom &@trait.Platform runs without OS #cfg" {
  // Invalid DriverCfg is rejected at build time.
  try {
    let _ = @sys.RuntimeBuilder::new()
      .with_platform(@mock.MockPlatform::new() as &@trait.Platform)
      .with_driver_cfg({ ..@trait.DriverCfg::default(), sq_cap: 0, })
      .build()
    fail("expected invalid DriverCfg to fail")
  } catch {
    @trait.IoError::IoError(kind~, ..) =>
      assert_eq(kind, @trait.ErrorKind::InvalidInput)
    err => raise err
  }

  let custom_plat = @mock.MockPlatform::new(desc={
      os_name: "openharmony",
      arch: "aarch64",
      reactor: Custom("harmony-mock"),
      version: "5.0",
    })
    as &@trait.Platform

  let rt = @sys.RuntimeBuilder::new()
    .with_platform(custom_plat)
    .with_driver_cfg(@trait.DriverCfg::default())
    .with_placement(Auto)
    .with_pin_cpu(true)
    .build()

  assert_eq(
    rt.platform().desc().reactor,
    @trait.ReactorKind::Custom("harmony-mock"),
  )
  assert_eq(rt.placement(), @trait.Placement::Auto)
  assert_true(rt.topology().allowed_cpus().length() >= 1)
  assert_eq(rt.driver().platform_desc().reactor, Custom("harmony-mock"))

  let listener = rt.listen_tcp("127.0.0.1", 0)
  let port = listener.local_port()
  assert_true(port > 0)
  let dialer = rt.dialer()

  rt.run(() => {
    @exec.with_task_group() <| tg => {
      tg.spawn_bg() <| () => {
        match listener.accept() {
          Some((conn, _)) => {
            assert_eq(conn.read(), Some(b"ping-custom"))
            conn.write(b"pong-custom")
            conn.close()
          }
          None => fail("expected mock connection")
        }
        listener.close()
      }
      tg.spawn_bg() <| () => {
        let cli = dialer.dial(
          "127.0.0.1",
          port,
          tls=Off,
          tls_config=@trait.TlsConfig::default(),
        )
        cli.write(b"ping-custom")
        assert_eq(sys_read_all(cli), b"pong-custom")
        cli.close()
      }
    }
  })

  rt.close()
  let rejected = try {
    rt.run(() => ())
    false
  } catch {
    _ => true
  }
  assert_true(rejected)
}

///|
test "hio/sys native default_platform concurrent TCP echo, timeout, and cancellation" {
  let rt = @sys.RuntimeBuilder::new()
    .with_platform(@sys.default_platform())
    .with_placement(PerfCoreFirst)
    .build()
  defer rt.close()

  let listener = rt.listen_tcp("127.0.0.1", 0)
  let port = listener.local_port()
  assert_true(port > 0)
  let dialer = rt.dialer()

  rt.run(() => {
    @exec.with_task_group() <| tg => {
      // Server accept loop: handles 2 echo clients, then parks on accept until cancelled
      tg.spawn_bg(no_wait=true, () => {
        for ;; {
          match listener.accept() {
            Some((conn, peer)) => {
              assert_true(peer != "")
              tg.spawn_bg() <| () => {
                defer conn.close()
                while conn.read() is Some(chunk) {
                  conn.write(chunk)
                }
              }
            }
            None => break
          }
        }
      })

      async fn connect() -> &@trait.Transport {
        dialer.dial(
          "127.0.0.1",
          port,
          tls=Off,
          tls_config=@trait.TlsConfig::default(),
        )
      }

      // TCP may split or coalesce any of the writes.
      async fn echo(parts : Array[Bytes], expected : Bytes) -> Unit {
        let c = connect()
        for part in parts {
          c.write(part)
        }
        let received = Buffer()
        while received.length() < expected.length() {
          received.write_bytesview(c.read().unwrap())
        }
        c.close()
        assert_true(c.is_closed())
        assert_eq(received.to_bytes(), expected)
      }
      ignore(
        @exec.join2(() => echo([b"alpha-", b"beta"], b"alpha-beta"), () => {
          echo([b"gamma-delta"], b"gamma-delta")
        }),
      )

      // The echo server stays idle until the first write.
      let c_stall = connect()
      let stall_res = @exec.with_timeout_opt(15, () => c_stall.read())
      assert_eq(stall_res, None)
      c_stall.close()

      // Terminate group while server accept loop is parked to exercise in-flight accept cancellation
      tg.return_immediately()
    }
    listener.close()
  })
}

///|
test "hio/sys DrainTracker wait_conn_slot, drain_cond, and wait_drained" {
  @sys.run(platform=@mock.MockPlatform::new() as &@trait.Platform, () => {
    let dt = @sys.DrainTracker()
    assert_true(dt.wait_drained(10))
    assert_true(dt.is_draining())

    // Fresh tracker exercises wait_conn_slot gating and drain_cond notification
    let dt2 = @sys.DrainTracker()
    dt2.on_conn_open()
    dt2.on_req_start()
    assert_eq(dt2.active_conns(), 1)
    assert_eq(dt2.in_flight_reqs(), 1)

    let mut slot_acquired = false
    let mut trigger_woke = false
    @exec.with_task_group() <| tg => {
      tg.spawn_bg() <| () => {
        dt2.wait_conn_slot(1)
        slot_acquired = true
      }
      tg.spawn_bg() <| () => {
        dt2.drain_cond().wait()
        trigger_woke = true
      }
      tg.spawn_bg() <| () => {
        @exec.sleep(10)
        assert_true(!slot_acquired)
        dt2.on_req_end()
        dt2.on_conn_close()
        @exec.sleep(5)
        assert_true(slot_acquired)
        assert_true(dt2.wait_drained(200))
      }
    }
    assert_true(trigger_woke)
    assert_eq(dt2.active_conns(), 0)
    assert_eq(dt2.in_flight_reqs(), 0)
  })
}

///|
#cfg(not(platform="windows"))
test "hio/sys FdListener + HandoffServer/HandoffClient serves traffic on transferred fd" {
  let uds_path = "/tmp/hio_sys_acc_handoff_\{@time.mono_ms()}.sock"
  let srv = match @sys.HandoffServer::bind(uds_path) {
    Some(s) => s
    None => fail("HandoffServer::bind failed")
  }
  let orig_fl = @sys.FdListener::bind("127.0.0.1", 0)
  let bound_port = orig_fl.local_port()
  assert_true(bound_port > 0)

  let rt = @sys.RuntimeBuilder::new().build()
  defer rt.close()
  let dialer = rt.dialer()

  rt.run(() => {
    @exec.with_task_group() <| tg => {
      tg.spawn_bg() <| () => {
        assert_true(srv.wait_handoff(orig_fl.raw_fd()))
        srv.close()
        orig_fl.close()
      }
      tg.spawn_bg() <| () => {
        match @sys.HandoffClient::recv_listener(uds_path) {
          Some((handed_fl, hc)) => {
            assert_eq(handed_fl.local_port(), bound_port)
            hc.send_ack()
            // Serve a real TCP echo on the handed-off FdListener
            tg.spawn_bg() <| () => {
              match (handed_fl as &@trait.Listener).accept() {
                Some((conn, _)) => {
                  assert_eq(conn.read(), Some(b"handoff-ping"))
                  conn.write(b"handoff-pong")
                  conn.close()
                }
                None => fail("expected connection on handed-off FdListener")
              }
              handed_fl.close()
            }
            let cli = dialer.dial(
              "127.0.0.1",
              bound_port,
              tls=Off,
              tls_config=@trait.TlsConfig::default(),
            )
            cli.write(b"handoff-ping")
            assert_eq(sys_read_all(cli), b"handoff-pong")
            cli.close()
          }
          None => fail("HandoffClient::recv_listener failed")
        }
      }
    }
  })
}
