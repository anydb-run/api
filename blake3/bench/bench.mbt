///|
fn bench_hash(buf : Bytes) -> Int32 {
  let d = @blake3.hash(buf)
  d[0].to_int() + d[31].to_int()
}

///|
fn bench_hash_blocks(buf : Bytes) -> Int32 {
  try {
    let (root, blocks) = @blake3.hash_blocks(buf)
    root[0].to_int() + blocks.length()
  } catch {
    _ => -1
  }
}

///|
fn bench_merge_root(blocks : Array[Bytes]) -> Int32 {
  try {
    let root = @blake3.merge_root(blocks)
    root[0].to_int() + root[31].to_int()
  } catch {
    _ => -1
  }
}

///|
fn main {
  let b64 = @bench_util.make_bytes(64)
  let b1k = @bench_util.make_bytes(1024)
  let b16k = @bench_util.make_bytes(16384)
  let b64k = @bench_util.make_bytes(65536)
  let b1m = @bench_util.make_bytes(1048576)
  let b4m = @bench_util.make_bytes(4194304)
  let merge_blocks : Array[Bytes] = Array::makei(64, i => {
    @blake3.hash(Bytes::makei(32, j => ((i * 13 + j) & 255).to_byte()))
  })

  let (u64, s0) = @bench_util.measure_us(() => bench_hash(b64), max_iters=8192)
  let (u1k, s1) = @bench_util.measure_us(() => bench_hash(b1k), max_iters=8192)
  let (u16k, s2) = @bench_util.measure_us(
    () => bench_hash(b16k),
    max_iters=8192,
  )
  let (u64k, s3) = @bench_util.measure_us(
    () => bench_hash(b64k),
    max_iters=8192,
  )
  let (u1m, s4) = @bench_util.measure_us(() => bench_hash(b1m), max_iters=8192)
  let (u4m, s5) = @bench_util.measure_us(() => bench_hash(b4m), max_iters=8192)
  let (ublk, s6) = @bench_util.measure_us(
    () => bench_hash_blocks(b4m),
    max_iters=8192,
  )
  let (umrg, s7) = @bench_util.measure_us(
    () => bench_merge_root(merge_blocks),
    max_iters=8192,
  )

  let root : Map[String, Json] = Map([], capacity=2)
  root["sink"] = Json::number(
    (s0 ^ s1 ^ s2 ^ s3 ^ s4 ^ s5 ^ s6 ^ s7).to_double(),
  )
  root["benchmarks"] = Json::array([
    @bench_util.metric_bytes("hash_64b", u64, 64),
    @bench_util.metric_bytes("hash_1k", u1k, 1024),
    @bench_util.metric_bytes("hash_16k", u16k, 16384),
    @bench_util.metric_bytes("hash_64k", u64k, 65536),
    @bench_util.metric_bytes("hash_1m", u1m, 1048576),
    @bench_util.metric_bytes("hash_4m", u4m, 4194304),
    @bench_util.metric_bytes("hash_blocks_4m", ublk, 4194304),
    @bench_util.metric_bytes("merge_root", umrg, 64 * 32),
  ])
  println(Json::object(root).stringify())
}
