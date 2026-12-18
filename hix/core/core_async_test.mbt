///|
test "core batch, write-head barrier, and extractor cache" {
  @exec.run_test(() => test_batch_barrier_and_cache())
}

///|
test "core stream and client abort cancellation" {
  @exec.run_test(() => test_stream_and_abort())
}

///|
test "core extract retry and writer cancel" {
  @exec.run_test(() => test_extract_retry_and_writer_cancel())
}
