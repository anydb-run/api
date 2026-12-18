///|
priv suberror MockConnErr {
  TransportLoss
  AppErr
}

///|
priv struct FakeConn {
  peer : @peer.Peer
  mut closed : Bool
}

///|
priv struct Counter {
  mut val : Int32
}

///|
test "peer set priority, swrr round robin, and cooldown" {
  let peers = [
    @peer.Peer("10.0.0.1", 5432, weight=3, priority=0),
    Peer("10.0.0.2", 5432, weight=1, priority=0),
    Peer("10.0.0.3", 5432, weight=1, priority=1),
  ]
  let parsed = @peer.Peer::parse_many(
    ["10.0.0.1", "10.0.0.2:6432", "[::1]:5433"],
    default_port=5432,
  )
  assert_eq(parsed.length(), 3)
  assert_eq(parsed[0].port, 5432)
  assert_eq(parsed[1].port, 6432)
  assert_eq(parsed[2].host, "::1")
  assert_eq(parsed[2].port, 5433)
  let set = @peer.PeerSet(
    peers,
    balance=RoundRobin,
    base_cooldown_ms=100,
    max_cooldown_ms=400,
  )
  // Over 4 SWRR rounds, priority-0 peers 0 and 1 appear 3:1 as top choice,
  // while priority-1 peer 2 stays last while priority-0 peers are healthy.
  let counts = [0, 0, 0]
  for _ in 0..<4 {
    let order = set.select()
    counts[order[0]] += 1
    assert_eq(order[2], 2)
  }
  assert_eq(counts, [3, 1, 0])
  // Mark peer 0 failed -> moves after peer 1 and peer 2
  set.mark_fail(0)
  let after_fail = set.select()
  assert_eq(after_fail, [1, 2, 0])
  set.mark_ok(0)
  let recovered = set.select()
  assert_eq(recovered[2], 2)
}

///|
test "peer parse and O(1) unit round robin fast path" {
  let p1 = @peer.Peer::parse("127.0.0.1", default_port=5432)
  assert_eq(p1.host, "127.0.0.1")
  assert_eq(p1.port, 5432)
  let p2 = @peer.Peer::parse("10.0.0.2:6380", default_port=6379)
  assert_eq(p2.host, "10.0.0.2")
  assert_eq(p2.port, 6380)
  let p3 = @peer.Peer::parse("[::1]:5433", default_port=5432)
  assert_eq(p3.host, "::1")
  assert_eq(p3.port, 5433)
  let fast_set = @peer.PeerSet([p1, p2, p3], balance=RoundRobin)
  assert_eq(fast_set.select(), [0, 1, 2])
  assert_eq(fast_set.select(), [1, 2, 0])
  assert_eq(fast_set.select(), [2, 0, 1])
}

///|
async fn test_hedged_dial_race() -> Unit {
  // Staggered race: peer 0 stalls, peer 1 responds fast after hedge_ms
  let set = @peer.PeerSet([Peer("10.0.0.1", 6379), Peer("10.0.0.2", 6379)])
  let stalled_cleaned : Counter = { val: 0, }
  let (winner_idx, winner_conn) = @peer.dial_peer_set(
    set,
    connect_timeout_ms=500,
    hedge_ms=25,
    close_conn=(c : FakeConn) => c.closed = true,
    p => {
      if p.host == "10.0.0.1" {
        defer {
          stalled_cleaned.val += 1
        }
        @exec.sleep(400)
        { peer: p, closed: false, }
      } else {
        @exec.sleep(5)
        { peer: p, closed: false, }
      }
    },
  )
  assert_eq(winner_idx, 1)
  assert_eq(winner_conn.peer.host, "10.0.0.2")
  assert_eq(stalled_cleaned.val, 1)
}

///|
async fn test_peer_manager_conservative_retry() -> Unit {
  let conf = @peer.PeerConfig(
    [Peer("10.0.0.1", 5432), Peer("10.0.0.2", 5432)],
    balance=Order,
    base_cooldown_ms=100,
    max_cooldown_ms=1000,
  )
  let failovers : Array[(String, String)] = []
  let mgr = @peer.PeerManager::connect(
    conf,
    is_closed=(c : FakeConn) => c.closed,
    close_conn=(c : FakeConn) => c.closed = true,
    on_failover=Some((new_p, old_p) => {
      let prev = match old_p {
        Some(o) => o.host
        None => ""
      }
      failovers.push((prev, new_p.host))
    }),
    p => { peer: p, closed: false, },
  )
  assert_eq(mgr.active_peer().unwrap().host, "10.0.0.1")

  // Read-only operation retries on transport loss and fails over to peer 2
  let ro_calls : Counter = { val: 0, }
  let ro_res = mgr.run_with_retry(retry=true, err => err is TransportLoss, conn => {
    ro_calls.val += 1
    if conn.peer.host == "10.0.0.1" {
      conn.closed = true
      raise TransportLoss
    }
    "ok:" + conn.peer.host
  })
  assert_eq(ro_res, "ok:10.0.0.2")
  assert_eq(ro_calls.val, 2)
  assert_eq(mgr.active_peer().unwrap().host, "10.0.0.2")
  assert_eq(failovers, [("10.0.0.1", "10.0.0.2")])

  // Write operation (retry=false) does NOT double-execute on transport loss,
  // but switches active peer away from failed 10.0.0.2 on next call.
  let write_calls : Counter = { val: 0, }
  let mut saw_loss = false
  try {
    let _ : String = mgr.run_with_retry(
      retry=false,
      err => err is TransportLoss,
      conn => {
        write_calls.val += 1
        conn.closed = true
        raise TransportLoss
      },
    )
  } catch {
    TransportLoss => saw_loss = true
    err => raise err
  }
  assert_true(saw_loss)
  assert_eq(write_calls.val, 1)

  // Non-transport error does NOT trigger retry even when retry=true
  let app_calls : Counter = { val: 0, }
  let mut saw_app = false
  try {
    let _ : String = mgr.run_with_retry(
      retry=true,
      err => err is TransportLoss,
      _conn => {
        app_calls.val += 1
        raise AppErr
      },
    )
  } catch {
    AppErr => saw_app = true
    err => raise err
  }
  assert_true(saw_app)
  assert_eq(app_calls.val, 1)
  mgr.close()
  assert_true(mgr.is_closed())
}
