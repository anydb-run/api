///|
test "deterministic reproduction across identical seeds and streams" {
  let a = @rand.Rng(seed=42UL)
  let b = @rand.Rng(seed=42UL)
  for _ in 0..<100 {
    assert_eq(a.uint64(), b.uint64())
  }
  let c = @rand.Rng::from_bytes(b"seed-bytes")
  let d = @rand.Rng::from_bytes(b"seed-bytes")
  for _ in 0..<100 {
    assert_eq(c.uint32(), d.uint32())
  }
  assert_true(@rand.Rng(seed=1UL).uint64() != @rand.Rng(seed=2UL).uint64())
}

///|
test "stream continuity across uint32, uint64, fill_bytes, and seek" {
  let r = @rand.Rng::from_bytes(b"stream-test")
  let raw = @ihash.Stream(b"stream-test")
  let expected = FixedArray::make(600, b'\x00')
  raw.fill(expected)

  let a = r.uint32()
  let b = r.uint64()
  assert_eq((a & 0xFFU).to_byte(), expected[0])
  assert_eq((b & 0xFFUL).to_byte(), expected[4])

  let rest = r.fill_bytes(588)
  for i = 0; i < 588; i = i + 1 {
    assert_eq(rest[i], expected[12 + i])
  }

  r.seek(12UL)
  let replay = r.fill_bytes(32)
  for i = 0; i < 32; i = i + 1 {
    assert_eq(replay[i], expected[12 + i])
  }

  // Verify continuity across odd uint32() boundary crossing multiple 4 KiB refills
  let r_odd = @rand.Rng::from_bytes(b"odd-boundary")
  let st_odd = @ihash.Stream(b"odd-boundary")
  let _ = r_odd.uint32()
  let _ = st_odd.next_uint64()
  let r_align = @rand.Rng::from_bytes(b"odd-boundary")
  for _ in 0..<700 {
    let _ = r_align.uint64()
  }
  r_odd.seek(4UL)
  st_odd.seek(4UL)
  for i = 0; i < 700; i = i + 1 {
    if (i & 3) == 0 {
      assert_eq(
        r_odd.uint32(),
        (st_odd.next_uint64() & 0xFFFF_FFFFUL).to_uint(),
      )
      st_odd.seek(st_odd.position() - 4UL)
    } else {
      assert_eq(r_odd.uint64(), st_odd.next_uint64())
    }
  }
}

///|
test "fork independence, ranges, floats, shuffle, choose, and @random.Source" {
  let root = @rand.Rng(seed=12345UL)
  let f1 = root.fork(b"worker-1")
  let f2 = root.fork(b"worker-2")
  assert_true(f1.uint64() != f2.uint64())

  let buckets = FixedArray::make(7, 0)
  for _ in 0..<7000 {
    let v = root.uint32_range(7U).reinterpret_as_int()
    assert_true(v >= 0 && v < 7)
    buckets[v] += 1
    let v64 = root.uint64_range(13UL)
    assert_true(v64 < 13UL)
    let vi = root.int32_range(-5, 6)
    assert_true(vi >= -5 && vi < 6)
    let fv = root.float()
    assert_true(fv >= 0.0F && fv < 1.0F)
    let dv = root.double()
    assert_true(dv >= 0.0 && dv < 1.0)
  }
  for c in buckets {
    // Expected mean is 1000 per bucket
    assert_true(c > 800 && c < 1200)
  }

  let items = [0, 1, 2, 3, 4, 5, 6, 7, 8, 9]
  root.shuffle(items)
  let mut sum = 0
  for x in items {
    sum += x
  }
  assert_eq(sum, 45)
  assert_true(root.choose(items) is Some(_))
  let empty : Array[Int32] = []
  assert_true(root.choose(empty) is None)

  // @random.Source integration
  let std_rand = @random.Rand(generator=root)
  assert_true(std_rand.int(limit=100) >= 0)
  let i32v = root.int32()
  let i64v = root.int64()
  let bv = root.boolean()
  ignore((i32v, i64v, bv))
}
