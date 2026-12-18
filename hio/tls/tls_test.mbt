///|
fn run_mock_tls(body : async (@exec.TaskGroup) -> Unit) -> Unit raise {
  @exec.run_test(() => @exec.with_task_group(body))
}

///|
async fn tls_read_all(t : &@trait.Transport, until? : Int32) -> Bytes {
  let out = Buffer()
  for ;; {
    if until is Some(n) && out.length() >= n {
      break
    }
    guard t.read() is Some(chunk) else { break }
    out.write_bytesview(chunk)
  }
  out.to_bytes()
}

///|
test "TLS rejects an empty CA path and a closed transport before negotiation" {
  let (client, server) = @mock.mock_pipe()
  @exec.run_test() <| () => {
    let rejected = try {
      ignore(
        @tls.wrap_client(client, host="localhost", config={
          ..@trait.TlsConfig::default(),
          ca_pem_path: Some(""),
        }),
      )
      false
    } catch {
      @trait.NetError::TlsError(_) => true
      err => raise err
    }
    assert_true(rejected)
    client.close()
    let closed = try {
      ignore(@tls.wrap_client(client, host="localhost"))
      false
    } catch {
      @trait.NetError::Closed => true
      err => raise err
    }
    assert_true(closed)
    server.close()
  }
}

///|
test "hio/tls @sys.run loopback TLS with auto-registered sys upgrader + force_software_tls" {
  let _ = @tls.ktls_probe()
  let (srv_cfg, ca_pem) = @tls.generate_test_server_cfg(
    "_build/hio_tls_loop",
    common_name="localhost",
  ).unwrap()

  for force_sw in [false, true] {
    @sys.run(() => {
      let acceptor = @tls.CertStore::open({
        ..srv_cfg,
        force_software_tls: force_sw,
      })
      let drv = @sys.active_driver().unwrap()
      let plat = @sys.active_platform().unwrap()
      let listener = plat.listen_tcp(
        drv,
        "127.0.0.1",
        0,
        @trait.SockCfg::default(),
      )
      let port = listener.local_port()
      assert_true(port > 0)
      let hooks = @exec.driver_hooks().unwrap()

      @exec.with_task_group() <| tg => {
        tg.spawn_bg() <| () => {
          match listener.accept() {
            Some((conn, _)) => {
              let srv = acceptor.accept_tls(conn)
              let msg = srv.read().unwrap()
              assert_eq(msg, b"sys-upgrader-ping")
              srv.write(b"sys-upgrader-pong")
              srv.close()
            }
            None => fail("expected connection")
          }
          listener.close()
        }
        tg.spawn_bg() <| () => {
          let cli = (hooks.dial)("127.0.0.1", port, @trait.TlsMode::On, {
            server_name: Some("localhost"),
            verify: true,
            ca_pem_path: Some(ca_pem),
            allow_ktls: true,
            force_software_tls: force_sw,
          })
          cli.write(b"sys-upgrader-ping")
          assert_eq(tls_read_all(cli), b"sys-upgrader-pong")
          cli.close()
        }
      }
    })
  }
}

///|
test "hio/tls @sys.run loopback TLS handshake, large stream, EOF, and verification failure" {
  let (srv_cfg, ca_pem) = @tls.generate_test_server_cfg(
    "_build/hio_tls_acc_sys",
    common_name="localhost",
  ).unwrap()
  let payload = Bytes::make(24576, b'H')

  for force_sw in [false, true] {
    @sys.run(() => {
      let acceptor = @tls.CertStore::open({
        ..srv_cfg,
        force_software_tls: force_sw,
      })
      let drv = @sys.active_driver().unwrap()
      let plat = @sys.active_platform().unwrap()
      let listener = plat.listen_tcp(
        drv,
        "127.0.0.1",
        0,
        @trait.SockCfg::default(),
      )
      let port = listener.local_port()
      assert_true(port > 0)
      let dialer = plat.new_dialer(drv)

      @exec.with_task_group() <| tg => {
        tg.spawn_bg() <| () => {
          let (raw_s, _) = listener.accept().unwrap()
          let tls_s = acceptor.accept(raw_s)
          assert_eq(tls_read_all(tls_s, until=payload.length()), payload)
          tls_s.write(b"srv-part-1:")
          tls_s.write(b"srv-part-2")
          tls_s.close()

          let (raw_bad, _) = listener.accept().unwrap()
          let _ = acceptor.accept_tls(raw_bad) catch {
            _ => {
              raw_bad.close()
              raw_bad
            }
          }
          raw_bad.close()
          listener.close()
        }

        tg.spawn_bg() <| () => {
          let cli_raw = dialer.dial(
            "127.0.0.1",
            port,
            tls=Off,
            tls_config=@trait.TlsConfig::default(),
          )
          let cli = @tls.wrap_client(cli_raw, host="localhost", config={
            server_name: Some("localhost"),
            verify: true,
            ca_pem_path: Some(ca_pem),
            allow_ktls: !force_sw,
            force_software_tls: force_sw,
          })
          if force_sw {
            assert_true(cli.ktls_status() is SoftwareFallback(_))
          }
          cli.write(payload)
          assert_eq(tls_read_all(cli), b"srv-part-1:srv-part-2")
          assert_eq(cli.read(), None)
          cli.close()
          assert_true(cli.is_closed())

          let bad_raw = dialer.dial(
            "127.0.0.1",
            port,
            tls=Off,
            tls_config=@trait.TlsConfig::default(),
          )
          let mut verify_failed = false
          try {
            let _ = @tls.wrap_client(bad_raw, host="wrong.host.local", config={
              server_name: Some("wrong.host.local"),
              verify: true,
              ca_pem_path: Some(ca_pem),
              allow_ktls: !force_sw,
              force_software_tls: force_sw,
            })
          } catch {
            @trait.NetError::TlsError(_) => verify_failed = true
            err => raise err
          }
          assert_true(verify_failed)
          bad_raw.close()
        }
      }
    })
  }
}
