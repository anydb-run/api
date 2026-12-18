///|
test "peer hedged dial race" {
  @exec.run_test(() => test_hedged_dial_race())
}

///|
test "peer manager conservative retry" {
  @exec.run_test(() => test_peer_manager_conservative_retry())
}
