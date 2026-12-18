///|
fn pg_cstr(view : BytesView) -> (String, BytesView) {
  for i in 0..<view.length() {
    if view[i] == b'\x00' {
      return (@utf8.decode_lossy(view[:i]), view[i + 1:])
    }
  }
  (@utf8.decode_lossy(view), b"")
}

///|
fn encode_row_desc_text(name : String, oid : Int32) -> Bytes {
  let buf = @buffer.Buffer(capacity=64)
  buf.write_byte(b'\x00')
  buf.write_byte(b'\x01') // 1 column
  buf.write_string_utf8(name)
  buf.write_byte(b'\x00')
  buf.write_int_be(0) // table_oid
  buf.write_byte(b'\x00')
  buf.write_byte(b'\x00') // column_id
  buf.write_int_be(oid)
  buf.write_byte(b'\xff')
  buf.write_byte(b'\xff') // type_size = -1
  buf.write_int_be(-1) // type_modifier
  buf.write_byte(b'\x00')
  buf.write_byte(b'\x00') // format = 0 (text)
  @pg_proto.encode_frame(b'T', buf.to_bytes())
}

///|
fn encode_data_row_text(val : String) -> Bytes {
  let raw = @utf8.encode(val)
  let buf = @buffer.Buffer(capacity=16 + raw.length())
  buf.write_byte(b'\x00')
  buf.write_byte(b'\x01')
  buf.write_int_be(raw.length())
  buf.write_bytesview(raw)
  @pg_proto.encode_frame(b'D', buf.to_bytes())
}

///|
fn encode_cmd_complete(tag : String) -> Bytes {
  let buf = @buffer.Buffer(capacity=tag.length() + 1)
  buf.write_string_utf8(tag)
  buf.write_byte(b'\x00')
  @pg_proto.encode_frame(b'C', buf.to_bytes())
}

///|
fn encode_auth_ok() -> Bytes {
  let buf = @buffer.Buffer(capacity=4)
  buf.write_int_be(0)
  @pg_proto.encode_frame(b'R', buf.to_bytes())
}

///|
fn encode_auth_cleartext() -> Bytes {
  let buf = @buffer.Buffer(capacity=4)
  buf.write_int_be(3)
  @pg_proto.encode_frame(b'R', buf.to_bytes())
}

///|
fn encode_notify(pid : Int32, ch : String, payload : String) -> Bytes {
  let buf = @buffer.Buffer(capacity=32)
  buf.write_int_be(pid)
  buf.write_string_utf8(ch)
  buf.write_byte(b'\x00')
  buf.write_string_utf8(payload)
  buf.write_byte(b'\x00')
  @pg_proto.encode_frame(b'A', buf.to_bytes())
}

///|
priv struct MockServerState {
  mut exec_count : Int32
  mut parse_count : Int32
  mut tx_status : Byte
  fail_after_queries : Int32
  mut handled_queries : Int32
  stmts : Map[String, String]
}

///|
async fn run_mock_pg_server(
  server : &@net.Transport,
  require_password~ : Bool = false,
  expect_ssl~ : Bool = false,
  fail_after~ : Int32 = -1,
  state~ : MockServerState = {
    exec_count: 0,
    parse_count: 0,
    tx_status: b'I',
    fail_after_queries: fail_after,
    handled_queries: 0,
    stmts: Map([]),
  },
) -> Unit {
  defer server.close()
  let mut buf = b""
  async fn read_more() -> Bool {
    match server.read() {
      Some(chunk) => {
        let next = @buffer.Buffer(capacity=buf.length() + chunk.length())
        next.write_bytesview(buf)
        next.write_bytesview(chunk)
        buf = next.to_bytes()
        true
      }
      None => false
    }
  }
  async fn read_startup() -> Bool {
    while buf.length() < 4 {
      if !read_more() {
        return false
      }
    }
    guard buf[:4] is [i32be(len)] else { return false }
    while buf.length() < len {
      if !read_more() {
        return false
      }
    }
    if expect_ssl && len == 8 && buf[:8] == @pg_proto.SSL_REQUEST_BYTES {
      buf = buf[8:].to_owned()
      server.write(b"S")
      while buf.length() < 4 {
        if !read_more() {
          return false
        }
      }
      guard buf[:4] is [i32be(len2)] else { return false }
      while buf.length() < len2 {
        if !read_more() {
          return false
        }
      }
      buf = buf[len2:].to_owned()
      return true
    }
    buf = buf[len:].to_owned()
    true
  }

  if !read_startup() {
    return
  }
  if require_password {
    server.write(encode_auth_cleartext())
    while buf.length() < 5 {
      if !read_more() {
        return
      }
    }
    guard buf[1:5] is [i32be(plen)] else { return }
    let total = 1 + plen
    while buf.length() < total {
      if !read_more() {
        return
      }
    }
    buf = buf[total:].to_owned()
  }
  server.write(encode_auth_ok())
  server.write(
    @pg_proto.encode_frame(b'K', b"\x00\x00\x04\xd2\x00\x00\x16\x2e"),
  )
  server.write(@pg_proto.encode_frame(b'Z', b"I"))

  // Frontend message loop
  let mut pending_bind_val = ""
  let mut pending_result_fmt = 0
  for ;; {
    while buf.length() < 5 {
      if !read_more() {
        return
      }
    }
    let tag = buf[0]
    guard buf[1:5] is [i32be(len)] else { return }
    let total = 1 + len
    while buf.length() < total {
      if !read_more() {
        return
      }
    }
    let payload = buf[5:total].to_owned()
    buf = buf[total:].to_owned()
    match tag {
      b'X' => return
      b'Q' => {
        let (sql, _) = pg_cstr(payload)
        state.handled_queries += 1
        if state.fail_after_queries >= 0 &&
          state.handled_queries > state.fail_after_queries {
          return
        }
        if sql.has_prefix("SLEEP:") {
          let ms = @string.parse_int(sql[6:])
          @exec.sleep(ms)
          let out = @buffer.Buffer(capacity=128)
          out.write_bytesview(encode_row_desc_text("val", @pg_proto.OID_TEXT))
          out.write_bytesview(encode_data_row_text(sql))
          out.write_bytesview(encode_cmd_complete("SELECT 1"))
          out.write_bytesview(
            @pg_proto.encode_frame(b'Z', Bytes::make(1, state.tx_status)),
          )
          server.write(out.to_bytes())
        } else if sql == "BEGIN" {
          state.tx_status = b'T'
          let out = @buffer.Buffer(capacity=64)
          out.write_bytesview(encode_cmd_complete("BEGIN"))
          out.write_bytesview(@pg_proto.encode_frame(b'Z', b"T"))
          server.write(out.to_bytes())
        } else if sql == "COMMIT" || sql == "ROLLBACK" {
          state.tx_status = b'I'
          let out = @buffer.Buffer(capacity=64)
          out.write_bytesview(encode_cmd_complete(sql))
          out.write_bytesview(@pg_proto.encode_frame(b'Z', b"I"))
          server.write(out.to_bytes())
        } else if sql.has_prefix("COPY ") && sql.contains("FROM STDIN") {
          server.write(@pg_proto.encode_frame(b'G', b"\x00\x00\x01\x00\x00"))
          let mut copy_rows = 0L
          for ;; {
            while buf.length() < 5 {
              if !read_more() {
                return
              }
            }
            let ctag = buf[0]
            guard buf[1:5] is [i32be(clen)] else { return }
            let ctot = 1 + clen
            while buf.length() < ctot {
              if !read_more() {
                return
              }
            }
            buf = buf[ctot:].to_owned()
            if ctag == b'd' {
              copy_rows += 1L
            } else if ctag == b'c' {
              let out = @buffer.Buffer(capacity=64)
              out.write_bytesview(encode_cmd_complete("COPY \{copy_rows}"))
              out.write_bytesview(@pg_proto.encode_frame(b'Z', b"I"))
              server.write(out.to_bytes())
              break
            } else if ctag == b'f' {
              let out = @buffer.Buffer(capacity=64)
              out.write_bytesview(@pg_proto.encode_frame(b'Z', b"I"))
              server.write(out.to_bytes())
              break
            }
          }
        } else if sql.has_prefix("COPY ") && sql.contains("TO STDOUT") {
          let out = @buffer.Buffer(capacity=128)
          out.write_bytesview(
            @pg_proto.encode_frame(b'H', b"\x00\x00\x01\x00\x00"),
          )
          out.write_bytesview(@pg_proto.encode_frame(b'd', b"r1\n"))
          out.write_bytesview(@pg_proto.encode_frame(b'd', b"r2\n"))
          out.write_bytesview(@pg_proto.encode_frame(b'c', b""))
          out.write_bytesview(encode_cmd_complete("COPY 2"))
          out.write_bytesview(@pg_proto.encode_frame(b'Z', b"I"))
          server.write(out.to_bytes())
        } else if sql == "SELECT FAIL_SQL" {
          let out = @buffer.Buffer(capacity=64)
          out.write_bytesview(encode_pg_err("42601", "syntax error"))
          out.write_bytesview(
            @pg_proto.encode_frame(b'Z', Bytes::make(1, state.tx_status)),
          )
          server.write(out.to_bytes())
        } else if sql.has_prefix("INSERT") {
          state.exec_count += 1
          let out = @buffer.Buffer(capacity=64)
          out.write_bytesview(encode_cmd_complete("INSERT 0 1"))
          out.write_bytesview(
            @pg_proto.encode_frame(b'Z', Bytes::make(1, state.tx_status)),
          )
          server.write(out.to_bytes())
        } else {
          let out = @buffer.Buffer(capacity=128)
          out.write_bytesview(encode_notify(99, "events", "hello-notify"))
          out.write_bytesview(encode_row_desc_text("res", @pg_proto.OID_TEXT))
          out.write_bytesview(encode_data_row_text("echo:" + sql))
          out.write_bytesview(encode_cmd_complete("SELECT 1"))
          out.write_bytesview(
            @pg_proto.encode_frame(b'Z', Bytes::make(1, state.tx_status)),
          )
          server.write(out.to_bytes())
        }
      }
      b'P' => {
        state.parse_count += 1
        let (stmt, rest) = pg_cstr(payload)
        let (sql, _) = pg_cstr(rest)
        state.stmts[stmt] = sql
        server.write(@pg_proto.encode_frame(b'1', b""))
      }
      b'D' => {
        let kind = payload[0]
        let (stmt, _) = pg_cstr(payload[1:])
        if kind == b'S' {
          let _ = stmt
          server.write(@pg_proto.encode_frame(b't', b"\x00\x00"))
          server.write(encode_row_desc_text("v", @pg_proto.OID_INT8))
        } else {
          server.write(encode_row_desc_text("v", @pg_proto.OID_INT8))
        }
      }
      b'B' => {
        let (_, rest1) = pg_cstr(payload)
        let (_stmt, rest2) = pg_cstr(rest1)
        pending_result_fmt = 0
        guard rest2 is [u16be(pfmt_cnt), .. after_pfmt_cnt] else {
          server.write(@pg_proto.encode_frame(b'2', b""))
          continue
        }
        let mut cur = after_pfmt_cnt[pfmt_cnt.reinterpret_as_int() * 2:]
        if cur is [u16be(pval_cnt), .. after_pval_cnt] {
          cur = after_pval_cnt
          let n = pval_cnt.reinterpret_as_int()
          for idx in 0..<n {
            guard cur is [i32be(plen), .. rest_val] else { break }
            if plen >= 0 {
              if idx == 0 {
                pending_bind_val = @utf8.decode_lossy(rest_val[:plen])
              }
              cur = rest_val[plen:]
            } else {
              cur = rest_val
            }
          }
          if cur is [u16be(rfmt_cnt), u16be(rfmt0), ..] && rfmt_cnt > 0U {
            pending_result_fmt = rfmt0.reinterpret_as_int()
          }
        }
        server.write(@pg_proto.encode_frame(b'2', b""))
      }
      b'E' => {
        state.handled_queries += 1
        if state.fail_after_queries >= 0 &&
          state.handled_queries > state.fail_after_queries {
          return
        }
        if pending_result_fmt == 1 {
          let iv = @string.parse_int64(pending_bind_val) catch { _ => -1L }
          let row_buf = @buffer.Buffer(capacity=14)
          row_buf.write_bytesview(b"\x00\x01\x00\x00\x00\x08")
          row_buf.write_int64_be(iv)
          server.write(@pg_proto.encode_frame(b'D', row_buf.to_bytes()))
        } else {
          server.write(encode_data_row_text(pending_bind_val))
        }
        server.write(encode_cmd_complete("SELECT 1"))
      }
      b'C' => {
        let kind = payload[0]
        let (stmt, _) = pg_cstr(payload[1:])
        if kind == b'S' {
          state.stmts.remove(stmt)
        }
        server.write(@pg_proto.encode_frame(b'3', b""))
      }
      b'S' =>
        server.write(
          @pg_proto.encode_frame(b'Z', Bytes::make(1, state.tx_status)),
        )
      _ => ()
    }
  }
}

///|
async fn test_pg_handshake_pipelining_and_cancel() -> Unit {
  let (c_tr, s_tr) = @mock.mock_pipe_pair()
  let server_state : MockServerState = {
    exec_count: 0,
    parse_count: 0,
    tx_status: b'I',
    fail_after_queries: -1,
    handled_queries: 0,
    stmts: Map([]),
  }
  @exec.with_task_group() <| tg => {
    tg.spawn_bg() <| () => {
      run_mock_pg_server(
        s_tr,
        require_password=true,
        expect_ssl=true,
        state=server_state,
      )
    }
    let client = @pg.Client::connect_with(
      c_tr,
      Config(
        "127.0.0.1",
        database="demo",
        username=Some("alice"),
        password=Some("pw"),
        tls=StartTls,
        stmt_cache_capacity=16,
      ),
    )
    defer client.close()
    assert_eq(c_tr.tls_upgrade_count(), 1)

    // Prepared statement cache: 2 calls should only Parse once!
    let v1 : Int64? = client.query_scalar("SELECT $1", params=[42L])
    let v2 : Int64? = client.query_scalar("SELECT $1", params=[99L])
    assert_eq(v1, Some(42L))
    assert_eq(v2, Some(99L))
    assert_eq(server_state.parse_count, 1)

    // Concurrent pipelining via @exec.all on ONE Client
    let res = @exec.all([
      () => client.query_scalar("SELECT A"),
      () => client.query_scalar("SELECT B"),
      () => client.query_scalar("SELECT C"),
    ])
    assert_eq(res, [
      Some("echo:SELECT A"),
      Some("echo:SELECT B"),
      Some("echo:SELECT C"),
    ])
    // Notification captured asynchronously
    let notif = client.next_notification()
    assert_eq(notif.channel, "events")
    assert_eq(notif.payload, "hello-notify")

    // Cancellation safety under @exec.race + subsequent aligned query
    let winner = @exec.race([
      () => client.query_scalar("SLEEP:80"),
      () => {
        @exec.sleep(10)
        (Some("won-race") : String?)
      },
    ])
    assert_eq(winner, Some("won-race"))
    // Connection remains completely aligned!
    let after : String? = client.query_scalar("SELECT OK")
    assert_eq(after, Some("echo:SELECT OK"))

    // Transaction exclusive lock + auto-rollback on error
    let mut caught = false
    try {
      let _ : Unit = client.with_tx(tx => {
        let _ = tx.exec("INSERT INTO t VALUES (1)")
        fail("abort tx")
      })
    } catch {
      _ => caught = true
    }
    assert_true(caught)
    assert_eq(server_state.exec_count, 1)
    assert_false(client.in_transaction())
    let after_tx : String? = client.query_scalar("SELECT AFTER_TX")
    assert_eq(after_tx, Some("echo:SELECT AFTER_TX"))
  }
}

///|
async fn test_pg_peer_failover_and_hedged_race() -> Unit {
  let state1 : MockServerState = {
    exec_count: 0,
    parse_count: 0,
    tx_status: b'I',
    fail_after_queries: 0, // closes on first query!
    handled_queries: 0,
    stmts: Map([]),
  }
  let state2 : MockServerState = {
    exec_count: 0,
    parse_count: 0,
    tx_status: b'I',
    fail_after_queries: -1,
    handled_queries: 0,
    stmts: Map([]),
  }
  @exec.with_task_group() <| tg => {
    let dialer = @mock.MockDialer((host, _port, _tls, _conf) => {
      if host == "10.0.0.1" {
        let (c, s) = @mock.mock_pipe_pair()
        tg.spawn_bg(no_wait=true, () => run_mock_pg_server(s, state=state1))
        (c : &@net.Transport)
      } else {
        let (c, s) = @mock.mock_pipe_pair()
        tg.spawn_bg(no_wait=true, () => run_mock_pg_server(s, state=state2))
        (c : &@net.Transport)
      }
    })
    let peer_client = @pg.PeerClient::connect(
      PeerConfig(
        [Peer("10.0.0.1", 5432), Peer("10.0.0.2", 5432)],
        node=Config("", database="demo", dialer=Some(dialer)),
      ),
    )
    defer peer_client.close()
    assert_eq(peer_client.active_peer().unwrap().host, "10.0.0.1")
    // Read-only query auto-fails over from 10.0.0.1 -> 10.0.0.2 and retries!
    let ro : String? = peer_client.read_only().query_scalar("SELECT RO")
    assert_eq(ro, Some("echo:SELECT RO"))
    assert_eq(peer_client.active_peer().unwrap().host, "10.0.0.2")
  }
}

///|
async fn test_pg_stmt_eviction_uri_and_guard() -> Unit {
  let cfg = @pg.Config::from_url(
    "postgres://alice:secret@db.internal:5433/app?sslmode=require&application_name=worker",
  )
  assert_eq(cfg.host, "db.internal")
  assert_eq(cfg.port, 5433)
  assert_eq(cfg.database, "app")
  assert_eq(cfg.username, Some("alice"))
  assert_eq(cfg.password, Some("secret"))
  assert_eq(cfg.application_name, Some("worker"))
  assert_true(cfg.tls is StartTls)

  let direct_cfg = @pg.Config::from_url(
    "postgres://alice:secret@db.internal/app?sslmode=verify-full&sslnegotiation=direct",
  )
  assert_true(direct_cfg.tls is On)
  assert_true(direct_cfg.tls_config.verify)

  let peer_cfg = @pg.PeerConfig::from_hosts(
    ["10.0.0.1:5432", "10.0.0.2"],
    node=Config("", database="app"),
  )
  assert_eq(peer_cfg.peers.length(), 2)
  assert_eq(peer_cfg.peers[1].port, 5432)

  let (c_tr, s_tr) = @mock.mock_pipe_pair()
  let state : MockServerState = {
    exec_count: 0,
    parse_count: 0,
    tx_status: b'I',
    fail_after_queries: -1,
    handled_queries: 0,
    stmts: Map([]),
  }
  @exec.with_task_group() <| tg => {
    tg.spawn_bg() <| () => { run_mock_pg_server(s_tr, state~) }
    let client = @pg.Client::connect_with(
      c_tr,
      Config("127.0.0.1", database="demo", stmt_cache_capacity=2),
    )
    defer client.close()
    // 1-RTT prepare+execute for 3 distinct SQL shapes evicts s1 when s3 is prepared
    let a : Int64? = client.query_scalar("SELECT A+$1", params=[1L])
    let b : Int64? = client.query_scalar("SELECT B+$1", params=[2L])
    let c : Int64? = client.query_scalar("SELECT C+$1", params=[3L])
    assert_eq(a, Some(1L))
    assert_eq(b, Some(2L))
    assert_eq(c, Some(3L))
    assert_eq(state.parse_count, 3)
    assert_false(state.stmts.contains("s1"))
    // Re-executing cached s3 requests binary result format (1) for known OID_INT8
    let cached_bin = client.query("SELECT C+$1", params=[-42L])
    assert_eq(state.parse_count, 3)
    assert_eq(cached_bin.rows[0].columns[0].format, 1)
    assert_eq(cached_bin.rows[0][0], @pg_proto.Value::Int(-42L))
    assert_true(state.stmts.contains("s2"))
    assert_true(state.stmts.contains("s3"))
    // Guard rejects raw BEGIN/COMMIT outside with_tx
    let mut guarded = false
    try {
      let _ = client.exec("BEGIN")
    } catch {
      Protocol(_) => guarded = true
      _ => ()
    }
    assert_true(guarded)
  }
}

///|
async fn test_pg_copy_cancel_pool_and_hooks() -> Unit {
  let seen_queries : Array[(String, Bool)] = []
  let cancels_received : Array[(Int32, Int32)] = []
  let copy_chunks_out : Array[Bytes] = []
  @exec.with_task_group() <| tg => {
    let dialer = @mock.MockDialer((_host, _port, _tls, _conf) => {
      let (c, s) = @mock.mock_pipe_pair()
      tg.spawn_bg(no_wait=true, () => {
        defer s.close()
        // Peek first 8 bytes: CancelRequest has len=16, code=80877102
        match s.read() {
          Some(first) =>
            if first.length() == 16 &&
              first[:] is [i32be(16), i32be(80877102), i32be(pid), i32be(sec)] {
              cancels_received.push((pid, sec))
              return
            } else {
              // Forward to normal PG server loop by re-creating or handling inline:
              // Actually distinguish via connect_with vs cancel by checking Startup version!
              ignore(first)
            }
          None => return
        }
      })
      (c : &@net.Transport)
    })
    let (c_tr, s_tr) = @mock.mock_pipe_pair()
    tg.spawn_bg() <| () => { run_mock_pg_server(s_tr) }
    let client = @pg.Client::connect_with(
      c_tr,
      Config(
        "127.0.0.1",
        database="demo",
        on_query=Some((sql, _ms, ok) => seen_queries.push((sql, ok))),
        dialer=Some(dialer),
      ),
    )
    defer client.close()
    assert_true(client.auto_pipeline_enabled())
    assert_eq(client.backend_key(), Some((1234, 5678)))
    // Out-of-band CancelRequest via dialer
    assert_true(client.cancel_query())
    @exec.pause()
    assert_eq(cancels_received, [(1234, 5678)])

    // Auto-pipeline batches concurrent queries into 1 flush
    let _ : Array[String?] = @exec.all([
      () => client.query_scalar("SELECT P1"),
      () => client.query_scalar("SELECT P2"),
      () => client.query_scalar("SELECT P3"),
    ])
    assert_eq(client.flush_count(), 1L)
    assert_eq(seen_queries.length(), 3)

    // COPY IN & COPY OUT
    let n_in = client.copy_in("COPY t FROM STDIN", [b"a,1\n", b"b,2\n"])
    assert_eq(n_in, 2L)
    let n_out = client.copy_out("COPY t TO STDOUT", chunk => {
      copy_chunks_out.push(chunk)
    })
    assert_eq(n_out, 2L)
    assert_eq(copy_chunks_out, [b"r1\n", b"r2\n"])

    // Pool concurrent transactions over dialer
    let pool_dialer = @mock.MockDialer((_h, _p, _t, _c) => {
      let (pc, ps) = @mock.mock_pipe_pair()
      tg.spawn_bg(no_wait=true, () => run_mock_pg_server(ps))
      (pc : &@net.Transport)
    })
    let pool_cfg = @pg.PoolConfig(
      Config("127.0.0.1", database="demo", dialer=Some(pool_dialer)),
      max_size=2,
    )
    @pg.with_pool(pool_cfg, pool => {
      let vals = @exec.all([
        () => pool.with_tx(tx => tx.query_scalar("SELECT T1")),
        () => pool.with_tx(tx => tx.query_scalar("SELECT T2")),
        () => pool.with_tx(tx => tx.query_scalar("SELECT T3")),
      ])
      assert_eq(vals, [
        Some("echo:SELECT T1"),
        Some("echo:SELECT T2"),
        Some("echo:SELECT T3"),
      ])
      assert_true(pool.total_count() <= 2)
      assert_true(pool.idle_count() >= 1)
    })
  }
}

///|
async fn test_pg_round2_regressions() -> Unit {
  // 1. Idle Client::next_notification wakes and preserves notification
  let (c_tr, s_tr) = @mock.mock_pipe_pair()
  @exec.with_task_group() <| tg => {
    tg.spawn_bg(() => {
      defer s_tr.close()
      let _ = s_tr.read()
      s_tr.write(encode_auth_ok() + b"Z\x00\x00\x00\x05I")
      @exec.sleep(15)
      let nbuf = @buffer.Buffer(capacity=32)
      nbuf.write_int_be(99)
      nbuf.write_string_utf8("ch_idle")
      nbuf.write_byte(b'\x00')
      nbuf.write_string_utf8("wake")
      nbuf.write_byte(b'\x00')
      s_tr.write(@pg_proto.encode_frame(b'A', nbuf.to_bytes()))
      for ;; {
        match (s_tr.read() catch { _ => None }) {
          Some(_) => ()
          None => return
        }
      }
    })
    let client = @pg.Client::connect_with(
      c_tr,
      Config("127.0.0.1", database="demo"),
    )
    defer client.close()
    let notif = @exec.with_timeout(2000, () => client.next_notification())
    assert_eq(notif.pid, 99)
    assert_eq(notif.channel, "ch_idle")
    assert_eq(notif.payload, "wake")
  }

  // 2. Escaped Tx is rejected + silent ROLLBACK on COMMIT raises Protocol
  let (c2, s2) = @mock.mock_pipe_pair()
  @exec.with_task_group() <| tg => {
    tg.spawn_bg(() => {
      defer s2.close()
      let _ = s2.read()
      s2.write(encode_auth_ok() + b"Z\x00\x00\x00\x05I")
      let dec = @pg_proto.Decoder()
      for ;; {
        let chunk = s2.read() catch { _ => return }
        match chunk {
          None => return
          Some(data) => {
            dec.push(data)
            let mut saw_sync = false
            while (dec.next_frame() catch { _ => return }) is Some(f) {
              if f.tag == b'Q' {
                let (sql, _) = pg_cstr(f.payload)
                let tag = if sql == "COMMIT" { "ROLLBACK" } else { "BEGIN" }
                s2.write(encode_cmd_complete(tag) + b"Z\x00\x00\x00\x05I")
              } else if f.tag == b'P' {
                s2.write(b"1\x00\x00\x00\x04")
              } else if f.tag == b'B' {
                s2.write(b"2\x00\x00\x00\x04")
              } else if f.tag == b'E' {
                s2.write(encode_cmd_complete("ROLLBACK"))
              } else if f.tag == b'S' {
                saw_sync = true
              } else if f.tag == b'X' {
                return
              }
            }
            if saw_sync {
              s2.write(b"Z\x00\x00\x00\x05I")
            }
          }
        }
      }
    })
    let client = @pg.Client::connect_with(
      c2,
      Config("127.0.0.1", database="demo"),
    )
    defer client.close()
    let escaped : Ref[@pg.Tx?] = { val: None, }
    let tx_res : Result[Unit, _] = Ok(
      client.with_tx(tx => escaped.val = Some(tx)),
    ) catch {
      e => Err(e)
    }
    assert_true(tx_res is Err(@pg.Protocol(_)))
    let stale_tx = escaped.val.unwrap()
    let use_after : Result[_, _] = Ok(@pg.Executor::query(stale_tx, "SELECT 1")) catch {
      e => Err(e)
    }
    assert_true(use_after is Err(Closed))
  }
}

///|
fn encode_pg_err(code : String, msg : String) -> Bytes {
  let b = @buffer.Buffer(capacity=32)
  b.write_byte(b'S')
  b.write_string_utf8("ERROR")
  b.write_byte(b'\x00')
  b.write_byte(b'C')
  b.write_string_utf8(code)
  b.write_byte(b'\x00')
  b.write_byte(b'M')
  b.write_string_utf8(msg)
  b.write_byte(b'\x00')
  b.write_byte(b'\x00')
  @pg_proto.encode_frame(b'E', b.to_bytes())
}

///|
async fn test_pg_round3_regressions() -> Unit {
  // 1. Concurrent next_notification() + query() without pump_once deadlock
  let (c1, s1) = @mock.mock_pipe_pair()
  @exec.with_task_group() <| tg => {
    tg.spawn_bg(() => {
      defer s1.close()
      let _ = s1.read()
      s1.write(encode_auth_ok() + b"Z\x00\x00\x00\x05I")
      let dec = @pg_proto.Decoder()
      for ;; {
        let chunk = s1.read() catch { _ => return }
        match chunk {
          None => return
          Some(data) => {
            dec.push(data)
            let mut send_reply = false
            while (dec.next_frame() catch { _ => return }) is Some(f) {
              if f.tag == b'S' {
                send_reply = true
              } else if f.tag == b'X' {
                return
              }
            }
            if send_reply {
              // Coalesce query result AND trailing NotificationResponse in 1 write
              let reply = b"1\x00\x00\x00\x042\x00\x00\x00\x04" +
                encode_row_desc_text("v", @pg_proto.OID_TEXT) +
                encode_data_row_text("ok") +
                encode_cmd_complete("SELECT 1") +
                b"Z\x00\x00\x00\x05I" +
                encode_notify(77, "ch_conc", "pong")
              s1.write(reply)
            }
          }
        }
      }
    })
    let client = @pg.Client::connect_with(
      c1,
      Config("127.0.0.1", database="demo"),
    )
    defer client.close()
    @exec.with_timeout(2000, () => {
      let n_task = tg.spawn(() => client.next_notification())
      @exec.sleep(10)
      let val : String? = client.query_scalar("SELECT $1", params=[1])
      assert_eq(val, Some("ok"))
      let n = n_task.wait()
      assert_eq(n.pid, 77)
      assert_eq(n.channel, "ch_conc")
      assert_eq(n.payload, "pong")
    })
  }

  // 2. 0A000 inside with_tx evicts poisoned statement from stmt_lru cleanly
  let (c2, s2) = @mock.mock_pipe_pair()
  let exec_calls : Ref[Int32] = { val: 0, }
  let parse_calls : Ref[Int32] = { val: 0, }
  @exec.with_task_group() <| tg => {
    tg.spawn_bg(() => {
      defer s2.close()
      let _ = s2.read()
      s2.write(encode_auth_ok() + b"Z\x00\x00\x00\x05I")
      let dec = @pg_proto.Decoder()
      let mut in_tx = false
      let mut aborted = false
      for ;; {
        let chunk = s2.read() catch { _ => return }
        match chunk {
          None => return
          Some(data) => {
            dec.push(data)
            let out = @buffer.Buffer(capacity=128)
            while (dec.next_frame() catch { _ => return }) is Some(f) {
              match f.tag {
                b'Q' => {
                  let (sql, _) = pg_cstr(f.payload)
                  if sql == "BEGIN" {
                    in_tx = true
                    aborted = false
                    out.write_bytesview(encode_cmd_complete("BEGIN"))
                  } else if sql == "ROLLBACK" || sql == "COMMIT" {
                    in_tx = false
                    aborted = false
                    out.write_bytesview(encode_cmd_complete(sql))
                  } else {
                    out.write_bytesview(encode_cmd_complete("OK"))
                  }
                  out.write_bytesview(
                    if in_tx {
                      b"Z\x00\x00\x00\x05T"
                    } else {
                      b"Z\x00\x00\x00\x05I"
                    },
                  )
                }
                b'P' => {
                  parse_calls.val += 1
                  out.write_bytesview(b"1\x00\x00\x00\x04")
                }
                b'B' => out.write_bytesview(b"2\x00\x00\x00\x04")
                b'D' => ()
                b'C' => out.write_bytesview(b"3\x00\x00\x00\x04")
                b'E' => {
                  exec_calls.val += 1
                  if exec_calls.val == 2 {
                    aborted = true
                    out.write_bytesview(
                      encode_pg_err(
                        "0A000", "cached plan must not change result type",
                      ),
                    )
                  } else {
                    out.write_bytesview(
                      encode_row_desc_text("v", @pg_proto.OID_TEXT),
                    )
                    out.write_bytesview(
                      encode_data_row_text("exec_" + exec_calls.val.to_string()),
                    )
                    out.write_bytesview(encode_cmd_complete("SELECT 1"))
                  }
                }
                b'S' => {
                  let status : Bytes = if aborted {
                    b"Z\x00\x00\x00\x05E"
                  } else if in_tx {
                    b"Z\x00\x00\x00\x05T"
                  } else {
                    b"Z\x00\x00\x00\x05I"
                  }
                  out.write_bytesview(status)
                }
                b'X' => return
                _ => ()
              }
            }
            let bs = out.to_bytes()
            if !bs.is_empty() {
              s2.write(bs)
            }
          }
        }
      }
    })
    let client = @pg.Client::connect_with(
      c2,
      Config("127.0.0.1", database="demo"),
    )
    defer client.close()
    // 1st tx prepares s1 cleanly
    let r1 : String? = client.with_tx(tx => {
      tx.query_scalar("SELECT $1", params=[1])
    })
    assert_eq(r1, Some("exec_1"))
    assert_eq(parse_calls.val, 1)
    // 2nd tx hits 0A000 inside aborted tx: raises Server(0A000) & evicts poisoned s1
    let r2 : Result[String?, _] = Ok(
      client.with_tx(tx => tx.query_scalar("SELECT $1", params=[2])),
    ) catch {
      e => Err(e)
    }
    assert_true(r2 is Err(@pg.Server(_)))
    // 3rd tx re-prepares s2 cleanly and succeeds!
    let r3 : String? = client.with_tx(tx => {
      tx.query_scalar("SELECT $1", params=[3])
    })
    assert_eq(r3, Some("exec_3"))
    assert_eq(parse_calls.val, 2)
  }

  // 3. COPY IN start timeout closes connection rather than leaving pool poisoned
  let (c3, s3) = @mock.mock_pipe_pair()
  @exec.with_task_group() <| tg => {
    tg.spawn_bg(() => {
      defer s3.close()
      let _ = s3.read()
      s3.write(encode_auth_ok() + b"Z\x00\x00\x00\x05I")
      // Deliberately stall after receiving COPY FROM STDIN
      for ;; {
        match (s3.read() catch { _ => None }) {
          Some(_) => ()
          None => return
        }
      }
    })
    let client = @pg.Client::connect_with(
      c3,
      Config("127.0.0.1", database="demo", query_timeout_ms=30),
    )
    defer client.close()
    let copy_res : Result[Int64, _] = Ok(
      client.copy_in("COPY t FROM STDIN", [b"a,1\n"]),
    ) catch {
      e => Err(e)
    }
    assert_true(copy_res is Err(Timeout))
    assert_true(client.is_closed())
  }

  // 4. COPY IN phase-2 (CopyDone) timeout closes connection rather than leaving pool poisoned
  let (c4, s4) = @mock.mock_pipe_pair()
  @exec.with_task_group() <| tg => {
    tg.spawn_bg(() => {
      defer s4.close()
      let _ = s4.read()
      s4.write(encode_auth_ok() + b"Z\x00\x00\x00\x05I")
      let dec = @pg_proto.Decoder()
      for ;; {
        match (s4.read() catch { _ => None }) {
          Some(data) => {
            dec.push(data)
            while (dec.next_frame() catch { _ => return }) is Some(f) {
              if f.tag == b'Q' {
                // Reply with CopyInResponse ('G'), 1 column text format, then stall on CopyDone
                s4.write(@pg_proto.encode_frame(b'G', b"\x00\x00\x01\x00\x00"))
              } else if f.tag == b'X' {
                return
              }
            }
          }
          None => return
        }
      }
    })
    let client = @pg.Client::connect_with(
      c4,
      Config("127.0.0.1", database="demo", query_timeout_ms=30),
    )
    defer client.close()
    let copy_res : Result[Int64, _] = Ok(
      client.copy_in("COPY t FROM STDIN", [b"a,1\n"]),
    ) catch {
      e => Err(e)
    }
    assert_true(copy_res is Err(Timeout))
    assert_true(client.is_closed())
  }
}

///|
/// Minimal mock backend: completes the startup handshake (optionally answering
/// `SSLRequest` with `ssl_reply`) and then never answers queries unless
/// `on_sync` is provided (called for each client `Sync` frame).
async fn run_stall_pg_server(
  server : &@net.Transport,
  ssl_reply~ : Bytes? = None,
  backend_key~ : Bool = false,
  on_sync~ : (() -> Bytes)? = None,
) -> Unit {
  defer server.close()
  if ssl_reply is Some(reply) {
    let _ = server.read() catch { _ => return }
    server.write(reply)
  }
  guard (server.read() catch { _ => None }) is Some(_) else { return }
  let hello = @buffer.Buffer(capacity=64)
  if backend_key {
    hello.write_bytesview(
      @pg_proto.encode_frame(b'K', b"\x00\x00\x00\x07\x00\x00\x00\x09"),
    )
  }
  hello.write_bytesview(encode_auth_ok())
  hello.write_bytesview(b"Z\x00\x00\x00\x05I")
  server.write(hello.to_bytes())
  let dec = @pg_proto.Decoder()
  for ;; {
    match (server.read() catch { _ => None }) {
      None => return
      Some(data) => {
        dec.push(data)
        while (dec.next_frame() catch { _ => return }) is Some(f) {
          if f.tag == b'S' && on_sync is Some(reply) {
            server.write(reply())
          }
        }
      }
    }
  }
}

///|
async fn test_pg_round4_regressions() -> Unit {
  // 1. sslmode=prefer|allow make TLS optional; require/verify-* stay strict
  for mode in ["prefer", "allow"] {
    let cfg = @pg.Config::from_url("postgres://u@h/db?sslmode=\{mode}")
    assert_true(cfg.tls is StartTls)
    assert_true(cfg.tls_optional)
  }
  for mode in ["require", "verify-ca", "verify-full", "disable"] {
    let cfg = @pg.Config::from_url("postgres://u@h/db?sslmode=\{mode}")
    assert_false(cfg.tls_optional)
  }
  let peer_cfg = @pg.PeerConfig::from_hosts(
    ["10.0.0.1"],
    node=Config("", database="app", tls=StartTls, tls_optional=true),
  )
  assert_true(peer_cfg.node.tls_optional)

  // 2. Server refusing SSLRequest ('N'): optional TLS continues in plaintext
  let (c1, s1) = @mock.mock_pipe_pair()
  @exec.with_task_group() <| tg => {
    tg.spawn_bg(() => run_stall_pg_server(s1, ssl_reply=Some(b"N")))
    let client = @pg.Client::connect_with(
      c1,
      Config("127.0.0.1", database="demo", tls=StartTls, tls_optional=true),
    )
    defer client.close()
    assert_eq(c1.tls_upgrade_count(), 0)
    assert_false(client.is_closed())

    // 3. More than 65535 parameters is rejected before touching the wire
    let too_many : Array[&@pg_proto.ToParam] = Array::make(65536, 1)
    let res : Result[@pg.QueryResult, _] = Ok(
      client.query("SELECT 1", params=too_many),
    ) catch {
      e => Err(e)
    }
    assert_true(res is Err(Protocol("too many parameters")))
    assert_false(client.is_closed())
  }
  // ... while strict StartTLS fails.
  let (c2, s2) = @mock.mock_pipe_pair()
  @exec.with_task_group() <| tg => {
    tg.spawn_bg(() => run_stall_pg_server(s2, ssl_reply=Some(b"N")))
    let res : Result[@pg.Client, _] = Ok(
      @pg.Client::connect_with(
        c2,
        Config("127.0.0.1", database="demo", tls=StartTls),
      ),
    ) catch {
      e => Err(e)
    }
    assert_true(res is Err(Transport(_)))
  }

  // 4. Unconsumed notifications are capped (oldest dropped)
  let (c3, s3) = @mock.mock_pipe_pair()
  @exec.with_task_group() <| tg => {
    tg.spawn_bg(() => {
      run_stall_pg_server(
        s3,
        on_sync=Some(() => {
          let out = @buffer.Buffer(capacity=64 * 1100)
          for i in 0..<1100 {
            out.write_bytesview(encode_notify(i, "ch", "p"))
          }
          out.write_bytesview(b"Z\x00\x00\x00\x05I")
          out.to_bytes()
        }),
      )
    })
    let client = @pg.Client::connect_with(
      c3,
      Config("127.0.0.1", database="demo"),
    )
    defer client.close()
    client.ping()
    let got : Array[Int32] = []
    while client.try_next_notification() is Some(n) {
      got.push(n.pid)
    }
    assert_eq(got.length(), 1024)
    assert_eq(got[0], 1100 - 1024)
    assert_eq(got[got.length() - 1], 1099)
  }

  // 5. cancel_on_timeout only cancels when ours is the sole in-flight query
  let dials : Ref[Int32] = { val: 0, }
  @exec.with_task_group() <| tg => {
    let dialer = @mock.MockDialer((_host, _port, _tls, _conf) => {
      dials.val += 1
      let (c, s) = @mock.mock_pipe_pair()
      if dials.val == 1 {
        tg.spawn_bg(no_wait=true, () => run_stall_pg_server(s, backend_key=true))
      } else {
        // CancelRequest connection: read the request, then hang up.
        tg.spawn_bg(no_wait=true, () => {
          defer s.close()
          let _ = s.read() catch { _ => None }
        })
      }
      (c : &@net.Transport)
    })
    let client = @pg.Client::connect(
      Config(
        "127.0.0.1",
        database="demo",
        query_timeout_ms=40,
        cancel_on_timeout=true,
        dialer=Some(dialer),
      ),
    )
    defer client.close()
    assert_eq(dials.val, 1)
    // Two concurrent queries time out: neither may cancel the other's work.
    let errs = @exec.all([
      () => {
        let _ = client.query("SELECT A") catch { e => return Some(e) }
        None
      },
      () => {
        let _ = client.query("SELECT B") catch { e => return Some(e) }
        None
      },
    ])
    assert_true(errs[0] is Some(Timeout))
    assert_true(errs[1] is Some(Timeout))
    assert_eq(dials.val, 1)
  }
  // A lone timed-out query does send a CancelRequest.
  let dials2 : Ref[Int32] = { val: 0, }
  @exec.with_task_group() <| tg => {
    let dialer = @mock.MockDialer((_host, _port, _tls, _conf) => {
      dials2.val += 1
      let (c, s) = @mock.mock_pipe_pair()
      if dials2.val == 1 {
        tg.spawn_bg(no_wait=true, () => run_stall_pg_server(s, backend_key=true))
      } else {
        tg.spawn_bg(no_wait=true, () => {
          defer s.close()
          let _ = s.read() catch { _ => None }
        })
      }
      (c : &@net.Transport)
    })
    let client = @pg.Client::connect(
      Config(
        "127.0.0.1",
        database="demo",
        query_timeout_ms=40,
        cancel_on_timeout=true,
        dialer=Some(dialer),
      ),
    )
    defer client.close()
    let res : Result[@pg.QueryResult, _] = Ok(client.query("SELECT A")) catch {
      e => Err(e)
    }
    assert_true(res is Err(Timeout))
    assert_eq(dials2.val, 2)
  }
}

///|
async fn test_pg_round5_regressions() -> Unit {
  // 1. with_tx external cancellation with query_timeout_ms=0 closes cleanly instead of hanging
  let (c1, s1) = @mock.mock_pipe_pair()
  @exec.with_task_group() <| tg => {
    tg.spawn_bg(no_wait=true, () => {
      defer s1.close()
      let _ = s1.read() catch { _ => return }
      s1.write(encode_auth_ok() + b"Z\x00\x00\x00\x05I")
      let dec = @pg_proto.Decoder()
      for ;; {
        match (s1.read() catch { _ => None }) {
          None => return
          Some(data) => {
            dec.push(data)
            while (dec.next_frame() catch { _ => return }) is Some(f) {
              if f.tag == b'Q' {
                s1.write(encode_cmd_complete("BEGIN") + b"Z\x00\x00\x00\x05T")
                // Stall on subsequent SELECT inside the transaction
                for ;; {
                  match (s1.read() catch { _ => None }) {
                    Some(_) => ()
                    None => return
                  }
                }
              }
            }
          }
        }
      }
    })
    let client = @pg.Client::connect_with(
      c1,
      Config("127.0.0.1", database="demo", query_timeout_ms=0),
    )
    defer client.close()
    let tx_err : Result[Unit, _] = Ok(
      @exec.with_timeout(30, () => {
        client.with_tx(tx => {
          let _ = tx.query("SELECT pg_sleep(10)")
        })
      }),
    ) catch {
      e => Err(e)
    }
    assert_true(tx_err is Err(@exec.TimeoutError))
    assert_true(client.is_closed())
  }

  // 2. Pool discards a connection whose in-flight timed-out query is abandoned
  let pool_dials : Ref[Int32] = { val: 0, }
  @exec.with_task_group() <| tg => {
    let dialer = @mock.MockDialer((_host, _port, _tls, _conf) => {
      pool_dials.val += 1
      let id = pool_dials.val
      let (c, s) = @mock.mock_pipe_pair()
      if id == 1 {
        tg.spawn_bg(no_wait=true, () => run_stall_pg_server(s))
      } else {
        tg.spawn_bg(no_wait=true, () => {
          defer s.close()
          let _ = s.read() catch { _ => return }
          s.write(encode_auth_ok() + b"Z\x00\x00\x00\x05I")
          let dec = @pg_proto.Decoder()
          for ;; {
            match (s.read() catch { _ => None }) {
              None => return
              Some(data) => {
                dec.push(data)
                while (dec.next_frame() catch { _ => return }) is Some(f) {
                  if f.tag == b'S' {
                    s.write(b"Z\x00\x00\x00\x05I")
                  }
                }
              }
            }
          }
        })
      }
      (c : &@net.Transport)
    })
    let pcfg = @pg.PoolConfig(
      Config(
        "127.0.0.1",
        database="demo",
        query_timeout_ms=25,
        dialer=Some(dialer),
      ),
      max_size=1,
    )
    let pool = @pg.Pool(pcfg)
    defer pool.close()
    let r1 : Result[Unit, _] = Ok(
      pool.with_conn(c => {
        let _ = c.query("SELECT slow")
      }),
    ) catch {
      e => Err(e)
    }
    assert_true(r1 is Err(@pg.Timeout))
    // Connection 1 had abandoned in-flight work, so Pool must discard it (idle == 0, total == 0)
    assert_eq(pool.idle_count(), 0)
    assert_eq(pool.total_count(), 0)
    // Next checkout opens a clean second connection
    pool.with_conn(c => c.ping())
    assert_eq(pool_dials.val, 2)
    assert_eq(pool.idle_count(), 1)
  }

  // 3. cancel_on_timeout does NOT send CancelRequest when timing out on tx_active gate
  let dials3 : Ref[Int32] = { val: 0, }
  @exec.with_task_group() <| tg => {
    let dialer = @mock.MockDialer((_host, _port, _tls, _conf) => {
      dials3.val += 1
      let (c, s) = @mock.mock_pipe_pair()
      tg.spawn_bg(no_wait=true, () => {
        defer s.close()
        let _ = s.read() catch { _ => return }
        s.write(encode_auth_ok() + b"Z\x00\x00\x00\x05I")
        let dec = @pg_proto.Decoder()
        for ;; {
          match (s.read() catch { _ => None }) {
            None => return
            Some(data) => {
              dec.push(data)
              while (dec.next_frame() catch { _ => return }) is Some(f) {
                if f.tag == b'Q' {
                  let (sql, _) = pg_cstr(f.payload)
                  let z : Bytes = if sql == "BEGIN" {
                    b"Z\x00\x00\x00\x05T"
                  } else {
                    b"Z\x00\x00\x00\x05I"
                  }
                  s.write(encode_cmd_complete(sql) + z)
                }
              }
            }
          }
        }
      })
      (c : &@net.Transport)
    })
    let client = @pg.Client::connect(
      Config(
        "127.0.0.1",
        database="demo",
        query_timeout_ms=25,
        cancel_on_timeout=true,
        dialer=Some(dialer),
      ),
    )
    defer client.close()
    let tx_done : Ref[Bool] = { val: false, }
    let waiter_err : Ref[Error?] = { val: None, }
    @exec.with_task_group() <| sub => {
      sub.spawn_bg(() => {
        client.with_tx(_tx => {
          @exec.sleep(60)
          tx_done.val = true
        })
      })
      sub.spawn_bg(() => {
        @exec.sleep(5)
        let _ = client.query("SELECT gated") catch {
          e => {
            waiter_err.val = Some(e)
            return
          }
        }
      })
    }
    assert_true(tx_done.val)
    assert_true(waiter_err.val is Some(@pg.Timeout))
    // CancelRequest would have caused a 2nd dial; must remain 1
    assert_eq(dials3.val, 1)
  }

  // 4. Coalesced trailing 'A' frame in handshake packet is immediately available
  let (c4, s4) = @mock.mock_pipe_pair()
  @exec.with_task_group() <| tg => {
    tg.spawn_bg(no_wait=true, () => {
      defer s4.close()
      let _ = s4.read() catch { _ => return }
      s4.write(
        encode_auth_ok() +
        b"Z\x00\x00\x00\x05I" +
        encode_notify(42, "boot_ch", "ready"),
      )
      let _ = s4.read() catch { _ => None }
    })
    let client = @pg.Client::connect_with(
      c4,
      Config("127.0.0.1", database="demo"),
    )
    defer client.close()
    guard client.try_next_notification() is Some(n) else {
      fail("expected buffered startup notification")
    }
    assert_eq((n.pid, n.channel, n.payload), (42, "boot_ch", "ready"))
  }

  // 5. URI & error checks: PeerConfig::from_url, multi-host guard, sslnegotiation=direct, sslrootcert, InvalidPeerConfig
  let pcfg = @pg.PeerConfig::from_url(
    "postgres://alice:pw@h1:5432,h2:5433/app?sslmode=verify-ca&sslrootcert=/tmp/ca.pem",
  )
  assert_eq(pcfg.peers.length(), 2)
  assert_eq(pcfg.peers[0], Peer("h1", 5432))
  assert_eq(pcfg.peers[1], Peer("h2", 5433))
  assert_eq(pcfg.node.tls_config.ca_pem_path, Some("/tmp/ca.pem"))

  let multi_single : Result[@pg.Config, _] = Ok(
    @pg.Config::from_url("postgres://u@h1,h2/db"),
  ) catch {
    e => Err(e)
  }
  assert_true(multi_single is Err(Protocol(_)))

  let direct_only = @pg.Config::from_url(
    "postgres://u@h1/db?sslnegotiation=direct",
  )
  assert_true(direct_only.tls is On)

  let conflict_tls : Result[@pg.Config, _] = Ok(
    @pg.Config::from_url(
      "postgres://u@h1/db?sslmode=disable&sslnegotiation=direct",
    ),
  ) catch {
    e => Err(e)
  }
  assert_true(conflict_tls is Err(Protocol(_)))

  let empty_peers_err : Result[@pg.PeerClient, _] = Ok(
    @pg.PeerClient::connect(PeerConfig([], node=Config("", database="demo"))),
  ) catch {
    e => Err(e)
  }
  assert_true(empty_peers_err is Err(Protocol(_)))
}

///|
async fn test_pg_structured_log() -> Unit {
  @log.reset()
  defer @log.reset()
  let logs : Array[(@log.Level, String)] = []
  @log.setup(level=Info, format=Text)
  @log.set_sink((lv, line) => logs.push((lv, line)))

  @exec.with_task_group() <| tg => {
    let (c_tr, s_tr) = @mock.mock_pipe_pair()
    tg.spawn_bg(() => run_mock_pg_server(s_tr))
    let client = @pg.Client::connect_with(
      c_tr,
      Config("127.0.0.1", port=5432, database="demo"),
    )
    defer client.close()

    let _ = client.query("SELECT $1, $2", params=[
      (42 : &@pg_proto.ToParam),
      ("alice" : &@pg_proto.ToParam),
    ])
    let fail_res : Result[@pg.QueryResult, _] = Ok(
      client.query("SELECT FAIL_SQL"),
    ) catch {
      e => Err(e)
    }
    assert_true(fail_res is Err(Server(_)))

    let ok_logs = logs.filter(pair => pair.1.contains("SELECT $1, $2"))
    let fail_logs = logs.filter(pair => pair.1.contains("SELECT FAIL_SQL"))
    assert_eq(ok_logs.length(), 1)
    assert_eq(fail_logs.length(), 1)

    assert_eq(ok_logs[0].0, Info)
    assert_true(ok_logs[0].1.contains("[pg]"))
    assert_true(ok_logs[0].1.contains("host=127.0.0.1:5432"))
    assert_true(ok_logs[0].1.contains("db=demo"))
    assert_true(ok_logs[0].1.contains("params=\"[$1=42, $2=\\\"alice\\\"]\""))
    assert_true(ok_logs[0].1.contains("ok=true"))
    assert_true(ok_logs[0].1.contains("ms="))

    assert_eq(fail_logs[0].0, Error)
    assert_true(fail_logs[0].1.contains("ok=false"))
    assert_true(fail_logs[0].1.contains("err=\"syntax error\""))
    assert_true(fail_logs[0].1.contains("ms="))
  }
}

///|
test "peer URL list shares PostgreSQL settings" {
  let cfg = @pg.PeerConfig::from_url(
    "postgres://alice@db1/app, postgres://alice@db2:5433/app",
  )
  assert_eq(cfg.peers, [Peer("db1", 5432), Peer("db2", 5433)])
  assert_eq(cfg.node.database, "app")
}
