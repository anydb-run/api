///|
async fn net_acc_read_all(t : &@net.Transport) -> Bytes {
  let out = Buffer()
  while t.read() is Some(chunk) {
    out.write_bytesview(chunk)
  }
  out.to_bytes()
}

///|
async fn run_cross_target_mock_pipe_and_dialer_acceptance() -> Unit {
  // 1) mock_pipe echo, half-close EOF, and write-after-close error
  let (a, b) = @net.mock_pipe()
  @exec.with_task_group() <| tg => {
    tg.spawn_bg() <| () => {
      assert_eq(b.read(), Some(b"chunk-1"))
      assert_eq(b.read(), Some(b"chunk-2"))
      b.write(b"echo-1")
      b.write(b"echo-2")
      b.close()
      assert_true(b.is_closed())
      let mut write_closed = false
      b.write(b"after-close") catch {
        @net.NetError::Closed => write_closed = true
        err => raise err
      }
      assert_true(write_closed)
    }
    tg.spawn_bg() <| () => {
      a.write(b"chunk-1")
      a.write(b"chunk-2")
      assert_eq(net_acc_read_all(a), b"echo-1echo-2")
      assert_eq(a.read(), None)
      a.close()
    }
  }

  // 2) Custom @net.Dialer passed to @net.dial & @net.dial_budget (success + timeout mapping)
  let fast_dialer = @mock.MockDialer((host, port, _tls, _cfg) => {
      assert_eq(host, "mock.local")
      assert_eq(port, 443)
      let (p1, p2) = @mock.mock_pipe()
      p2.close()
      p1
    })
    as &@net.Dialer

  let (tr, rem) = @net.dial_budget(
    "mock.local",
    443,
    tls=Off,
    timeout_ms=1000,
    dialer=Some(fast_dialer),
  )
  assert_true(rem >= 0 && rem <= 1000)
  tr.close()

  let slow_dialer = @mock.MockDialer((_host, _port, _tls, _cfg) => {
      @exec.sleep(100)
      let (p1, _p2) = @mock.mock_pipe()
      p1
    })
    as &@net.Dialer
  let mut timed_out = false
  try {
    let _ = @net.dial("slow.local", 80, timeout_ms=10, dialer=Some(slow_dialer))
  } catch {
    @net.NetError::ConnectFailed(_) => timed_out = true
    err => raise err
  }
  assert_true(timed_out)
}

///|
test "hio/net cross-target mock_pipe and dialer acceptance via run_with_driver" {
  let drv = @mock.MockDriver::new()
  @exec.run_with_driver(drv as &@trait.IoDriver, () => {
    run_cross_target_mock_pipe_and_dialer_acceptance()
  })
}

///|
#cfg(target="native")
async fn run_native_net_loopback_suite(listener : &@net.Listener) -> Unit {
  let (srv_cfg, ca_pem) = @tls.generate_test_server_cfg(
    "_build/hio_net_acc",
    common_name="localhost",
  ).unwrap()
  let acceptor = @tls.CertStore::open(srv_cfg)
  let timed_out : @exec.Waiter[Unit] = @exec.Waiter()
  let port = listener.local_port()
  assert_true(port > 0)
  let cli_cfg : @net.TlsConfig = {
    ..@net.TlsConfig::default(),
    verify: true,
    ca_pem_path: Some(ca_pem),
    server_name: Some("localhost"),
  }

  @exec.with_task_group() <| tg => {
    tg.spawn_bg() <| () => {
      // 1) Plaintext echo + EOF
      let (c1, _) = listener.accept().unwrap()
      assert_eq(c1.read(), Some(b"net-plain"))
      c1.write(b"net-plain-ack")
      c1.close()

      // 2) TlsMode::On loopback
      let (c2, _) = listener.accept().unwrap()
      let s2 = acceptor.accept_tls(c2)
      assert_eq(s2.read(), Some(b"net-tls"))
      s2.write(b"net-tls-ack")
      s2.close()

      let (raw, _) = listener.accept().unwrap()
      assert_eq(raw.read(), Some(b"STARTTLS"))
      raw.write(b"READY")
      let upgraded = acceptor.accept_tls(raw)
      assert_eq(upgraded.read(), Some(b"upgraded"))
      upgraded.write(b"ack")
      upgraded.close()

      // Keep the handshake pending until the client observes its timeout.
      let (stalled, _) = listener.accept().unwrap()
      timed_out.wait()
      stalled.close()
    }

    tg.spawn_bg() <| () => {
      let t1 = @net.dial("127.0.0.1", port, timeout_ms=5000)
      t1.write(b"net-plain")
      assert_eq(net_acc_read_all(t1), b"net-plain-ack")
      t1.close()

      let (t2, rem) = @net.dial_budget(
        "127.0.0.1",
        port,
        tls=On,
        tls_config=cli_cfg,
        timeout_ms=5000,
      )
      assert_true(rem > 0)
      t2.write(b"net-tls")
      assert_eq(net_acc_read_all(t2), b"net-tls-ack")
      t2.close()

      let raw = @net.dial("127.0.0.1", port, tls=StartTls, tls_config=cli_cfg)
      raw.write(b"STARTTLS")
      assert_eq(raw.read(), Some(b"READY"))
      raw.start_tls(host="localhost", tls_config=cli_cfg)
      raw.write(b"upgraded")
      assert_eq(net_acc_read_all(raw), b"ack")
      raw.close()

      // Short timeout on stalled TLS handshake maps to ConnectFailed
      let mut tls_timed_out = false
      try {
        let _ = @net.dial(
          "127.0.0.1",
          port,
          tls=On,
          tls_config=cli_cfg,
          timeout_ms=15,
        )
      } catch {
        @net.NetError::ConnectFailed(_) => tls_timed_out = true
        err => raise err
      }
      timed_out.resolve(())
      assert_true(tls_timed_out)

      // Invalid port raises NetError before network I/O
      let mut invalid_err = false
      try {
        let _ = @net.dial("127.0.0.1", 0, timeout_ms=500)
      } catch {
        @net.NetError::InvalidAddress(_) | @net.NetError::ConnectFailed(_) =>
          invalid_err = true
        err => raise err
      }
      assert_true(invalid_err)
    }
  }
}

///|
#cfg(target="native")
test "hio/net native loopback dial + TLS + STARTTLS + timeout/error inside @sys.run" {
  @sys.run(() => {
    let listener = @native.listen_tcp("127.0.0.1", 0)
    defer listener.close()
    run_native_net_loopback_suite(listener)
  })
}
