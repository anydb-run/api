///|
test "pg native tcp loopback" {
  @sys.run(() => {
    let plat = @sys.active_platform().unwrap()
    let drv = @sys.active_driver().unwrap()
    let listener = plat.listen_tcp(
      drv,
      "127.0.0.1",
      0,
      @trait.SockCfg::default(),
    )
    let port = listener.local_port()
    @exec.with_task_group() <| tg => {
      tg.spawn_bg() <| () => {
        defer listener.close()
        let (tr, _) = listener.accept().unwrap()
        run_mock_pg_server(tr)
      }
      let client = @pg.Client::connect(
        Config("127.0.0.1", port~, database="demo", username=Some("alice")),
      )
      defer client.close()
      let vals = @exec.all([
        () => client.query_scalar("SELECT 1"),
        () => client.query_scalar("SELECT 2"),
      ])
      assert_eq(vals, [Some("echo:SELECT 1"), Some("echo:SELECT 2")])
    }
  })
}

///|
test "pg live docker integration" {
  if @env.get_env_var("ANYDB_LIVE_DOCKER") != Some("1") {
    return
  }
  @sys.run(() => {
    let cfg = @pg.Config::from_url(
      "postgres://postgres:postgres@127.0.0.1:15432/demo",
    )
    let client = @pg.Client::connect(cfg)
    defer client.close()
    // Prepared statement + LRU hit on PostgreSQL 19 (SCRAM-SHA-256)
    let _ = client.exec("DROP TABLE IF EXISTS anydb_live_t")
    let _ = client.exec(
      "CREATE TABLE anydb_live_t (id INT PRIMARY KEY, name TEXT NOT NULL)",
    )
    let _ = client.exec("INSERT INTO anydb_live_t (id, name) VALUES ($1, $2)", params=[
      1L, "alice",
    ])
    let _ = client.exec("INSERT INTO anydb_live_t (id, name) VALUES ($1, $2)", params=[
      2L, "bob",
    ])
    let both = @exec.all([
      () => {
        client.query_scalar("SELECT name FROM anydb_live_t WHERE id = $1", params=[
          1L,
        ])
      },
      () => {
        client.query_scalar("SELECT name FROM anydb_live_t WHERE id = $1", params=[
          2L,
        ])
      },
    ])
    assert_eq(both, [Some("alice"), Some("bob")])
    // LISTEN / NOTIFY
    let _ = client.exec("LISTEN anydb_ch")
    let _ = client.exec("NOTIFY anydb_ch, 'live_ok'")
    let notif = client.next_notification()
    assert_eq(notif.channel, "anydb_ch")
    assert_eq(notif.payload, "live_ok")
    // Transaction rollback safety + commit
    let mut rolled_back = false
    try {
      let _ : Unit = client.with_tx(tx => {
        let _ = tx.exec("INSERT INTO anydb_live_t (id, name) VALUES ($1, $2)", params=[
          3L, "charlie",
        ])
        fail("force rollback")
      })
    } catch {
      _ => rolled_back = true
    }
    assert_true(rolled_back)
    let c_after_rb : String? = client.query_scalar(
      "SELECT name FROM anydb_live_t WHERE id = $1",
      params=[3L],
    )
    assert_eq(c_after_rb, None)
    let _ = client.exec("DROP TABLE anydb_live_t")

    // Peer failover from closed port 15999 -> live peer 15433
    let peer_cfg = @pg.PeerConfig::from_hosts(
      ["127.0.0.1:15999", "127.0.0.1:15433"],
      node=Config(
        "",
        database="demo",
        username=Some("postgres"),
        password=Some("postgres"),
      ),
    )
    let peer_client = @pg.PeerClient::connect(peer_cfg)
    defer peer_client.close()
    assert_eq(peer_client.active_peer().unwrap().port, 15433)
    let one : Int64? = peer_client.read_only().query_scalar("SELECT 42::bigint")
    assert_eq(one, Some(42L))

    // Cached prepared statement binary result format (1st run text, 2nd run binary)
    let sql_types =
      #|SELECT
      #|  true AS b,
      #|  (-5)::int2 AS i2,
      #|  $1::int4 AS i4,
      #|  (-9223372036854775808)::int8 AS i8,
      #|  25::oid AS o,
      #|  1.5::float4 AS f4,
      #|  3.141592653589793::float8 AS f8,
      #|  decode('00feff', 'hex') AS bin,
      #|  '01020304-0506-0708-090a-0b0c0d0e0f10'::uuid AS u,
      #|  '{"k":1}'::jsonb AS j,
      #|  NULL::int4 AS nul,
      #|  '2026-01-02 03:04:05'::timestamp AS ts
    let r_text = client.query(sql_types, params=[123456])
    let r_bin = client.query(sql_types, params=[123456])
    let row_t = r_text.rows[0]
    let row_b = r_bin.rows[0]
    assert_eq(row_t.columns[0].format, 0)
    assert_eq(row_b.columns[0].format, 1)
    assert_eq(row_b.columns[11].format, 0)
    assert_eq(row_b.values, row_t.values)
    assert_eq(row_b[7], @pg_proto.Value::Bytes(b"\x00\xfe\xff"))
    assert_eq(row_b[10], @pg_proto.Value::Null)

    // Pool + COPY IN / COPY OUT + real CancelRequest (`SELECT pg_sleep(5)` -> SQLSTATE 57014)
    assert_true(client.backend_key() is Some(_))
    let cancel_caught : Ref[Bool] = { val: false, }
    let _ = @exec.join2(
      () => {
        try {
          let _ = client.exec("SELECT pg_sleep(5)")
        } catch {
          Server(e) if e.code == "57014" => cancel_caught.val = true
          err => raise err
        }
      },
      () => {
        @exec.sleep(100)
        assert_true(client.cancel_query())
      },
    )
    assert_true(cancel_caught.val)
    let _ = client.exec("DROP TABLE IF EXISTS anydb_copy_t")
    let _ = client.exec("CREATE TABLE anydb_copy_t (id INT, label TEXT)")
    let copied_in = client.copy_in("COPY anydb_copy_t FROM STDIN", [
      b"10\talpha\n", b"20\tbeta\n",
    ])
    assert_eq(copied_in, 2L)
    let exported : Array[Bytes] = []
    let copied_out = client.copy_out("COPY anydb_copy_t TO STDOUT", chunk => {
      exported.push(chunk)
    })
    assert_eq(copied_out, 2L)
    assert_eq(exported.length(), 2)
    let _ = client.exec("DROP TABLE anydb_copy_t")

    @pg.with_pool(PoolConfig(cfg, max_size=2), pool => {
      let pooled : Array[Int64?] = @exec.all([
        () => pool.with_tx(tx => tx.query_scalar("SELECT 101::bigint")),
        () => pool.with_tx(tx => tx.query_scalar("SELECT 202::bigint")),
        () => pool.with_tx(tx => tx.query_scalar("SELECT 303::bigint")),
      ])
      assert_eq(pooled, [Some(101L), Some(202L), Some(303L)])
    })
  })
}
