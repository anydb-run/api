///|
test "pg handshake pipelining and cancel" {
  @exec.run_test(() => test_pg_handshake_pipelining_and_cancel())
}

///|
test "pg peer failover and hedged race" {
  @exec.run_test(() => test_pg_peer_failover_and_hedged_race())
}

///|
test "pg stmt cache eviction, uri, and tx guard" {
  @exec.run_test(() => test_pg_stmt_eviction_uri_and_guard())
}

///|
test "pg copy, cancel, pool, auto_pipeline, and hooks" {
  @exec.run_test(() => test_pg_copy_cancel_pool_and_hooks())
}

///|
test "pg round 2 regressions" {
  @exec.run_test(() => test_pg_round2_regressions())
}

///|
test "pg round 3 regressions" {
  @exec.run_test(() => test_pg_round3_regressions())
}

///|
test "pg round 4 regressions" {
  @exec.run_test(() => test_pg_round4_regressions())
}

///|
test "pg round 5 regressions" {
  @exec.run_test(() => test_pg_round5_regressions())
}

///|
test "pg close_graceful sends Terminate" {
  @exec.run_test(() => test_pg_close_graceful())
}

///|
test "pg structured log" {
  @exec.run_test(() => test_pg_structured_log())
}
