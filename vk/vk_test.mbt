///|
fn resp_bulk(s : String) -> Bytes {
  let raw = @utf8.encode(s)
  let buf = @buffer.Buffer(capacity=raw.length() + 16)
  buf.write_byte(b'$')
  buf.write_string_utf8(raw.length().to_string())
  buf.write_bytesview(b"\r\n")
  buf.write_bytesview(raw)
  buf.write_bytesview(b"\r\n")
  buf.to_bytes()
}

///|
fn resp_simple(s : String) -> Bytes {
  @utf8.encode("+\{s}\r\n")
}

///|
fn resp_int(v : Int64) -> Bytes {
  @utf8.encode(":\{v}\r\n")
}

///|
fn resp_null() -> Bytes {
  b"_\r\n"
}

///|
fn resp_err(msg : String) -> Bytes {
  @utf8.encode("-\{msg}\r\n")
}

///|
priv struct MockVkState {
  kv : Map[String, String]
  mut incr_calls : Int32
  mut fail_after : Int32
  mut handled : Int32
  mut script_loaded : Bool
}

///|
fn parse_resp_commands(buf : Bytes) -> (Array[Array[String]], Bytes) {
  let mut view = buf[:]
  let cmds : Array[Array[String]] = []
  while view.length() > 0 {
    if view[0] != b'*' {
      break
    }
    guard view.find(b"\r\n") is Some(hdr_end) else { break }
    let count = @string.parse_int(@utf8.decode_lossy(view[1:hdr_end])) catch {
      _ => break
    }
    let mut cur = view[hdr_end + 2:]
    let args : Array[String] = []
    let mut incomplete = false
    for _ in 0..<count {
      if cur.length() == 0 || cur[0] != b'$' {
        incomplete = true
        break
      }
      guard cur.find(b"\r\n") is Some(l_end) else {
        incomplete = true
        break
      }
      let len = @string.parse_int(@utf8.decode_lossy(cur[1:l_end])) catch {
        _ => {
          incomplete = true
          break
        }
      }
      let after_len = cur[l_end + 2:]
      if after_len.length() < len + 2 {
        incomplete = true
        break
      }
      args.push(@utf8.decode_lossy(after_len[:len]))
      cur = after_len[len + 2:]
    }
    if incomplete {
      break
    }
    cmds.push(args)
    view = cur
  }
  (cmds, view.to_owned())
}

///|
async fn run_mock_vk_server(
  server : &@net.Transport,
  state~ : MockVkState = {
    kv: Map([]),
    incr_calls: 0,
    fail_after: -1,
    handled: 0,
    script_loaded: false,
  },
) -> Unit {
  defer server.close()
  let mut buf = b""
  let mut in_multi = false
  let queued : Array[Array[String]] = []
  async fn exec_one(args : Array[String]) -> Bytes {
    if args.is_empty() {
      return resp_err("ERR empty")
    }
    match args[0] {
      "HELLO" => b"%1\r\n$6\r\nserver\r\n$6\r\nvalkey\r\n"
      "SELECT" => resp_simple("OK")
      "PING" =>
        if args.length() > 1 {
          resp_bulk(args[1])
        } else {
          resp_simple("PONG")
        }
      "SET" => {
        state.kv[args[1]] = args[2]
        resp_simple("OK")
      }
      "GET" =>
        match state.kv.get(args[1]) {
          Some(v) => resp_bulk(v)
          None => resp_null()
        }
      "INCR" => {
        state.incr_calls += 1
        let cur = match state.kv.get(args[1]) {
          Some(s) => @string.parse_int64(s) catch { _ => 0L }
          None => 0L
        }
        let next = cur + 1L
        state.kv[args[1]] = next.to_string()
        resp_int(next)
      }
      "SLEEP" => {
        let ms = @string.parse_int(args[1]) catch { _ => 20 }
        @exec.sleep(ms)
        resp_simple("AWAKE")
      }
      "ECHO_WITH_PUSH" => {
        let out = @buffer.Buffer(capacity=64)
        out.write_bytesview(b">2\r\n$4\r\npush\r\n$5\r\nhello\r\n")
        out.write_bytesview(resp_bulk(args[1]))
        out.to_bytes()
      }
      "SCRIPT" => {
        state.script_loaded = true
        resp_bulk("deadbeef")
      }
      "EVAL" => {
        state.script_loaded = true
        resp_bulk("script-ok:" + args[3])
      }
      "EVALSHA" =>
        if !state.script_loaded {
          resp_err("NOSCRIPT No matching script")
        } else {
          resp_bulk("script-ok:" + args[3])
        }
      _ => resp_simple("OK")
    }
  }

  for ;; {
    let chunk = server.read() catch { _ => return }
    match chunk {
      None => return
      Some(data) => {
        let combined = @buffer.Buffer(capacity=buf.length() + data.length())
        combined.write_bytesview(buf)
        combined.write_bytesview(data)
        let (cmds, rest) = parse_resp_commands(combined.to_bytes())
        buf = rest
        for args in cmds {
          state.handled += 1
          if state.fail_after >= 0 && state.handled > state.fail_after {
            return
          }
          if args[0] == "MULTI" {
            in_multi = true
            queued.clear()
            server.write(resp_simple("OK"))
          } else if args[0] == "DISCARD" {
            in_multi = false
            queued.clear()
            server.write(resp_simple("OK"))
          } else if args[0] == "EXEC" {
            in_multi = false
            let out = @buffer.Buffer(capacity=64)
            out.write_byte(b'*')
            out.write_string_utf8(queued.length().to_string())
            out.write_bytesview(b"\r\n")
            for q in queued {
              out.write_bytesview(exec_one(q))
            }
            queued.clear()
            server.write(out.to_bytes())
          } else if in_multi {
            queued.push(args)
            server.write(resp_simple("QUEUED"))
          } else {
            let reply = exec_one(args)
            server.write(reply)
          }
        }
      }
    }
  }
}

///|
async fn test_vk_pipelining_tx_push_and_cancel() -> Unit {
  let (c_tr, s_tr) = @mock.mock_pipe_pair()
  @exec.with_task_group() <| tg => {
    tg.spawn_bg(() => run_mock_vk_server(s_tr))
    let client = @vk.Client::connect_with(
      c_tr,
      Config("127.0.0.1", database=Some(0)),
    )
    defer client.close()
    assert_eq(@vk.ping(client), "PONG")
    assert_eq(@vk.set(client, "k1", "v1"), Some("OK"))
    assert_eq(@vk.get(client, "k1"), Some("v1"))
    assert_eq(@vk.get(client, "missing"), (None : String?))

    // Concurrent pipelining via @exec.all on ONE Client
    let incrs = @exec.all([
      () => @vk.incr(client, "cnt"),
      () => @vk.incr(client, "cnt"),
      () => @vk.incr(client, "cnt"),
    ])
    assert_eq(incrs, [1L, 2L, 3L])

    // Explicit pipeline
    let piped = client.pipeline([["SET", "p1", "a"], ["GET", "p1"]])
    assert_eq(piped[1].as_text(), Some("a"))

    // Push frame routed asynchronously without breaking FIFO replies
    let echo_r : String = @vk.cmd_as(client, ["ECHO_WITH_PUSH", "val"])
    assert_eq(echo_r, "val")
    let push = client.next_push()
    assert_true(push is Push(_))

    // Cancellation safety under @exec.race
    let winner = @exec.race([
      () => {
        let _ = client.cmd(["SLEEP", 80])
        "slow"
      },
      () => {
        @exec.sleep(10)
        "fast"
      },
    ])
    assert_eq(winner, "fast")
    assert_eq(@vk.get(client, "k1"), Some("v1"))

    // Exclusive MULTI/EXEC transaction
    let tx_res = client.with_tx(tx => {
      ignore(tx.cmd(["SET", "txk", "txv"]))
      ignore(tx.cmd(["INCR", "cnt"]))
    })
    assert_true(tx_res is Some(_))
    assert_eq(@vk.get(client, "txk"), Some("txv"))

    // Script helper: computes SHA1 locally, falls back to EVAL on NOSCRIPT, then hits EVALSHA
    let script = @vk.Script("return KEYS[1]")
    let sr = script.invoke(client, keys=["k_arg"])
    assert_eq(sr.as_text(), Some("script-ok:k_arg"))
    let sr2 = script.invoke(client, keys=["k_arg2"])
    assert_eq(sr2.as_text(), Some("script-ok:k_arg2"))
  }
}

///|
async fn test_vk_peer_readonly_retry_and_write_safety() -> Unit {
  let state1 : MockVkState = {
    kv: Map([("k", "from1")]),
    incr_calls: 0,
    fail_after: 1, // fails right after HELLO 3!
    handled: 0,
    script_loaded: false,
  }
  let state2 : MockVkState = {
    kv: Map([("k", "from2")]),
    incr_calls: 0,
    fail_after: -1,
    handled: 0,
    script_loaded: false,
  }
  @exec.with_task_group() <| tg => {
    let dialer = @mock.MockDialer((host, _port, _tls, _conf) => {
      let (c, s) = @mock.mock_pipe_pair()
      let st = if host == "10.0.0.1" { state1 } else { state2 }
      tg.spawn_bg(no_wait=true, () => run_mock_vk_server(s, state=st))
      (c : &@net.Transport)
    })
    let peer = @vk.PeerClient::connect(
      PeerConfig(
        [Peer("10.0.0.1", 6379), Peer("10.0.0.2", 6379)],
        node=Config("", dialer=Some(dialer)),
      ),
    )
    defer peer.close()
    assert_eq(peer.active_peer().unwrap().host, "10.0.0.1")

    // GET is read-only -> auto-fails over to 10.0.0.2 and retries!
    assert_eq(@vk.get(peer, "k"), Some("from2"))
    assert_eq(peer.active_peer().unwrap().host, "10.0.0.2")

    // Now simulate socket loss before INCR on 10.0.0.2 -> write must NOT retry twice!
    state2.fail_after = state2.handled // next command drops connection
    let mut saw_loss = false
    try {
      let _ = @vk.incr(peer, "w")
    } catch {
      err => {
        assert_true(err.is_transport())
        saw_loss = true
      }
    }
    assert_true(saw_loss)
    assert_eq(state2.incr_calls, 0)
  }
}

///|
fn resp_arr(items : Array[Bytes]) -> Bytes {
  let out = @buffer.Buffer(capacity=64)
  out.write_byte(b'*')
  out.write_string_utf8(items.length().to_string())
  out.write_bytesview(b"\r\n")
  for it in items {
    out.write_bytesview(it)
  }
  out.to_bytes()
}

///|
async fn run_mock_cluster_node(
  server : &@net.Transport,
  node_port : Int32,
  kv : Map[String, String],
  migrating_slot : Int32,
  migrated_keys : Map[String, Bool],
  asking_seen : Ref[Int32],
) -> Unit {
  defer server.close()
  let mut buf = b""
  let mut asking = false
  for ;; {
    let chunk = server.read() catch { _ => return }
    match chunk {
      None => return
      Some(data) => {
        let combined = @buffer.Buffer(capacity=buf.length() + data.length())
        combined.write_bytesview(buf)
        combined.write_bytesview(data)
        let (cmds, rest) = parse_resp_commands(combined.to_bytes())
        buf = rest
        for args in cmds {
          if args.is_empty() {
            server.write(resp_err("ERR empty"))
            continue
          }
          match args[0] {
            "HELLO" => server.write(b"%1\r\n$6\r\nserver\r\n$6\r\nvalkey\r\n")
            "ASKING" => {
              asking = true
              asking_seen.val += 1
              server.write(resp_simple("OK"))
            }
            "CLUSTER" => {
              // 0..8191 -> 127.0.0.1:7001, 8192..16383 -> 127.0.0.1:7002
              let r1 = resp_arr([
                resp_int(0L),
                resp_int(8191L),
                resp_arr([resp_bulk("127.0.0.1"), resp_int(7001L)]),
              ])
              let r2 = resp_arr([
                resp_int(8192L),
                resp_int(16383L),
                resp_arr([resp_bulk("127.0.0.1"), resp_int(7002L)]),
              ])
              server.write(resp_arr([r1, r2]))
            }
            "SET" => {
              let k = args[1]
              let s = @vk_proto.key_slot(k)
              let expected_port : Int32 = if s < 8192 { 7001 } else { 7002 }
              if migrated_keys.contains(k) && node_port == 7001 {
                server.write(resp_err("MOVED \{s} 127.0.0.1:7002"))
              } else if s == migrating_slot && node_port == 7001 && !asking {
                server.write(resp_err("ASK \{s} 127.0.0.1:7002"))
              } else if expected_port != node_port && !asking {
                server.write(resp_err("MOVED \{s} 127.0.0.1:\{expected_port}"))
              } else {
                asking = false
                kv[k] = args[2]
                server.write(resp_simple("OK"))
              }
            }
            "GET" => {
              let k = args[1]
              let s = @vk_proto.key_slot(k)
              if s == migrating_slot && node_port == 7001 {
                if !asking {
                  server.write(resp_err("ASK \{s} 127.0.0.1:7002"))
                  continue
                }
              }
              if migrated_keys.contains(k) && node_port == 7001 {
                server.write(resp_err("MOVED \{s} 127.0.0.1:7002"))
                continue
              }
              asking = false
              match kv.get(k) {
                Some(v) => server.write(resp_bulk(v))
                None => server.write(resp_null())
              }
            }
            "MGET" => {
              let items : Array[Bytes] = []
              for i in 1..<args.length() {
                match kv.get(args[i]) {
                  Some(v) => items.push(resp_bulk(v))
                  None => items.push(resp_null())
                }
              }
              server.write(resp_arr(items))
            }
            _ => {
              asking = false
              server.write(resp_simple("OK"))
            }
          }
        }
      }
    }
  }
}

///|
async fn test_vk_cluster_moved_ask_mget_and_pipeline() -> Unit {
  let kv1 : Map[String, String] = Map([])
  let kv2 : Map[String, String] = Map([])
  let ask_key = "ask_key"
  let ask_slot = @vk_proto.key_slot(ask_key)
  let migrated_key = "mig_key"
  let migrated_keys : Map[String, Bool] = Map([(migrated_key, true)])
  // Pick a key mapped to slot < 8192 and simulate node 7001 returning ASK/MOVED -> 7002
  let mut k_low = "a"
  for i in 0..<200 {
    let cand = "low_" + i.to_string()
    let s = @vk_proto.key_slot(cand)
    if s < 8192 && s != ask_slot {
      k_low = cand
      break
    }
  }
  let mut k_high = "b"
  for i in 0..<200 {
    let cand = "high_" + i.to_string()
    if @vk_proto.key_slot(cand) >= 8192 {
      k_high = cand
      break
    }
  }
  // Ensure `ask_key` routes initially to 7001 via slot or test explicit ASK on 7001
  let effective_ask_slot = @vk_proto.key_slot(k_low)
  let asking_seen : Ref[Int32] = { val: 0, }
  @exec.with_task_group() <| tg => {
    let dialer = @mock.MockDialer((_host, port, _tls, _conf) => {
      let (c, s) = @mock.mock_pipe_pair()
      let node_kv = if port == 7001 { kv1 } else { kv2 }
      tg.spawn_bg(no_wait=true, () => {
        run_mock_cluster_node(
          s, port, node_kv, effective_ask_slot, migrated_keys, asking_seen,
        )
      })
      (c : &@net.Transport)
    })
    let cluster_cfg = @vk.ClusterConfig::from_seeds(
      ["127.0.0.1:7001"],
      node=Config("", dialer=Some(dialer)),
    )
    let cluster = @vk.Cluster::connect(cluster_cfg)
    defer cluster.close()
    assert_eq(cluster.node_count(), 2)
    // Test 1: ASK redirect sends 1-RTT [ASKING, SET/GET] to target node 7002
    assert_eq(@vk.set(cluster, k_low, "v_ask"), Some("OK"))
    assert_eq(asking_seen.val, 1)
    assert_eq(kv2.get(k_low), Some("v_ask"))
    // Test 2: Normal high-slot key writes to 7002 directly
    assert_eq(@vk.set(cluster, k_high, "v_high"), Some("OK"))
    assert_eq(kv2.get(k_high), Some("v_high"))
    // Test 3: MOVED redirect for migrated_key
    assert_eq(@vk.set(cluster, migrated_key, "v_mig"), Some("OK"))
    assert_eq(kv2.get(migrated_key), Some("v_mig"))
    // Test 4: Cross-slot scatter-gather pipeline & MGET preserve caller order
    let piped = cluster.pipeline_by_key([
      (k_high, ["GET", k_high]),
      (migrated_key, ["GET", migrated_key]),
    ])
    assert_eq(piped[0].as_text(), Some("v_high"))
    assert_eq(piped[1].as_text(), Some("v_mig"))
    // Reset kv1 for a pure non-ASK low slot key so MGET hits both 7001 and 7002 cleanly
    let mut k_low2 = "c"
    for i in 201..<400 {
      let cand = "low_" + i.to_string()
      if @vk_proto.key_slot(cand) < 8192 {
        k_low2 = cand
        break
      }
    }
    assert_eq(@vk.set(cluster, k_low2, "v_low2"), Some("OK"))
    let mvals = cluster.mget([k_high, k_low2, "missing_k", migrated_key])
    assert_eq(mvals, [Some("v_high"), Some("v_low2"), None, Some("v_mig")])
  }
}

///|
async fn run_mock_sentinel_node(
  server : &@net.Transport,
  master_port : Ref[Int32],
) -> Unit {
  defer server.close()
  let mut buf = b""
  for ;; {
    let chunk = server.read() catch { _ => return }
    match chunk {
      None => return
      Some(data) => {
        let combined = @buffer.Buffer(capacity=buf.length() + data.length())
        combined.write_bytesview(buf)
        combined.write_bytesview(data)
        let (cmds, rest) = parse_resp_commands(combined.to_bytes())
        buf = rest
        for args in cmds {
          match args[0] {
            "HELLO" => server.write(b"%1\r\n$6\r\nserver\r\n$6\r\nvalkey\r\n")
            "SENTINEL" =>
              if args.length() >= 2 && args[1] == "GET-MASTER-ADDR-BY-NAME" {
                server.write(
                  resp_arr([
                    resp_bulk("127.0.0.1"),
                    resp_bulk(master_port.val.to_string()),
                  ]),
                )
              } else {
                // SENTINEL REPLICAS: 1 healthy replica (6381) + 1 s_down replica (6382)
                let bad = resp_arr([
                  resp_bulk("ip"),
                  resp_bulk("127.0.0.1"),
                  resp_bulk("port"),
                  resp_bulk("6382"),
                  resp_bulk("flags"),
                  resp_bulk("slave,s_down"),
                  resp_bulk("master-link-status"),
                  resp_bulk("err"),
                ])
                let good = resp_arr([
                  resp_bulk("ip"),
                  resp_bulk("127.0.0.1"),
                  resp_bulk("port"),
                  resp_bulk("6381"),
                  resp_bulk("flags"),
                  resp_bulk("slave"),
                  resp_bulk("master-link-status"),
                  resp_bulk("ok"),
                ])
                server.write(resp_arr([bad, good]))
              }
            _ => server.write(resp_simple("OK"))
          }
        }
      }
    }
  }
}

///|
async fn run_mock_sentinel_data(
  server : &@net.Transport,
  role : Ref[String],
  kv : Map[String, String],
  writes_attempted : Ref[Int32],
) -> Unit {
  defer server.close()
  let mut buf = b""
  let mut scan_step = 0
  let mut in_multi = false
  let queued : Array[Array[String]] = []
  for ;; {
    let chunk = server.read() catch { _ => return }
    match chunk {
      None => return
      Some(data) => {
        let combined = @buffer.Buffer(capacity=buf.length() + data.length())
        combined.write_bytesview(buf)
        combined.write_bytesview(data)
        let (cmds, rest) = parse_resp_commands(combined.to_bytes())
        buf = rest
        for args in cmds {
          if args[0] == "MULTI" {
            in_multi = true
            queued.clear()
            server.write(resp_simple("OK"))
            continue
          } else if args[0] == "EXEC" {
            in_multi = false
            let out : Array[Bytes] = []
            for q in queued {
              if q[0] == "SET" {
                kv[q[1]] = q[2]
                out.push(resp_simple("OK"))
              } else {
                out.push(resp_bulk(kv.get(q[1]).unwrap_or("")))
              }
            }
            queued.clear()
            server.write(resp_arr(out))
            continue
          } else if in_multi {
            queued.push(args)
            server.write(resp_simple("QUEUED"))
            continue
          }
          match args[0] {
            "HELLO" => server.write(b"%1\r\n$6\r\nserver\r\n$6\r\nvalkey\r\n")
            "ROLE" =>
              server.write(resp_arr([resp_bulk(role.val), resp_int(0L)]))
            "SET" => {
              writes_attempted.val += 1
              if role.val != "master" {
                server.write(
                  resp_err(
                    "READONLY You can't write against a read only replica.",
                  ),
                )
              } else {
                kv[args[1]] = args[2]
                server.write(resp_simple("OK"))
              }
            }
            "GET" =>
              match kv.get(args[1]) {
                Some(v) => server.write(resp_bulk(v))
                None => server.write(resp_null())
              }
            "HSCAN" =>
              if scan_step == 0 {
                scan_step = 1
                server.write(
                  resp_arr([
                    resp_bulk("7"),
                    resp_arr([resp_bulk("f1"), resp_bulk("v1")]),
                  ]),
                )
              } else {
                scan_step = 0
                server.write(
                  resp_arr([
                    resp_bulk("0"),
                    resp_arr([resp_bulk("f2"), resp_bulk("v2")]),
                  ]),
                )
              }
            "SSCAN" =>
              if scan_step == 0 {
                scan_step = 1
                server.write(
                  resp_arr([resp_bulk("3"), resp_arr([resp_bulk("m1")])]),
                )
              } else {
                scan_step = 0
                server.write(
                  resp_arr([resp_bulk("0"), resp_arr([resp_bulk("m2")])]),
                )
              }
            "ZSCAN" =>
              server.write(
                resp_arr([
                  resp_bulk("0"),
                  resp_arr([resp_bulk("z1"), resp_bulk("1.5")]),
                ]),
              )
            _ => server.write(resp_simple("OK"))
          }
        }
      }
    }
  }
}

///|
async fn test_vk_sentinel_failover_readonly_scans_and_uri() -> Unit {
  let cfg = @vk.Config::from_url(
    "valkeys://alice:pw@cache.internal:6380/2?client_name=edge",
  )
  assert_eq(cfg.host, "cache.internal")
  assert_eq(cfg.port, 6380)
  assert_eq(cfg.username, Some("alice"))
  assert_eq(cfg.password, Some("pw"))
  assert_eq(cfg.database, Some(2))
  assert_eq(cfg.client_name, Some("edge"))
  assert_true(cfg.tls is On)

  let active_master_port : Ref[Int32] = { val: 6380, }
  let role_6380 : Ref[String] = { val: "master", }
  let role_6381 : Ref[String] = { val: "slave", }
  let kv_6380 : Map[String, String] = Map([("from", "old")])
  let kv_6381 : Map[String, String] = Map([("from", "new_primary")])
  let writes_6380 : Ref[Int32] = { val: 0, }
  let writes_6381 : Ref[Int32] = { val: 0, }

  @exec.with_task_group() <| tg => {
    let dialer = @mock.MockDialer((_host, port, _tls, _conf) => {
      let (c, s) = @mock.mock_pipe_pair()
      if port == 26379 {
        tg.spawn_bg(no_wait=true, () => {
          run_mock_sentinel_node(s, active_master_port)
        })
      } else if port == 6380 {
        tg.spawn_bg(no_wait=true, () => {
          run_mock_sentinel_data(s, role_6380, kv_6380, writes_6380)
        })
      } else {
        tg.spawn_bg(no_wait=true, () => {
          run_mock_sentinel_data(s, role_6381, kv_6381, writes_6381)
        })
      }
      (c : &@net.Transport)
    })

    // 1. Replica role skips bad (s_down 6382) and connects to healthy 6381
    let ro_client = @vk.Sentinel::connect(
      @vk.SentinelConfig::from_sentinels(
        ["127.0.0.1:26379"],
        master_name="mymaster",
        role=Replica,
        node=Config("", dialer=Some(dialer)),
      ),
    )
    defer ro_client.close()
    assert_eq(ro_client.active_addr(), Some("127.0.0.1:6381"))
    assert_eq(@vk.get(ro_client, "from"), Some("new_primary"))

    // 2. Test tx_batch + hscan_all + sscan_all + zscan_all on Primary sentinel client
    let rw_client = @vk.Sentinel::connect(
      @vk.SentinelConfig::from_sentinels(
        ["127.0.0.1:26379"],
        master_name="mymaster",
        role=Primary,
        node=Config("", dialer=Some(dialer)),
      ),
    )
    defer rw_client.close()
    assert_eq(rw_client.active_addr(), Some("127.0.0.1:6380"))
    let batch_res = rw_client.tx_batch([["SET", "bk", "bv"], ["GET", "bk"]])
    assert_true(batch_res is Some(_))
    assert_eq(@vk.get(rw_client, "bk"), Some("bv"))

    let h = @vk.hscan_all(rw_client, "hk")
    assert_eq(h.get("f1"), Some("v1"))
    assert_eq(h.get("f2"), Some("v2"))
    let ss = @vk.sscan_all(rw_client, "sk")
    assert_eq(ss, ["m1", "m2"])
    let zs = @vk.zscan_all(rw_client, "zk")
    assert_eq(zs, [("z1", 1.5)])

    // Guard blocks raw MULTI
    let mut guarded = false
    try {
      let _ = rw_client.cmd(["MULTI"])
    } catch {
      Protocol(_) => guarded = true
      _ => ()
    }
    assert_true(guarded)

    // 3. Simulate failover: 6380 demotes to slave -> READONLY invalidates 6380 WITHOUT replaying SET;
    // then next read discovers new primary 6381!
    role_6380.val = "slave"
    role_6381.val = "master"
    active_master_port.val = 6381
    let mut saw_readonly = false
    try {
      let _ = @vk.set_ok(rw_client, "failover_k", "val")
    } catch {
      Server(msg) => saw_readonly = msg.contains("READONLY")
      _ => ()
    }
    assert_true(saw_readonly)
    assert_eq(rw_client.active_addr(), None)
    assert_eq(writes_6381.val, 0) // Write was NEVER silently replayed!
    assert_eq(@vk.get(rw_client, "from"), Some("new_primary"))
    assert_eq(rw_client.active_addr(), Some("127.0.0.1:6381"))
  }
}

///|
fn resp_bulk_bytes(data : Bytes) -> Bytes {
  let buf = @buffer.Buffer(capacity=data.length() + 16)
  buf.write_byte(b'$')
  buf.write_string_utf8(data.length().to_string())
  buf.write_bytesview(b"\r\n")
  buf.write_bytesview(data)
  buf.write_bytesview(b"\r\n")
  buf.to_bytes()
}

///|
async fn test_vk_binary_pubsub_streams_geo_and_cluster_extras() -> Unit {
  // 1. Binary KV / Hash / List / Set / ZSet / Scan + auto_pipeline default-on
  let bkv : Map[Bytes, Bytes] = Map([])
  let bhash : Map[Bytes, Bytes] = Map([])
  let streams_seen : Array[Bytes] = []
  let (c_tr, s_tr) = @mock.mock_pipe_pair()
  let mut flush_writes : Int32 = 0
  let _ = flush_writes
  @exec.with_task_group() <| tg => {
    tg.spawn_bg() <| () => {
      defer s_tr.close()
      let dec = @vk_proto.Decoder()
      for ;; {
        let chunk = s_tr.read() catch { _ => return }
        match chunk {
          None => return
          Some(data) => {
            flush_writes += 1
            let frames = dec.feed(data) catch { _ => return }
            for frame in frames {
              guard frame is Array(parts) && !parts.is_empty() else { continue }
              let cmd = parts[0].as_text().unwrap_or("")
              match cmd {
                "HELLO" => s_tr.write(b"%1\r\n$6\r\nserver\r\n$6\r\nvalkey\r\n")
                "SET" => {
                  bkv[parts[1].as_bytes().unwrap()] = parts[2]
                    .as_bytes()
                    .unwrap()
                  s_tr.write(resp_simple("OK"))
                }
                "GET" =>
                  match bkv.get(parts[1].as_bytes().unwrap()) {
                    Some(v) => s_tr.write(resp_bulk_bytes(v))
                    None => s_tr.write(resp_null())
                  }
                "MGET" => {
                  let items : Array[Bytes] = []
                  for i in 1..<parts.length() {
                    match bkv.get(parts[i].as_bytes().unwrap()) {
                      Some(v) => items.push(resp_bulk_bytes(v))
                      None => items.push(resp_null())
                    }
                  }
                  s_tr.write(resp_arr(items))
                }
                "HSET" => {
                  let mut i = 2
                  while i + 1 < parts.length() {
                    bhash[parts[i].as_bytes().unwrap()] = parts[i + 1]
                      .as_bytes()
                      .unwrap()
                    i += 2
                  }
                  s_tr.write(resp_int(1L))
                }
                "HGETALL" => {
                  let items : Array[Bytes] = []
                  for k, v in bhash {
                    items.push(resp_bulk_bytes(k))
                    items.push(resp_bulk_bytes(v))
                  }
                  s_tr.write(resp_arr(items))
                }
                "HSCAN" => {
                  let items : Array[Bytes] = []
                  for k, v in bhash {
                    items.push(resp_bulk_bytes(k))
                    items.push(resp_bulk_bytes(v))
                  }
                  s_tr.write(resp_arr([resp_bulk("0"), resp_arr(items)]))
                }
                "XADD" => {
                  streams_seen.push(parts[3].as_bytes().unwrap())
                  s_tr.write(resp_bulk("1700000-0"))
                }
                "XRANGE" => {
                  let entry = resp_arr([
                    resp_bulk("1700000-0"),
                    resp_arr([
                      resp_bulk_bytes(b"evt\x00"),
                      resp_bulk_bytes(b"pay\xff"),
                    ]),
                  ])
                  s_tr.write(resp_arr([entry]))
                }
                "XREAD" => {
                  let entry = resp_arr([
                    resp_bulk("1700000-0"),
                    resp_arr([resp_bulk("k"), resp_bulk("v")]),
                  ])
                  let stream_pair = resp_arr([
                    resp_bulk("mystream"),
                    resp_arr([entry]),
                  ])
                  s_tr.write(resp_arr([stream_pair]))
                }
                "GEOADD" => s_tr.write(resp_int(2L))
                "GEODIST" => s_tr.write(resp_bulk("1234.5"))
                "GEOPOS" =>
                  s_tr.write(
                    resp_arr([
                      resp_arr([resp_bulk("13.361389"), resp_bulk("38.115556")]),
                      resp_null(),
                    ]),
                  )
                "GEOSEARCH" =>
                  s_tr.write(
                    resp_arr([resp_bulk("Palermo"), resp_bulk("Catania")]),
                  )
                _ => s_tr.write(resp_simple("OK"))
              }
            }
          }
        }
      }
    }
    let client = @vk.Client::connect_with(c_tr, Config("127.0.0.1"))
    defer client.close()
    assert_true(client.auto_pipeline_enabled())
    let flushes_before = client.flush_count()
    let k1 : Bytes = b"key:\x00\xff\xfe"
    let v1 : Bytes = b"val:\x00\x80\xff"
    let k2 : Bytes = b"key:\x01\xfe"
    let v2 : Bytes = b"val:\x01\x99"
    let _ = @exec.all([
      () => @vk.set_ok(client, k1, v1),
      () => @vk.set_ok(client, k2, v2),
    ])
    // Default auto-pipeline coalesced concurrent binary sets into 1 flush!
    assert_eq(client.flush_count() - flushes_before, 1L)
    assert_eq(@vk.get(client, k1), Some(v1))
    assert_eq(@vk.mget(client, [k1, b"missing", k2]), [Some(v1), None, Some(v2)])
    assert_eq(@vk.hset(client, b"hk\x00", [(b"f\xff", b"b\x00\xff")]), 1L)
    let hm : Map[Bytes, Bytes] = @vk.hgetall(client, b"hk\x00")
    assert_eq(hm.get(b"f\xff"), Some(b"b\x00\xff"))
    let hm2 : Map[Bytes, Bytes] = @vk.hscan_all(client, b"hk\x00")
    assert_eq(hm2.get(b"f\xff"), Some(b"b\x00\xff"))

    // Streams & Geo helpers
    let sid = @vk.xadd(client, "mystream", [("evt", b"pay\xff")])
    assert_eq(sid, "1700000-0")
    let entries = @vk.xrange(client, "mystream")
    assert_eq(entries.length(), 1)
    assert_eq(entries[0].fields[0], (b"evt\x00", b"pay\xff"))
    let xr = @vk.xread(client, [("mystream", "0-0")])
    assert_eq(xr.get("mystream").unwrap().length(), 1)
    assert_eq(
      @vk.geoadd(client, "places", [
        (13.36, 38.11, "Palermo"),
        (15.08, 37.5, "Catania"),
      ]),
      2L,
    )
    assert_eq(@vk.geodist(client, "places", "Palermo", "Catania"), Some(1234.5))
    let pos = @vk.geopos(client, "places", ["Palermo", "Nowhere"])
    assert_true(pos[0] is Some(_))
    assert_eq(pos[1], None)
    assert_eq(
      @vk.geosearch(client, "places", lon=15.0, lat=37.0, radius=200.0),
      ["Palermo", "Catania"],
    )
  }

  // 2. Cluster PreferReplica (READONLY on replica) + tx_batch_for_key + binary mget + on_redirect
  let rep_readonly_count : Ref[Int32] = { val: 0, }
  let rep_gets : Ref[Int32] = { val: 0, }
  let redirects_seen : Array[(Bool, Int32, String)] = []
  let mut migrated = false
  @exec.with_task_group() <| tg => {
    let dialer = @mock.MockDialer((_host, port, _tls, _conf) => {
      let (c, s) = @mock.mock_pipe_pair()
      tg.spawn_bg(no_wait=true, () => {
        defer s.close()
        let dec = @vk_proto.Decoder()
        let mut in_multi = false
        let queued : Array[Array[@vk_proto.Resp]] = []
        for ;; {
          let chunk = s.read() catch { _ => return }
          match chunk {
            None => return
            Some(data) => {
              let frames = dec.feed(data) catch { _ => return }
              for frame in frames {
                guard frame is Array(parts) else { continue }
                let cmd = parts[0].as_text().unwrap_or("")
                match cmd {
                  "HELLO" => s.write(b"%1\r\n$6\r\nserver\r\n$6\r\nvalkey\r\n")
                  "READONLY" => {
                    if port == 7101 {
                      rep_readonly_count.val += 1
                    }
                    s.write(resp_simple("OK"))
                  }
                  "CLUSTER" => {
                    // 0..16383 -> primary 7001, replica 7101
                    let entry = resp_arr([
                      resp_int(0L),
                      resp_int(16383L),
                      resp_arr([resp_bulk("127.0.0.1"), resp_int(7001L)]),
                      resp_arr([resp_bulk("127.0.0.1"), resp_int(7101L)]),
                    ])
                    s.write(resp_arr([entry]))
                  }
                  "MULTI" =>
                    if port == 7001 && !migrated {
                      migrated = true
                      let sl = @vk_proto.key_slot("{tx}:a")
                      s.write(resp_err("MOVED \{sl} 127.0.0.1:7002"))
                    } else {
                      in_multi = true
                      queued.clear()
                      s.write(resp_simple("OK"))
                    }
                  "EXEC" => {
                    in_multi = false
                    let res = queued.map(_ => resp_simple("OK"))
                    queued.clear()
                    s.write(resp_arr(res))
                  }
                  _ if in_multi => {
                    queued.push(parts)
                    s.write(resp_simple("QUEUED"))
                  }
                  "GET" =>
                    if port == 7101 {
                      rep_gets.val += 1
                      s.write(resp_bulk_bytes(b"from_rep\x00\xff"))
                    } else {
                      s.write(resp_bulk_bytes(b"from_primary"))
                    }
                  "MGET" => {
                    if port == 7101 {
                      rep_gets.val += 1
                    }
                    let items : Array[Bytes] = []
                    for i in 1..<parts.length() {
                      ignore(i)
                      items.push(resp_bulk_bytes(b"rep\x00\xff"))
                    }
                    s.write(resp_arr(items))
                  }
                  _ => s.write(resp_simple("OK"))
                }
              }
            }
          }
        }
      })
      (c : &@net.Transport)
    })
    let cluster = @vk.Cluster::connect(
      @vk.ClusterConfig::from_seeds(
        ["127.0.0.1:7001"],
        read_mode=PreferReplica,
        on_redirect=Some((is_ask, slot, addr) => {
          redirects_seen.push((is_ask, slot, addr))
        }),
        node=Config("", dialer=Some(dialer)),
      ),
    )
    defer cluster.close()
    // Read routes to replica 7101 after sending READONLY once
    assert_eq(@vk.get(cluster, b"k\x00\xff"), Some(b"from_rep\x00\xff"))
    assert_eq(rep_readonly_count.val, 1)
    assert_eq(rep_gets.val, 1)
    let mres = cluster.mget_bytes([b"a\x00", b"b\xff"])
    assert_eq(mres, [Some(b"from_rep\x00\xff"), Some(b"from_rep\x00\xff")])
    assert_eq(rep_gets.val, 3)
    // tx_batch_for_key always hits primary and handles MOVED 7001 -> 7002 cleanly
    let tx_out = cluster.tx_batch_for_key("{tx}:a", [
      ["SET", "{tx}:a", "1"],
      ["SET", "{tx}:b", "2"],
    ])
    assert_true(tx_out is Some(_))
    assert_eq(redirects_seen.length(), 1)
    assert_eq(redirects_seen[0].2, "127.0.0.1:7002")
  }

  // 3. PubSub binary delivery + reconnect resubscribe
  let pubsub_dials : Ref[Int32] = { val: 0, }
  @exec.with_task_group() <| tg => {
    let dialer = @mock.MockDialer((_h, _p, _t, _c) => {
      pubsub_dials.val += 1
      let attempt = pubsub_dials.val
      let (c, s) = @mock.mock_pipe_pair()
      tg.spawn_bg(no_wait=true, () => {
        defer s.close()
        let dec = @vk_proto.Decoder()
        for ;; {
          let chunk = s.read() catch { _ => return }
          match chunk {
            None => return
            Some(data) => {
              let frames = dec.feed(data) catch { _ => return }
              for frame in frames {
                guard frame is Array(parts) else { continue }
                let cmd = parts[0].as_text().unwrap_or("")
                if cmd == "HELLO" {
                  s.write(b"%1\r\n$6\r\nserver\r\n$6\r\nvalkey\r\n")
                } else if cmd == "SUBSCRIBE" {
                  let ch = parts[1].as_bytes().unwrap()
                  s.write(
                    b">3\r\n$9\r\nsubscribe\r\n" +
                    resp_bulk_bytes(ch) +
                    b":1\r\n",
                  )
                  if attempt == 1 {
                    // First message + abrupt socket close to trigger auto-resubscribe
                    s.write(
                      b">3\r\n$7\r\nmessage\r\n" +
                      resp_bulk_bytes(ch) +
                      resp_bulk_bytes(b"p1\x00\xff"),
                    )
                    @exec.sleep(15)
                    return
                  } else {
                    s.write(
                      b">3\r\n$7\r\nmessage\r\n" +
                      resp_bulk_bytes(ch) +
                      resp_bulk_bytes(b"p2\xfe\xff"),
                    )
                  }
                }
              }
            }
          }
        }
      })
      (c : &@net.Transport)
    })
    let sub = @vk.PubSub::connect(Config("127.0.0.1", dialer=Some(dialer)))
    defer sub.close()
    sub.subscribe_bytes([b"bin:\x00\xff"])
    let m1 = sub.next_message()
    assert_eq(m1.channel, b"bin:\x00\xff")
    assert_eq(m1.payload, b"p1\x00\xff")
    // Auto-reconnect re-subscribes `bin:\x00\xff` and delivers p2!
    let m2 = sub.next_message()
    assert_eq(m2.channel, b"bin:\x00\xff")
    assert_eq(m2.payload, b"p2\xfe\xff")
    assert_eq(pubsub_dials.val, 2)
  }
}

///|
priv suberror CustomVkTxError

///|
async fn test_vk_round2_regressions() -> Unit {
  // 1. Idle Client::next_push receives push without hanging or dropping
  let (c_tr, s_tr) = @mock.mock_pipe_pair()
  @exec.with_task_group() <| tg => {
    tg.spawn_bg(() => {
      defer s_tr.close()
      let _ = s_tr.read()
      s_tr.write(b"%1\r\n$6\r\nserver\r\n$6\r\nvalkey\r\n")
      @exec.sleep(15)
      s_tr.write(b">2\r\n$4\r\npush\r\n$4\r\nidle\r\n")
      for ;; {
        match (s_tr.read() catch { _ => None }) {
          Some(_) => ()
          None => return
        }
      }
    })
    let client = @vk.Client::connect_with(c_tr, Config("127.0.0.1"))
    defer client.close()
    let push = @exec.with_timeout(2000, () => client.next_push())
    guard push is Push(items) else { fail("expected Push") }
    assert_eq(items[1].as_text(), Some("idle"))
  }

  // 2. Sentinel::with_tx preserves custom error + watch_failover stops on close()
  let dials : Ref[Int32] = { val: 0, }
  @exec.with_task_group() <| tg => {
    let dialer = @mock.MockDialer((_host, port, _t, _c) => {
      dials.val += 1
      let (c, s) = @mock.mock_pipe_pair()
      tg.spawn_bg(no_wait=true, () => {
        defer s.close()
        let dec = @vk_proto.Decoder()
        for ;; {
          let chunk = s.read() catch { _ => return }
          match chunk {
            None => return
            Some(data) => {
              let frames = dec.feed(data) catch { _ => return }
              for frame in frames {
                guard frame is Array(parts) else { continue }
                let cmd = parts[0].as_text().unwrap_or("")
                match cmd {
                  "HELLO" => s.write(b"%1\r\n$6\r\nserver\r\n$6\r\nvalkey\r\n")
                  "ROLE" =>
                    s.write(resp_arr([resp_bulk("master"), resp_int(0L)]))
                  "SENTINEL" => {
                    let sub = parts[1].as_text().unwrap_or("")
                    if sub == "GET-MASTER-ADDR-BY-NAME" {
                      s.write(
                        resp_arr([resp_bulk("127.0.0.1"), resp_bulk("6379")]),
                      )
                    } else {
                      s.write(resp_arr([]))
                    }
                  }
                  "SUBSCRIBE" => {
                    let ch = parts[1].as_bytes().unwrap()
                    s.write(
                      b">3\r\n$9\r\nsubscribe\r\n" +
                      resp_bulk_bytes(ch) +
                      b":1\r\n",
                    )
                    ignore(port)
                  }
                  _ => s.write(resp_simple("OK"))
                }
              }
            }
          }
        }
      })
      (c : &@net.Transport)
    })
    let sentinel = @vk.Sentinel::connect(
      SentinelConfig(
        [Peer("127.0.0.1", 26379)],
        master_name="mymaster",
        node=Config("", dialer=Some(dialer)),
      ),
    )
    let dials_before = dials.val
    let custom_res : Result[Array[@vk_proto.Resp]?, _] = Ok(
      sentinel.with_tx(_tx => raise CustomVkTxError),
    ) catch {
      e => Err(e)
    }
    assert_true(custom_res is Err(CustomVkTxError))
    assert_eq(sentinel.active_addr(), Some("127.0.0.1:6379"))
    assert_eq(dials.val, dials_before)

    let watch_done : Ref[Bool] = { val: false, }
    tg.spawn_bg(() => {
      sentinel.watch_failover()
      watch_done.val = true
    })
    @exec.sleep(15)
    sentinel.close()
    @exec.with_timeout(2000, () => {
      while !watch_done.val {
        @exec.sleep(5)
      }
    })
    assert_true(watch_done.val)
  }
}

///|
async fn test_vk_round3_regressions() -> Unit {
  // 1. Concurrent next_push() + cmd() without pump_once deadlock
  let (c_tr, s_tr) = @mock.mock_pipe_pair()
  @exec.with_task_group() <| tg => {
    tg.spawn_bg(() => {
      defer s_tr.close()
      let _ = s_tr.read()
      s_tr.write(b"%1\r\n$6\r\nserver\r\n$6\r\nvalkey\r\n")
      let dec = @vk_proto.Decoder()
      for ;; {
        let chunk = s_tr.read() catch { _ => return }
        match chunk {
          None => return
          Some(data) => {
            let frames = dec.feed(data) catch { _ => return }
            for _ in frames {
              s_tr.write(b"$3\r\nval\r\n>2\r\n$4\r\npush\r\n$4\r\ndone\r\n")
            }
          }
        }
      }
    })
    let client = @vk.Client::connect_with(c_tr, Config("127.0.0.1"))
    defer client.close()
    @exec.with_timeout(2000, () => {
      let push_task = tg.spawn(() => client.next_push())
      @exec.sleep(10)
      let val = @vk.get(client, "k")
      assert_eq(val, Some("val"))
      let push = push_task.wait()
      guard push is Push(items) else { fail("expected Push") }
      assert_eq(items[1].as_text(), Some("done"))
    })
  }

  // 2. ClusterReadMode::ReplicaOnly lazily refreshes after MOVED instead of wedging
  let migrated : Ref[Bool] = { val: false, }
  let target_slot = @vk_proto.key_slot("rep_moved_k")
  @exec.with_task_group() <| tg => {
    let dialer = @mock.MockDialer((_host, port, _t, _c) => {
      let (c, s) = @mock.mock_pipe_pair()
      tg.spawn_bg(no_wait=true, () => {
        defer s.close()
        let dec = @vk_proto.Decoder()
        for ;; {
          let chunk = s.read() catch { _ => return }
          match chunk {
            None => return
            Some(data) => {
              let frames = dec.feed(data) catch { _ => return }
              for frame in frames {
                guard frame is Array(parts) else { continue }
                let cmd = parts[0].as_text().unwrap_or("")
                match cmd {
                  "HELLO" => s.write(b"%1\r\n$6\r\nserver\r\n$6\r\nvalkey\r\n")
                  "READONLY" => s.write(resp_simple("OK"))
                  "CLUSTER" =>
                    if !migrated.val {
                      let entry = resp_arr([
                        resp_int(0L),
                        resp_int(16383L),
                        resp_arr([resp_bulk("127.0.0.1"), resp_int(7001L)]),
                        resp_arr([resp_bulk("127.0.0.1"), resp_int(7101L)]),
                      ])
                      s.write(resp_arr([entry]))
                    } else {
                      let entry = resp_arr([
                        resp_int(0L),
                        resp_int(16383L),
                        resp_arr([resp_bulk("127.0.0.1"), resp_int(7002L)]),
                        resp_arr([resp_bulk("127.0.0.1"), resp_int(7102L)]),
                      ])
                      s.write(resp_arr([entry]))
                    }
                  "GET" =>
                    if port == 7101 && !migrated.val {
                      migrated.val = true
                      s.write(resp_err("MOVED \{target_slot} 127.0.0.1:7002"))
                    } else if port == 7002 {
                      s.write(resp_bulk("from_primary_7002"))
                    } else if port == 7102 {
                      s.write(resp_bulk("from_replica_7102"))
                    } else {
                      s.write(resp_bulk("from_other"))
                    }
                  _ => s.write(resp_simple("OK"))
                }
              }
            }
          }
        }
      })
      (c : &@net.Transport)
    })
    let cluster = @vk.Cluster::connect(
      @vk.ClusterConfig::from_seeds(
        ["127.0.0.1:7001"],
        read_mode=ReplicaOnly,
        node=Config("", dialer=Some(dialer)),
      ),
    )
    defer cluster.close()
    // 1st GET hits replica 7101, gets MOVED 7002 -> succeeds from 7002
    assert_eq(@vk.get(cluster, "rep_moved_k"), Some("from_primary_7002"))
    // 2nd GET lazily refreshes slots via REPLICA_GROUP_STALE -> routes to 7102!
    assert_eq(@vk.get(cluster, "rep_moved_k"), Some("from_replica_7102"))
  }
}

///|
async fn test_vk_structured_log() -> Unit {
  @log.reset()
  defer @log.reset()
  let logs : Array[(@log.Level, String)] = []
  @log.setup(level=Info, format=Text)
  @log.set_sink((lv, line) => logs.push((lv, line)))

  let (c_tr, s_tr) = @mock.mock_pipe_pair()
  @exec.with_task_group() <| tg => {
    tg.spawn_bg(() => {
      defer s_tr.close()
      let dec = @vk_proto.Decoder()
      for ;; {
        let chunk = s_tr.read() catch { _ => return }
        match chunk {
          None => return
          Some(data) => {
            let frames = dec.feed(data) catch { _ => return }
            for frame in frames {
              guard frame is Array(parts) else { continue }
              let cmd = parts[0].as_text().unwrap_or("")
              match cmd {
                "HELLO" => s_tr.write(b"%1\r\n$6\r\nserver\r\n$6\r\nvalkey\r\n")
                "AUTH" => s_tr.write(resp_simple("OK"))
                "SET" => s_tr.write(resp_simple("OK"))
                "GET" => s_tr.write(resp_bulk("v1"))
                "VK_FAIL_CMD" => s_tr.write(resp_err("ERR unknown command"))
                _ => s_tr.write(resp_simple("OK"))
              }
            }
          }
        }
      }
    })

    let client = @vk.Client::connect_with(
      c_tr,
      Config("127.0.0.1", port=6379, password=Some("super_secret_pw")),
    )
    defer client.close()

    let _ = client.cmd([
      ("AUTH" : &@vk_proto.ToArg),
      ("default" : &@vk_proto.ToArg),
      ("auth_secret_xyz" : &@vk_proto.ToArg),
    ])
    let _ = client.cmd([
      ("SET" : &@vk_proto.ToArg),
      ("vk_log_test_key" : &@vk_proto.ToArg),
      ("hello" : &@vk_proto.ToArg),
    ])
    let _ = client.pipeline([
      [("GET" : &@vk_proto.ToArg), ("vk_log_test_key" : &@vk_proto.ToArg)],
      [("VK_FAIL_CMD" : &@vk_proto.ToArg)],
    ])
    let fail_res : Result[@vk_proto.Resp, _] = Ok(
      client.cmd([("VK_FAIL_CMD" : &@vk_proto.ToArg)]),
    ) catch {
      e => Err(e)
    }
    assert_true(fail_res is Err(Server(_)))

    let joined = logs.map(p => p.1).join("\n")
    assert_false(joined.contains("super_secret_pw"))
    assert_false(joined.contains("auth_secret_xyz"))

    let auth_logs = logs.filter(p => p.1.contains("cmd=AUTH"))
    assert_true(auth_logs.length() >= 1)
    assert_true(auth_logs[0].1.contains("***"))
    assert_true(auth_logs[0].1.contains("host=127.0.0.1:6379"))
    assert_true(auth_logs[0].1.contains("ms="))

    let set_logs = logs.filter(p => {
      p.1.contains("cmd=SET") && p.1.contains("vk_log_test_key")
    })
    assert_eq(set_logs.length(), 1)
    assert_eq(set_logs[0].0, Info)
    assert_true(set_logs[0].1.contains("ok=true"))
    assert_true(set_logs[0].1.contains("ms="))

    let pipe_logs = logs.filter(p => {
      p.1.contains("cmd=PIPELINE(2)") && p.1.contains("VK_FAIL_CMD")
    })
    assert_eq(pipe_logs.length(), 1)
    assert_eq(pipe_logs[0].0, Error)
    assert_true(pipe_logs[0].1.contains("ok=false"))
    assert_true(pipe_logs[0].1.contains("ERR unknown command"))

    let err_logs = logs.filter(p => {
      p.1.contains("cmd=VK_FAIL_CMD") && p.1.contains("ok=false")
    })
    assert_eq(err_logs.length(), 1)
    assert_eq(err_logs[0].0, Error)
    assert_true(err_logs[0].1.contains("ERR unknown command"))
    assert_true(err_logs[0].1.contains("ms="))
  }
}

///|
test "peer URL supports TLS, database and timeouts" {
  let cfg = @vk.PeerConfig::from_url(
    "valkeys://user:pw@cache1,cache2:6380/2?cmd_timeout=3",
  )
  assert_eq(cfg.peers, [Peer("cache1", 6379), Peer("cache2", 6380)])
  assert_true(cfg.node.tls is On)
  assert_eq(cfg.node.database, Some(2))
  assert_eq(cfg.node.cmd_timeout_ms, 3000)
}
