///|
test "vk pipelining tx push and cancel" {
  @exec.run_test(() => test_vk_pipelining_tx_push_and_cancel())
}

///|
test "vk peer readonly retry and write safety" {
  @exec.run_test(() => test_vk_peer_readonly_retry_and_write_safety())
}

///|
test "vk cluster moved ask mget and pipeline" {
  @exec.run_test(() => test_vk_cluster_moved_ask_mget_and_pipeline())
}

///|
test "vk sentinel failover readonly scans and uri" {
  @exec.run_test(() => test_vk_sentinel_failover_readonly_scans_and_uri())
}

///|
test "vk binary, auto_pipeline, streams, geo, pubsub, and cluster replicas" {
  @exec.run_test(() => test_vk_binary_pubsub_streams_geo_and_cluster_extras())
}

///|
test "vk round 2 regressions" {
  @exec.run_test(() => test_vk_round2_regressions())
}

///|
test "vk round 3 regressions" {
  @exec.run_test(() => test_vk_round3_regressions())
}

///|
test "vk client handshake and command guard" {
  @exec.run_test(() => test_vk_client_handshake_and_command_guard())
}

///|
test "vk cluster write loss refresh and tx ask" {
  @exec.run_test(() => test_vk_cluster_write_loss_refresh_and_tx_ask())
}

///|
test "vk structured log" {
  @exec.run_test(() => test_vk_structured_log())
}
