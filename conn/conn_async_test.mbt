///|
test "conn pipeline coalescing and pool" {
  @exec.run_test(() => test_pipeline_coalescing_and_pool())
}
