///|
test "vk native tcp loopback" {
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
        run_mock_vk_server(tr)
      }
      let client = @vk.Client::connect(Config("127.0.0.1", port~))
      defer client.close()
      let res = @exec.all([
        () => @vk.incr(client, "x"),
        () => @vk.incr(client, "x"),
      ])
      assert_eq(res, [1L, 2L])
    }
  })
}

///|
test "vk live docker integration" {
  if @env.get_env_var("ANYDB_LIVE_DOCKER") != Some("1") {
    return
  }
  @sys.run(() => {
    // 1. Peer failover + RESP3 + pipelining + tx_batch + with_tx + Script + *scan_all
    let peer = @vk.PeerClient::connect(
      @vk.PeerConfig::from_hosts(
        ["127.0.0.1:16999", "127.0.0.1:16379", "127.0.0.1:16380"],
        node=Config("", password=Some("vkpass")),
      ),
    )
    defer peer.close()
    assert_eq(peer.active_peer().unwrap().port, 16379)
    assert_eq(@vk.ping(peer), "PONG")
    let tx_res = peer.tx_batch([
      ["SET", "live_k1", "v1"],
      ["SET", "live_k2", "v2"],
      ["GET", "live_k1"],
    ])
    assert_true(tx_res is Some(_))
    let all_res = @exec.all([
      () => @vk.get(peer, "live_k1"),
      () => @vk.get(peer, "live_k2"),
    ])
    assert_eq(all_res, [Some("v1"), Some("v2")])
    let script = @vk.Script("return ARGV[1]")
    assert_eq(
      script.invoke(peer, args=["hello_lua"]).as_text(),
      Some("hello_lua"),
    )
    let _ = @vk.hset(peer, "live_hash", [("a", "1"), ("b", "2")])
    let h_all = @vk.hscan_all(peer, "live_hash")
    assert_eq(h_all.get("a"), Some("1"))
    assert_eq(h_all.get("b"), Some("2"))
    let _ = @vk.sadd(peer, "live_set", ["s1", "s2"])
    let s_all : Array[String] = @vk.sscan_all(peer, "live_set")
    assert_eq(s_all.length(), 2)
    let _ = @vk.zadd(peer, "live_zset", [(1.5, "z1"), (2.5, "z2")])
    let z_all : Array[(String, Double)] = @vk.zscan_all(peer, "live_zset")
    assert_eq(z_all.length(), 2)

    // 2. Sentinel Primary + Replica discovery and ROLE verification
    let s_rw = @vk.Sentinel::connect(
      @vk.SentinelConfig::from_sentinels(
        ["127.0.0.1:26379"],
        master_name="mymaster",
        role=Primary,
        node=Config("", password=Some("vkpass")),
      ),
    )
    defer s_rw.close()
    assert_eq(s_rw.active_addr(), Some("127.0.0.1:16391"))
    assert_eq(@vk.set(s_rw, "sent_key", "sent_val"), Some("OK"))
    @exec.sleep(300) // allow async replication
    let s_ro = @vk.Sentinel::connect(
      @vk.SentinelConfig::from_sentinels(
        ["127.0.0.1:26379"],
        master_name="mymaster",
        role=Replica,
        node=Config("", password=Some("vkpass")),
      ),
    )
    defer s_ro.close()
    assert_eq(s_ro.active_addr(), Some("127.0.0.1:16392"))
    assert_eq(@vk.get(s_ro, "sent_key"), Some("sent_val"))

    // 3. 3-Node Valkey Cluster (17001/17002/17003): cross-slot scatter-gather
    let cluster = @vk.Cluster::connect(
      @vk.ClusterConfig::from_seeds(["127.0.0.1:17001"]),
    )
    defer cluster.close()
    assert_eq(cluster.node_count(), 3)
    let keys : Array[String] = []
    for i in 0..<12 {
      keys.push("ck:" + i.to_string())
    }
    let set_items : Array[(String, Array[&@vk_proto.ToArg])] = keys.map(k => {
      (k, (["SET", k, "val:" + k] : Array[&@vk_proto.ToArg]))
    })
    let set_replies = cluster.pipeline_by_key(set_items)
    assert_eq(set_replies.length(), 12)
    let mget_vals = cluster.mget(keys)
    for i in 0..<12 {
      assert_eq(mget_vals[i], Some("val:ck:" + i.to_string()))
    }
    let bin_keys : Array[Bytes] = [b"bck:{t}:1\x00", b"bck:{t}:2\xff"]
    assert_true(
      cluster.tx_batch_for_key(b"{t}:x", [
        ["SET", bin_keys[0], b"bv\x00\xff"],
        ["SET", bin_keys[1], b"bv\xfe\x80"],
      ])
      is Some(_),
    )
    assert_eq(cluster.mget_bytes(bin_keys), [
      Some(b"bv\x00\xff"),
      Some(b"bv\xfe\x80"),
    ])
    assert_true(@vk.set_ok(peer, b"live_bin\x00\xff", b"raw\x00\xfe\xff"))
    assert_eq(@vk.get(peer, b"live_bin\x00\xff"), Some(b"raw\x00\xfe\xff"))
    ignore(@vk.del_one(peer, "live_stream"))
    let live_sid = @vk.xadd(peer, "live_stream", [("k", b"v1\x00")])
    assert_true(live_sid != "")
    assert_eq(@vk.xrange(peer, "live_stream").length(), 1)
    // Live PubSub on Valkey 9
    let sub = @vk.PubSub::connect(
      Config("127.0.0.1", port=16379, password=Some("vkpass")),
      auto_reconnect=false,
    )
    defer sub.close()
    sub.subscribe(["live_chan"])
    @exec.sleep(100)
    let _ = peer.cmd(["PUBLISH", "live_chan", b"hello\x00\xff"])
    let pub_msg = @exec.with_timeout(3000, () => sub.next_message())
    assert_eq(pub_msg.payload, b"hello\x00\xff")
  })
}
