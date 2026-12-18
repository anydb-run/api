///|
test "MockPipe TLS client/server handshake" {
  let cert_path = "_build/hio_transport_test_cert.pem"
  let key_path = "_build/hio_transport_test_key.pem"
  assert_true(
    @tls.generate_test_cert_pem(cert_path, key_path, common_name="localhost"),
  )

  let (c_raw, s_raw) = @mock.mock_pipe()
  let srv_cfg = @tls.ServerTls::files(cert_path, key_path)
  let cli_cfg : @trait.TlsConfig = {
    ..@trait.TlsConfig::default(),
    verify: true,
    ca_pem_path: Some(cert_path),
  }

  run_mock_tls() <| tg => {
    let store = @tls.CertStore::open(srv_cfg)
    tg.spawn_bg() <| () => {
      let tls_srv = store.accept(s_raw)
      assert_true(tls_srv.ktls_status() is SoftwareFallback(_))
      assert_true(
        tls_srv.record_paths() is Some({ tx: UserSpace, rx: UserSpace, }),
      )
      let msg = tls_srv.read().unwrap()
      assert_eq(msg, b"hello-tls-mem")
      tls_srv.write(b"world-tls-mem")
      tls_srv.close()
    }
    tg.spawn_bg() <| () => {
      let tls_cli = @tls.wrap_client(c_raw, host="localhost", config=cli_cfg)
      assert_true(tls_cli.ktls_status() is SoftwareFallback(_))
      tls_cli.write(b"hello-tls-mem")
      let resp = tls_read_all(tls_cli)
      assert_eq(resp, b"world-tls-mem")
      tls_cli.close()
    }
  }
}

///|
test "software TLS writev handles record and batch boundaries without aliasing reads" {
  let (cfg, ca_pem) = @tls.generate_test_server_cfg("_build/hio_tls_writev").unwrap()
  let (client, server) = @mock.mock_pipe()
  let bulk = Bytes::make(65537, b'X')
  run_mock_tls() <| tg => {
    let store = @tls.CertStore::open(cfg)
    tg.spawn_bg() <| () => {
      let srv = store.accept(server)
      defer srv.close()
      let first = srv.read().unwrap()
      let received = tls_read_all(srv)
      assert_eq(first, b"7\r\npayload\r\n")
      let expected = Buffer()
      for part in [bulk, b"M", b"T", b"H", bulk, b"T", b"H", b"M", bulk] {
        expected.write_bytesview(part)
      }
      assert_eq(received, expected.to_bytes())
    }
    tg.spawn_bg() <| () => {
      let cli = @tls.wrap_client(client, host="localhost", config={
        ..@trait.TlsConfig::default(),
        ca_pem_path: Some(ca_pem),
      })
      defer cli.close()
      cli.writev(b"7\r\n", b"payload", b"\r\n")
      cli.writev(bulk, b"M", b"T")
      cli.writev(b"H", bulk, b"T")
      cli.writev(b"H", b"M", bulk)
    }
  }
}

///|
test "TLS rejects untrusted self-signed cert when verify=true without CA" {
  let cert_path = "_build/hio_transport_test_cert2.pem"
  let key_path = "_build/hio_transport_test_key2.pem"
  assert_true(
    @tls.generate_test_cert_pem(cert_path, key_path, common_name="localhost"),
  )

  let (c_raw, s_raw) = @mock.mock_pipe()
  let srv_cfg = @tls.ServerTls::files(cert_path, key_path)

  let mut cli_failed = false
  run_mock_tls() <| tg => {
    let store = @tls.CertStore::open(srv_cfg)
    tg.spawn_bg(allow_failure=true) <| () => {
      let tls_srv = store.accept(s_raw) catch {
        _ => {
          s_raw.close()
          return
        }
      }
      tls_srv.close()
    }
    tg.spawn_bg() <| () => {
      try {
        let t = @tls.wrap_client(
          c_raw,
          host="localhost",
          config=@trait.TlsConfig::default(),
        )
        t.close()
      } catch {
        @trait.NetError::TlsError(_) => cli_failed = true
        err => raise err
      }
      c_raw.close()
    }
  }
  assert_true(cli_failed)
}

///|
test "TLS loopback rekeys both directions before the first application record" {
  let cert_path = "_build/hio_transport_sys_cert.pem"
  let key_path = "_build/hio_transport_sys_key.pem"
  assert_true(
    @tls.generate_test_cert_pem(cert_path, key_path, common_name="127.0.0.1"),
  )

  @sys.run(() => {
    let rt_drv = @sys.active_driver().unwrap()
    let plat = @sys.active_platform().unwrap()
    let listener = plat.listen_tcp(
      rt_drv,
      "127.0.0.1",
      0,
      @trait.SockCfg::default(),
    )
    let port = listener.local_port()
    assert_true(port > 0)
    let dialer = plat.new_dialer(rt_drv)

    let srv_cfg = @tls.ServerTls::files(cert_path, key_path)
    let cli_cfg : @trait.TlsConfig = {
      ..@trait.TlsConfig::default(),
      verify: true,
      ca_pem_path: Some(cert_path),
    }

    let store = @tls.CertStore::open(srv_cfg)
    @exec.with_task_group() <| tg => {
      tg.spawn_bg() <| () => {
        match listener.accept() {
          Some((conn, _)) => {
            let tls_srv = store.accept(conn)
            let req = tls_read_all(tls_srv, until=b"ping-sys-tls".length())
            assert_eq(req, b"ping-sys-tls")
            tls_srv.writev(b"pong", b"-sys-", b"tls")
            tls_srv.close()
          }
          None => fail("expected connection")
        }
        listener.close()
      }
      tg.spawn_bg() <| () => {
        let raw_cli = dialer.dial(
          "127.0.0.1",
          port,
          tls=Off,
          tls_config=@trait.TlsConfig::default(),
        )
        let tls_cli = @tls.wrap_client(
          raw_cli,
          host="127.0.0.1",
          config=cli_cfg,
        )
        let before = tls_cli.record_paths().unwrap()
        if tls_cli.ktls_status() is Offloaded {
          assert_true(before.tx is (KernelSoftware | KernelUnknown))
          assert_true(before.rx is (KernelSoftware | KernelUnknown))
        }
        tls_cli.update_keys(request_peer=true)
        assert_true(tls_cli.record_paths() == Some(before))
        tls_cli.writev(b"ping", b"-sys-", b"tls")
        let resp = tls_read_all(tls_cli)
        assert_eq(resp, b"pong-sys-tls")
        tls_cli.close()
        assert_true(tls_cli.record_paths() is None)
      }
    }
  })
}

///|
test "TLS verifies peer cert against server_name when set" {
  let cert_path = "_build/hio_transport_sni_cert.pem"
  let key_path = "_build/hio_transport_sni_key.pem"
  assert_true(
    @tls.generate_test_cert_pem(
      cert_path,
      key_path,
      common_name="sni.example.test",
    ),
  )

  let (c_raw, s_raw) = @mock.mock_pipe()
  let srv_cfg = @tls.ServerTls::files(cert_path, key_path)
  let cli_cfg : @trait.TlsConfig = {
    ..@trait.TlsConfig::default(),
    server_name: Some("sni.example.test"),
    verify: true,
    ca_pem_path: Some(cert_path),
  }

  run_mock_tls() <| tg => {
    let store = @tls.CertStore::open(srv_cfg)
    tg.spawn_bg() <| () => {
      let acceptor = store as &@trait.TlsAcceptor
      let tls_srv = acceptor.accept_tls(s_raw)
      assert_eq(tls_srv.read(), Some(b"sni-verify"))
      tls_srv.write(b"sni-ok")
      tls_srv.close()
    }
    tg.spawn_bg() <| () => {
      let tls_cli = @tls.wrap_client(c_raw, host="127.0.0.1", config=cli_cfg)
      tls_cli.write(b"sni-verify")
      assert_eq(tls_read_all(tls_cli), b"sni-ok")
      tls_cli.close()
    }
  }
}
