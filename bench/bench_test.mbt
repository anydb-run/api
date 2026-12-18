///|
test "bench input builders and metric json formatters" {
  let b = @bench.make_bytes(8)
  let f = @bench.make_fixedarray(8)
  assert_eq(b.length(), 8)
  assert_eq(b, Bytes::from_array(f))
  assert_eq(b[0], (19).to_byte())
  assert_eq(b[1], (92).to_byte())

  let mut calls = 0
  let (us, _sink) = @bench.measure_us(
    () => {
      calls += 1
      b[0].to_int() + b[7].to_int()
    },
    max_iters=4,
    cal_us=1.0,
    samples=3,
  )
  assert_true(us >= 0.0)
  assert_true(calls >= 4)

  let mut calls2 = 0
  let (us2, sink2) = @bench.measure_us(
    () => {
      calls2 += 1
      7
    },
    slow_us=0.0,
    cal_us=1.0,
    min_iters=2,
    max_iters=4,
    samples=3,
  )
  assert_true(us2 >= 0.0)
  assert_true(calls2 >= 8)
  assert_true(sink2 == 0 || sink2 == 7)

  assert_eq(
    @bench.metric_us("op", 1.5).stringify(),
    "{\"id\":\"op\",\"us\":1.5}",
  )
  assert_eq(
    @bench.metric_bytes("hash", 2.0, 1024).stringify(),
    "{\"id\":\"hash\",\"us\":2,\"bytes\":1024}",
  )
  assert_eq(
    @bench.metric_pair("cmp", 1.0, 3.0, 64).stringify(),
    "{\"id\":\"cmp\",\"ours_us\":1,\"ref_us\":3,\"bytes\":64}",
  )
}
