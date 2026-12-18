///|
test "router exact match, 404, 405, prefix, fallback" {
  @exec.run_test(() => test_router_matching())
}

///|
test "router layer order and merge isolation" {
  @exec.run_test(() => test_router_layer_order())
}

///|
test "memsink force close stops streaming" {
  @exec.run_test(() => test_memsink_force_close())
}

///|
test "a sink can retain complete binary frame batches" {
  @exec.run_test(() => {
    let sink = @srv.MemSink()
    let block = Bytes::make(8187, b'\x00')
    let frames : Array[Bytes] = [b"a", block, block, b"b", block, block]
    assert_true(@srv.write_frames(sink, frames[:]))
    assert_eq(sink.chunks().length(), 2)
    assert_eq(sink.chunks()[0][0], b'a')
    assert_eq(sink.chunks()[1][0], b'b')
  })
}

///|
test "router merge overlap 405 and shared headers" {
  @exec.run_test(() => test_router_merge_overlap_405_and_shared_headers())
}
