///|
test "singleflight Flight coalescing, forget, and cancel" {
  @exec.run_test(() => test_flight_coalescing_forget_and_cancel())
}

///|
test "singleflight Group keyed dedup and cleanup" {
  @exec.run_test(() => test_group_keyed_dedup_and_cleanup())
}
