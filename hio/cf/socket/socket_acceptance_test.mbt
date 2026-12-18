///|
test "hio/cf/socket validates addresses, propagates connect/read/write/tls errors, and closes on cancel" {
  defer @socket.clear_cf_socket_host()
  defer @cf.register_socket_event_hook((_, _, _, _) => ())

  let closed_socks : Array[Int32] = []
  let mut pending_connect_op : Int32? = None
  let mut fail_next_write = false
  let mut fail_next_tls = false

  @cf.register_socket_event_hook(@socket.dispatch_socket_event)
  @socket.register_cf_socket_host({
    connect: (op_id, host, _port, _mode) => {
      if host == "refuse.test" {
        @cf.on_event(@cf.EV_SOCK_CONNECT_ERR, op_id, 0, "ECONNREFUSED")
      } else if host == "hang.test" {
        pending_connect_op = Some(op_id)
      } else {
        @cf.on_event(@cf.EV_SOCK_CONNECT_OK, op_id, 7, "")
      }
    },
    read: (op_id, _sock_id) => {
      @cf.on_event(@cf.EV_SOCK_READ_ERR, op_id, 0, "ECONNRESET")
    },
    write: (op_id, _sock_id, _data) => {
      if fail_next_write {
        fail_next_write = false
        @cf.on_event(@cf.EV_SOCK_UNIT_ERR, op_id, 0, "EPIPE")
      } else {
        @cf.on_event(@cf.EV_SOCK_UNIT_OK, op_id, 0, "")
      }
    },
    start_tls: (op_id, _sock_id) => {
      if fail_next_tls {
        fail_next_tls = false
        @cf.on_event(@cf.EV_SOCK_UNIT_ERR, op_id, 0, "handshake failed")
      } else {
        @cf.on_event(@cf.EV_SOCK_UNIT_OK, op_id, 0, "")
      }
    },
    close: sock_id => closed_socks.push(sock_id),
  })

  @exec.run_test(() => {
    let dialer = @socket.default_dialer()

    // 1) Invalid addresses fail before calling host
    for bad in [("", 80), ("ok.test", 0), ("ok.test", 65536)] {
      let mut got_invalid = false
      try {
        let _ = dialer.dial(
          bad.0,
          bad.1,
          tls=Off,
          tls_config=@trait.TlsConfig::default(),
        )
      } catch {
        @trait.NetError::InvalidAddress(_) => got_invalid = true
        err => raise err
      }
      assert_true(got_invalid)
    }

    // 2) Connect failure maps to NetError::ConnectFailed
    let mut got_refused = false
    try {
      let _ = dialer.dial(
        "refuse.test",
        443,
        tls=On,
        tls_config=@trait.TlsConfig::default(),
      )
    } catch {
      @trait.NetError::ConnectFailed(msg) => {
        assert_eq(msg, "ECONNREFUSED")
        got_refused = true
      }
      err => raise err
    }
    assert_true(got_refused)

    // 3) Cancelled dial closes late-completing socket cleanly
    @exec.with_task_group(tg => {
      let t = tg.spawn(allow_failure=true, () => {
        dialer.dial(
          "hang.test",
          5432,
          tls=Off,
          tls_config=@trait.TlsConfig::default(),
        )
      })
      @exec.pause()
      t.cancel()
    })
    if pending_connect_op is Some(op_id) {
      @cf.on_event(@cf.EV_SOCK_CONNECT_OK, op_id, 99, "")
    }
    assert_true(closed_socks.contains(99))

    // 4) Write error, empty write no-op, TLS error, Read error, and write-after-close
    let tr = dialer.dial(
      "ok.test",
      8080,
      tls=StartTls,
      tls_config=@trait.TlsConfig::default(),
    )
    // Empty write is a no-op
    tr.write(b"")

    fail_next_write = true
    let mut got_write_err = false
    tr.write(b"hello") catch {
      @trait.NetError::IoError(msg) => {
        assert_eq(msg, "EPIPE")
        got_write_err = true
      }
      err => raise err
    }
    assert_true(got_write_err)

    fail_next_tls = true
    let mut got_tls_err = false
    tr.start_tls(host="ok.test", tls_config=@trait.TlsConfig::default()) catch {
      @trait.NetError::TlsError(msg) => {
        assert_eq(msg, "handshake failed")
        got_tls_err = true
      }
      err => raise err
    }
    assert_true(got_tls_err)

    let mut got_read_err = false
    try {
      let _ = tr.read()
    } catch {
      @trait.NetError::IoError(msg) => {
        assert_eq(msg, "ECONNRESET")
        got_read_err = true
      }
      err => raise err
    }
    assert_true(got_read_err)

    tr.close()
    assert_true(tr.is_closed())
    assert_eq(tr.read(), None)

    let mut got_closed = false
    tr.write(b"after-close") catch {
      @trait.NetError::Closed => got_closed = true
      err => raise err
    }
    assert_true(got_closed)
  })
  assert_true(closed_socks.contains(7))
}

///|
test "hio/cf/socket binary latin1 write, rejects start_tls while reading, and clean EOF" {
  defer @socket.clear_cf_socket_host()
  defer @cf.register_socket_event_hook((_, _, _, _) => ())

  let mut read_op = 0
  let written : Array[String] = []
  @cf.register_socket_event_hook(@socket.dispatch_socket_event)
  @socket.register_cf_socket_host({
    connect: (op_id, _host, _port, _mode) => {
      @cf.on_event(@cf.EV_SOCK_CONNECT_OK, op_id, 12, "")
    },
    read: (op_id, _sock_id) => read_op = op_id,
    write: (op_id, _sock_id, data) => {
      written.push(data)
      @cf.on_event(@cf.EV_SOCK_UNIT_OK, op_id, 0, "")
    },
    start_tls: (op_id, _sock_id) => {
      @cf.on_event(@cf.EV_SOCK_UNIT_OK, op_id, 0, "")
    },
    close: _ => (),
  })

  @exec.run_test(() => {
    let tr = @socket.default_dialer().dial(
      "stream.test",
      9000,
      tls=Off,
      tls_config=@trait.TlsConfig::default(),
    )
    // Binary payload roundtrip via latin1
    let bin = b"\x00\x01\x7f\x80\xff"
    tr.write(bin)
    assert_eq(written.length(), 1)
    assert_eq(@socket.latin1_to_bytes(written[0]), bin)

    // Drive pending read in background and verify concurrent start_tls is rejected
    @exec.with_task_group(tg => {
      tg.spawn_bg(() => {
        @exec.pause()
        let mut tls_rejected = false
        tr.start_tls(host="stream.test", tls_config=@trait.TlsConfig::default()) catch {
          @trait.NetError::TlsError(_) => tls_rejected = true
          err => raise err
        }
        assert_true(tls_rejected)
        @socket.dispatch_socket_event(@cf.EV_SOCK_READ_OK, read_op, 0, "c1")
      })
      assert_eq(tr.read(), Some(b"c1"))
    })

    // EOF terminates cleanly
    @exec.with_task_group(tg => {
      tg.spawn_bg(() => {
        @exec.pause()
        @socket.on_socket_read_ok(read_op, "")
      })
      assert_eq(tr.read(), None)
    })
    assert_true(tr.is_closed())
  })
}
