///|
/// Mock RESP2-only server (no `HELLO`) that records every command and
/// requires `AUTH` before `SELECT` when `password` is set.
async fn run_mock_resp2_server(
  server : &@net.Transport,
  password : String?,
  seen : Array[String],
) -> Unit {
  defer server.close()
  let dec = @vk_proto.Decoder()
  let mut authed = password is None
  for ;; {
    let chunk = server.read() catch { _ => return }
    guard chunk is Some(data) else { return }
    let frames = dec.feed(data) catch { _ => return }
    for frame in frames {
      guard frame is Array(parts) else { continue }
      let cmd = parts[0].as_text().unwrap_or("")
      seen.push(cmd)
      match cmd {
        "HELLO" => server.write(resp_err("ERR unknown command 'HELLO'"))
        "AUTH" => {
          authed = true
          server.write(resp_simple("OK"))
        }
        "SELECT" | "GET" =>
          if authed {
            server.write(
              if cmd == "GET" {
                resp_null()
              } else {
                resp_simple("OK")
              },
            )
          } else {
            server.write(resp_err("NOAUTH Authentication required."))
          }
        _ => server.write(resp_simple("OK"))
      }
    }
  }
}

///|
fn count_of(seen : Array[String], cmd : String) -> Int32 {
  seen.iter().filter(c => c == cmd).count()
}

///|
async fn test_vk_client_handshake_and_command_guard() -> Unit {
  // 1. Old server without password: SELECT in the first batch succeeded and
  //    must not be sent again.
  let seen1 : Array[String] = []
  let (c1, s1) = @mock.mock_pipe_pair()
  @exec.with_task_group() <| tg => {
    tg.spawn_bg(() => run_mock_resp2_server(s1, None, seen1))
    let client = @vk.Client::connect_with(
      c1,
      Config("127.0.0.1", database=Some(2)),
    )
    defer client.close()
    assert_eq(seen1, ["HELLO", "SELECT"])
    assert_eq(@vk.get(client, "k"), (None : String?))
  }

  // 2. Old server with password: SELECT failed with NOAUTH and is retried
  //    after AUTH exactly once.
  let seen2 : Array[String] = []
  let (c2, s2) = @mock.mock_pipe_pair()
  @exec.with_task_group() <| tg => {
    tg.spawn_bg(() => run_mock_resp2_server(s2, Some("pw"), seen2))
    let client = @vk.Client::connect_with(
      c2,
      Config("127.0.0.1", password=Some("pw"), database=Some(2)),
    )
    defer client.close()
    assert_eq(seen2, ["HELLO", "SELECT", "AUTH", "SELECT"])

    // 3. Dedicated Client rejects push-mode and raw transaction commands.
    let rejected : Array[Array[&@vk_proto.ToArg]] = [
      ["SUBSCRIBE", "c"],
      ["psubscribe", "p*"],
      ["SSUBSCRIBE", "s"],
      ["UNSUBSCRIBE"],
      ["PUNSUBSCRIBE"],
      ["SUNSUBSCRIBE"],
      ["MULTI"],
      ["exec"],
      ["DISCARD"],
    ]
    for args in rejected {
      let r : Result[@vk_proto.Resp, @vk.VkError] = Ok(client.cmd(args)) catch {
        e => Err(e)
      }
      assert_true(r is Err(Protocol(_)))
    }
    let before = seen2.length()
    let pr : Result[Array[@vk_proto.Resp], @vk.VkError] = Ok(
      client.pipeline([["GET", "k"], ["MULTI"]]),
    ) catch {
      e => Err(e)
    }
    assert_true(pr is Err(Protocol(_)))
    assert_eq(seen2.length(), before)
    // Session commands stay allowed on a dedicated Client.
    ignore(client.cmd(["WATCH", "k"]))
    ignore(client.cmd(["AUTH", "pw"]))
    ignore(client.cmd(["SELECT", 3]))
    assert_eq(count_of(seen2, "WATCH"), 1)
    // Transactions still work through the dedicated APIs.
    assert_true(client.tx_batch([["SET", "a", "1"]]) is Some(_))
  }
}

///|
/// Cluster node mock: all slots owned by `owner`; a `SET` on 7001 drops the
/// connection once and moves ownership to 7002; 7002 answers `MULTI` with
/// `ASK` to 7003 until asked.
async fn run_mock_failover_node(
  s : &@net.Transport,
  port : Int32,
  owner : Ref[Int32],
  slots_calls : Ref[Int32],
  sets_7001 : Ref[Int32],
) -> Unit {
  defer s.close()
  let dec = @vk_proto.Decoder()
  let mut asking = false
  let mut in_multi = false
  let mut queued = 0
  for ;; {
    let chunk = s.read() catch { _ => return }
    guard chunk is Some(data) else { return }
    let frames = dec.feed(data) catch { _ => return }
    for frame in frames {
      guard frame is Array(parts) else { continue }
      let cmd = parts[0].as_text().unwrap_or("")
      match cmd {
        "HELLO" => s.write(b"%1\r\n$6\r\nserver\r\n$6\r\nvalkey\r\n")
        "CLUSTER" => {
          slots_calls.val += 1
          let entry = resp_arr([
            resp_int(0L),
            resp_int(16383L),
            resp_arr([resp_bulk("127.0.0.1"), resp_int(owner.val.to_int64())]),
          ])
          s.write(resp_arr([entry]))
        }
        "ASKING" => {
          asking = true
          s.write(resp_simple("OK"))
        }
        "MULTI" =>
          if port == 7002 && !asking {
            s.write(resp_err("ASK 5 127.0.0.1:7003"))
          } else {
            in_multi = true
            queued = 0
            s.write(resp_simple("OK"))
          }
        "EXEC" =>
          if in_multi {
            in_multi = false
            asking = false
            let items : Array[Bytes] = []
            for _ in 0..<queued {
              items.push(resp_simple("OK"))
            }
            s.write(resp_arr(items))
          } else {
            s.write(resp_err("ERR EXEC without MULTI"))
          }
        "SET" if in_multi => {
          queued += 1
          s.write(resp_simple("QUEUED"))
        }
        "SET" =>
          if port == 7001 {
            sets_7001.val += 1
            owner.val = 7002
            return
          } else {
            s.write(resp_simple("OK"))
          }
        _ => s.write(resp_simple("OK"))
      }
    }
  }
}

///|
async fn test_vk_cluster_write_loss_refresh_and_tx_ask() -> Unit {
  let owner : Ref[Int32] = { val: 7001, }
  let slots_calls : Ref[Int32] = { val: 0, }
  let sets_7001 : Ref[Int32] = { val: 0, }
  @exec.with_task_group() <| tg => {
    let dialer = @mock.MockDialer((_host, port, _t, _c) => {
      let (c, s) = @mock.mock_pipe_pair()
      tg.spawn_bg(no_wait=true, () => {
        run_mock_failover_node(s, port, owner, slots_calls, sets_7001)
      })
      (c : &@net.Transport)
    })
    let cluster = @vk.Cluster::connect(
      @vk.ClusterConfig::from_seeds(
        ["127.0.0.1:7001"],
        node=Config("", dialer=Some(dialer)),
      ),
    )
    defer cluster.close()
    assert_eq(cluster.node_count(), 1)
    assert_eq(slots_calls.val, 1)
    let slot = @vk_proto.key_slot("wk")
    assert_eq(cluster.slot_node(slot), Some(("127.0.0.1", 7001)))
    // A write that loses its connection is NOT replayed, but the slot map
    // is refreshed so the next call goes to the new owner and prunes 7001.
    let r : Result[String?, @vk.VkError] = Ok(@vk.set(cluster, "wk", "v")) catch {
      e => Err(e)
    }
    assert_true(r is Err(e) && e.is_transport())
    assert_eq(sets_7001.val, 1)
    assert_eq(slots_calls.val, 2)
    assert_eq(cluster.node_count(), 1)
    assert_eq(cluster.slot_node(slot), Some(("127.0.0.1", 7002)))
    assert_eq(@vk.set(cluster, "wk", "v"), Some("OK"))
    assert_eq(sets_7001.val, 1)
    // tx_batch_for_key follows ASK with [ASKING, MULTI, .., EXEC] and drops
    // the ASKING reply when parsing EXEC.
    let tx = cluster.tx_batch_for_key("wk", [
      ["SET", "wk", "1"],
      ["SET", "wk", "2"],
    ])
    guard tx is Some(items) else { fail("expected EXEC result") }
    assert_eq(items.length(), 2)
    assert_eq(items[0].as_text(), Some("OK"))
  }
}
