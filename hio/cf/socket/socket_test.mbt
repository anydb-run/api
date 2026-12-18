///|
test "hio/cf/socket fails cleanly without host and handles unknown callbacks" {
  @socket.clear_cf_socket_host()
  @exec.run_test(() => {
    let dialer = @socket.default_dialer()
    let res : Result[&@trait.Transport, Error] = Ok(
      dialer.dial(
        "127.0.0.1",
        8080,
        tls=@trait.TlsMode::Off,
        tls_config=@trait.TlsConfig::default(),
      ),
    ) catch {
      err => Err(err)
    }
    assert_true(res is Err(_))
    @cf.on_event(@cf.EV_SOCK_UNIT_ERR, 999999, 0, "ignored")
    @socket.on_socket_connect_err(999999, "ignored")
    @socket.on_socket_read_err(999999, "ignored")
    @socket.on_socket_unit_ok(999999)
  })
}

///|
test "hio/cf/socket mock host dial, write, start_tls, read, and close" {
  defer @socket.clear_cf_socket_host()
  defer @cf.register_socket_event_hook((_, _, _, _) => ())

  let events : Array[String] = []
  let mut pending_read_op : Int32? = None
  let mut pending_read_count = 0
  @cf.register_socket_event_hook(@socket.dispatch_socket_event)
  @socket.register_cf_socket_host({
    connect: (op_id, host, port, mode) => {
      events.push("connect:\{host}:\{port}:\{mode}")
      @cf.on_event(@cf.EV_SOCK_CONNECT_OK, op_id, 42, "")
    },
    read: (op_id, sock_id) => {
      events.push("read:\{sock_id}")
      pending_read_count += 1
      if pending_read_count == 1 {
        pending_read_op = Some(op_id)
      } else {
        @cf.on_event(@cf.EV_SOCK_READ_OK, op_id, 0, "")
      }
    },
    write: (op_id, sock_id, data) => {
      events.push("write:\{sock_id}:\{data}")
      @cf.on_event(@cf.EV_SOCK_UNIT_OK, op_id, 0, "")
    },
    start_tls: (op_id, sock_id) => {
      events.push("start_tls:\{sock_id}")
      @cf.on_event(@cf.EV_SOCK_UNIT_OK, op_id, 0, "")
    },
    close: sock_id => events.push("close:\{sock_id}"),
  })

  @exec.run_test(() => {
    let dialer = @socket.default_dialer()
    let tr = dialer.dial(
      "db.example",
      5432,
      tls=@trait.TlsMode::StartTls,
      tls_config=@trait.TlsConfig::default(),
    )
    assert_true(!tr.is_closed())
    tr.start_tls(host="db.example", tls_config=@trait.TlsConfig::default())
    tr.write(b"ping")
    @exec.with_task_group(tg => {
      tg.spawn_bg(() => {
        @exec.pause()
        if pending_read_op is Some(op_id) {
          @cf.on_event(@cf.EV_SOCK_READ_OK, op_id, 0, "pong")
        }
      })
      assert_eq(tr.read(), Some(b"pong"))
    })
    assert_eq(tr.read(), None)
    assert_true(tr.is_closed())
  })
  assert_eq(events, [
    "connect:db.example:5432:2", "start_tls:42", "write:42:ping", "read:42", "read:42",
    "close:42",
  ])
}
