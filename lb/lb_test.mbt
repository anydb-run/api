///|
test "Swrr Nginx [5, 1, 1] exact sequence, subset ordering, and unit-weight RR" {
  let swrr = @lb.Swrr([5, 1, 1])
  assert_false(swrr.is_all_unit_weight())
  let seq : Array[Int32] = []
  for _ in 0..<7 {
    seq.push(swrr.next().unwrap())
  }
  assert_eq(seq, [0, 0, 1, 0, 2, 0, 0])

  // Eligible predicate filters out node 0
  swrr.reset()
  assert_eq(swrr.next(eligible=i => i != 0), Some(1))
  assert_eq(swrr.next(eligible=i => i != 0), Some(2))
  assert_eq(swrr.next(eligible=_ => false), None)

  // order_subset mutates slice [start..<end)
  swrr.reset()
  let arr = [99, 0, 1, 2, 88]
  swrr.order_subset(arr, start=1, end=4)
  assert_eq(arr[0], 99)
  assert_eq(arr[1], 0)
  assert_eq(arr[4], 88)

  // Unit-weight fast path
  let rr = @lb.Swrr([1, 1, 1])
  assert_true(rr.is_all_unit_weight())
  assert_eq(rr.next(), Some(0))
  assert_eq(rr.next(), Some(1))
  assert_eq(rr.next(eligible=i => i != 2), Some(0))
}

///|
test "Backoff exponential growth, overflow cap, and jitter bounds" {
  let b = @lb.Backoff(base_ms=100, max_ms=1000)
  assert_eq(b.delay_ms(-1), 100)
  assert_eq(b.delay_ms(0), 100)
  assert_eq(b.delay_ms(1), 200)
  assert_eq(b.delay_ms(3), 800)
  assert_eq(b.delay_ms(4), 1000)
  assert_eq(b.delay_ms(60), 1000)

  let full = @lb.Backoff(base_ms=100, max_ms=1000, jitter=Full)
  let eq = @lb.Backoff(base_ms=100, max_ms=1000, jitter=Equal)
  let mut seed = 17UL
  let rng = () => {
    seed = seed * 6364136223846793005UL + 1UL
    seed
  }
  for _ in 0..<20 {
    let df = full.delay_ms(2, rand_uint64=rng)
    assert_true(df >= 0 && df <= 400)
    let de = eq.delay_ms(2, rand_uint64=rng)
    assert_true(de >= 200 && de <= 400)
  }
}

///|
test "uniform_shuffle and weighted_shuffle preserve slice permutation" {
  let items = [10, 0, 1, 2, 20]
  @lb.uniform_shuffle(items, limit => limit - 1, start=1, end=4)
  assert_eq(items[0], 10)
  assert_eq(items[4], 20)
  let weights : ReadOnlyArray[Int32] = [1, 10, 100]
  let idxs = [0, 1, 2]
  @lb.weighted_shuffle(idxs, i => weights[i], limit => limit - 1)
  assert_eq(idxs[0], 2)
  assert_eq(idxs.length(), 3)

  // Swrr unit-weight order_subset keeps rr_cursor synchronized and clamps negative start
  let sw = @lb.Swrr([1, 1, 1])
  let sub = [0, 1, 2]
  sw.order_subset(sub, start=-1)
  assert_eq(sub, [0, 1, 2])
  let sub2 = [0, 1, 2]
  sw.order_subset(sub2)
  assert_eq(sub2, [1, 2, 0])
  assert_eq(sw.next(), Some(2))
}
