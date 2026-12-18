///|
fn bench_rand_u64_1m(r : @rand.Rng) -> Int32 {
  let mut acc = 0UL
  for _ in 0..<1000000 {
    acc = acc ^ r.uint64()
  }
  (acc & 0x7FFF_FFFFUL).to_int()
}

///|
fn bench_std_u64_1m(r : @random.Rand) -> Int32 {
  let mut acc = 0UL
  for _ in 0..<1000000 {
    acc = acc ^ r.uint64()
  }
  (acc & 0x7FFF_FFFFUL).to_int()
}

///|
fn bench_rand_range_1m(r : @rand.Rng) -> Int32 {
  let mut acc = 0U
  for _ in 0..<1000000 {
    acc = acc + r.uint32_range(100000U)
  }
  (acc & 0x7FFF_FFFFU).reinterpret_as_int()
}

///|
fn bench_std_range_1m(r : @random.Rand) -> Int32 {
  let mut acc = 0U
  for _ in 0..<1000000 {
    acc = acc + r.uint(limit=100000U)
  }
  (acc & 0x7FFF_FFFFU).reinterpret_as_int()
}

///|
fn bench_rand_f64_1m(r : @rand.Rng) -> Int32 {
  let mut acc = 0.0
  for _ in 0..<1000000 {
    acc = acc + r.double()
  }
  acc.to_int()
}

///|
fn bench_std_f64_1m(r : @random.Rand) -> Int32 {
  let mut acc = 0.0
  for _ in 0..<1000000 {
    acc = acc + r.double()
  }
  acc.to_int()
}

///|
fn bench_rand_fill_64k(r : @rand.Rng, buf : FixedArray[Byte]) -> Int32 {
  r.fill_fixedarray(buf)
  buf[0].to_int() ^ buf[buf.length() - 1].to_int()
}

///|
fn bench_std_fill_64k(r : @random.Rand, buf : FixedArray[Byte]) -> Int32 {
  for i = 0; i < 8192; i = i + 1 {
    buf.unsafe_write_uint64_le(i * 8, r.uint64())
  }
  buf[0].to_int() ^ buf[buf.length() - 1].to_int()
}

///|
fn bench_rand_shuffle_10k(r : @rand.Rng, arr : Array[Int32]) -> Int32 {
  r.shuffle(arr)
  arr[0] ^ arr[9999]
}

///|
fn bench_rand_u64_range_1m(r : @rand.Rng) -> Int32 {
  let mut acc = 0UL
  for _ in 0..<1000000 {
    acc = acc + r.uint64_range(100000UL)
  }
  (acc & 0x7FFF_FFFFUL).to_int()
}

///|
fn bench_std_u64_range_1m(r : @random.Rand) -> Int32 {
  let mut acc = 0UL
  for _ in 0..<1000000 {
    acc = acc + r.uint64(limit=100000UL)
  }
  (acc & 0x7FFF_FFFFUL).to_int()
}

///|
fn bench_rand_f32_1m(r : @rand.Rng) -> Int32 {
  let mut acc = 0.0F
  for _ in 0..<1000000 {
    acc = acc + r.float()
  }
  acc.to_int()
}

///|
fn bench_std_f32_1m(r : @random.Rand) -> Int32 {
  let mut acc = 0.0F
  for _ in 0..<1000000 {
    acc = acc + r.float()
  }
  acc.to_int()
}

///|
fn bench_std_shuffle_10k(r : @random.Rand, arr : Array[Int32]) -> Int32 {
  r.shuffle(arr.length(), (i, j) => {
    let t = arr[i]
    arr[i] = arr[j]
    arr[j] = t
  })
  arr[0] ^ arr[9999]
}

///|
fn main {
  let r = @rand.Rng(seed=42UL)
  let s = @random.Rand::chacha8(
    seed=b"\x2a\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00",
  )
  let fill_buf = FixedArray::make(65536, b'\x00')
  let shuf_arr = Array::makei(10000, i => i)

  let (ru64, a0) = @bench_util.measure_us(
    () => bench_rand_u64_1m(r),
    max_iters=2048,
  )
  let (su64, b0) = @bench_util.measure_us(
    () => bench_std_u64_1m(s),
    max_iters=2048,
  )
  let (rrng, a1) = @bench_util.measure_us(
    () => bench_rand_range_1m(r),
    max_iters=2048,
  )
  let (srng, b1) = @bench_util.measure_us(
    () => bench_std_range_1m(s),
    max_iters=2048,
  )
  let (rf64, a2) = @bench_util.measure_us(
    () => bench_rand_f64_1m(r),
    max_iters=2048,
  )
  let (sf64, b2) = @bench_util.measure_us(
    () => bench_std_f64_1m(s),
    max_iters=2048,
  )
  let (rfil, a3) = @bench_util.measure_us(
    () => bench_rand_fill_64k(r, fill_buf),
    max_iters=2048,
  )
  let (sfil, b3) = @bench_util.measure_us(
    () => bench_std_fill_64k(s, fill_buf),
    max_iters=2048,
  )
  let (rshf, a4) = @bench_util.measure_us(
    () => bench_rand_shuffle_10k(r, shuf_arr),
    max_iters=2048,
  )
  let (sshf, b4) = @bench_util.measure_us(
    () => bench_std_shuffle_10k(s, shuf_arr),
    max_iters=2048,
  )
  let (ru64r, a5) = @bench_util.measure_us(
    () => bench_rand_u64_range_1m(r),
    max_iters=2048,
  )
  let (su64r, b5) = @bench_util.measure_us(
    () => bench_std_u64_range_1m(s),
    max_iters=2048,
  )
  let (rf32, a6) = @bench_util.measure_us(
    () => bench_rand_f32_1m(r),
    max_iters=2048,
  )
  let (sf32, b6) = @bench_util.measure_us(
    () => bench_std_f32_1m(s),
    max_iters=2048,
  )

  let root : Map[String, Json] = Map([], capacity=2)
  root["sink"] = Json::number(
    (a0 ^ b0 ^ a1 ^ b1 ^ a2 ^ b2 ^ a3 ^ b3 ^ a4 ^ b4 ^ a5 ^ b5 ^ a6 ^ b6).to_double(),
  )
  root["benchmarks"] = Json::array([
    @bench_util.metric_pair("u64_1m", ru64, su64, 8000000),
    @bench_util.metric_pair("u32_range_1m", rrng, srng, 4000000),
    @bench_util.metric_pair("u64_range_1m", ru64r, su64r, 8000000),
    @bench_util.metric_pair("f64_1m", rf64, sf64, 8000000),
    @bench_util.metric_pair("f32_1m", rf32, sf32, 4000000),
    @bench_util.metric_pair("fill_64k", rfil, sfil, 65536),
    @bench_util.metric_pair("shuffle_10k", rshf, sshf, 40000),
  ])
  println(Json::object(root).stringify())
}
