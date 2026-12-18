///|
fn bench_ihash(buf : Bytes) -> Int32 {
  (@ihash.hash64(buf) & 0x7FFF_FFFFUL).to_int()
}

///|
fn bench_stdlib_hasher(buf : Bytes) -> Int32 {
  let h = Hasher()
  h.combine_bytes(buf)
  h.finalize()
}

///|
fn bench_stream(st : @ihash.Stream, out : FixedArray[Byte]) -> Int32 {
  st.seek(0UL)
  st.fill(out)
  out[0].to_int() ^ out[out.length() - 1].to_int()
}

///|
fn main {
  let b16 = @bench_util.make_bytes(16)
  let b64 = @bench_util.make_bytes(64)
  let b256 = @bench_util.make_bytes(256)
  let b1k = @bench_util.make_bytes(1024)
  let b16k = @bench_util.make_bytes(16384)
  let b1m = @bench_util.make_bytes(1048576)
  let st = @ihash.Stream(b"bench-stream-key")
  let st_out = FixedArray::make(1048576, b'\x00')

  let (u16, s0) = @bench_util.measure_us(
    () => bench_ihash(b16),
    max_iters=65536,
  )
  let (u64, s1) = @bench_util.measure_us(
    () => bench_ihash(b64),
    max_iters=65536,
  )
  let (u256, s2) = @bench_util.measure_us(
    () => bench_ihash(b256),
    max_iters=65536,
  )
  let (u1k, s3) = @bench_util.measure_us(
    () => bench_ihash(b1k),
    max_iters=65536,
  )
  let (u16k, s4) = @bench_util.measure_us(
    () => bench_ihash(b16k),
    max_iters=65536,
  )
  let (u1m, s5) = @bench_util.measure_us(
    () => bench_ihash(b1m),
    max_iters=65536,
  )
  let (ust, s6) = @bench_util.measure_us(
    () => bench_stream(st, st_out),
    max_iters=65536,
  )

  let (h16, c0) = @bench_util.measure_us(
    () => bench_stdlib_hasher(b16),
    max_iters=65536,
  )
  let (h64, c1) = @bench_util.measure_us(
    () => bench_stdlib_hasher(b64),
    max_iters=65536,
  )
  let (h256, c2) = @bench_util.measure_us(
    () => bench_stdlib_hasher(b256),
    max_iters=65536,
  )
  let (h1k, c3) = @bench_util.measure_us(
    () => bench_stdlib_hasher(b1k),
    max_iters=65536,
  )
  let (h16k, c4) = @bench_util.measure_us(
    () => bench_stdlib_hasher(b16k),
    max_iters=65536,
  )
  let (h1m, c5) = @bench_util.measure_us(
    () => bench_stdlib_hasher(b1m),
    max_iters=65536,
  )

  let root : Map[String, Json] = Map([], capacity=3)
  root["sink"] = Json::number(
    (s0 ^ s1 ^ s2 ^ s3 ^ s4 ^ s5 ^ s6 ^ c0 ^ c1 ^ c2 ^ c3 ^ c4 ^ c5).to_double(),
  )
  root["ihash"] = Json::array([
    @bench_util.metric_bytes("hash_16b", u16, 16),
    @bench_util.metric_bytes("hash_64b", u64, 64),
    @bench_util.metric_bytes("hash_256b", u256, 256),
    @bench_util.metric_bytes("hash_1k", u1k, 1024),
    @bench_util.metric_bytes("hash_16k", u16k, 16384),
    @bench_util.metric_bytes("hash_1m", u1m, 1048576),
    @bench_util.metric_bytes("stream_1m", ust, 1048576),
  ])
  root["stdlib"] = Json::array([
    @bench_util.metric_bytes("hash_16b", h16, 16),
    @bench_util.metric_bytes("hash_64b", h64, 64),
    @bench_util.metric_bytes("hash_256b", h256, 256),
    @bench_util.metric_bytes("hash_1k", h1k, 1024),
    @bench_util.metric_bytes("hash_16k", h16k, 16384),
    @bench_util.metric_bytes("hash_1m", h1m, 1048576),
  ])
  println(Json::object(root).stringify())
}
