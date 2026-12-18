///|
fn push_u32_buf(b : @buf.ByteBuf) -> Int32 {
  b.clear()
  for i = 0; i < 1024; i = i + 1 {
    b.write_uint32_le(i.reinterpret_as_uint() * 2654435761U)
  }
  b.length()
}

///|
fn push_u32_core(b : @buffer.Buffer) -> Int32 {
  b.reset()
  for i = 0; i < 1024; i = i + 1 {
    b.write_uint_le(i.reinterpret_as_uint() * 2654435761U)
  }
  b.length()
}

///|
fn push_u64_buf(b : @buf.ByteBuf) -> Int32 {
  b.clear()
  for i = 0; i < 512; i = i + 1 {
    b.write_uint64_le(i.to_uint64() * 0x9E37_79B9_7F4A_7C15UL)
  }
  b.length()
}

///|
fn push_u64_core(b : @buffer.Buffer) -> Int32 {
  b.reset()
  for i = 0; i < 512; i = i + 1 {
    b.write_uint64_le(i.to_uint64() * 0x9E37_79B9_7F4A_7C15UL)
  }
  b.length()
}

///|
fn push_bytes_buf(b : @buf.ByteBuf, chunk : Bytes) -> Int32 {
  b.clear()
  for _ in 0..<16 {
    b.write_bytesview(chunk)
  }
  b.length()
}

///|
fn push_bytes_core(b : @buffer.Buffer, chunk : Bytes) -> Int32 {
  b.reset()
  for _ in 0..<16 {
    b.write_bytesview(chunk)
  }
  b.length()
}

///|
fn mux_frame_buf(b : @buf.ByteBuf, payload : Bytes) -> Int32 {
  b.clear()
  b.write_uint32_le(0x4646_4952U)
  b.write_uint32_le(0U)
  b.write_uint32_le(0x5042_4557U)
  for i = 0; i < 16; i = i + 1 {
    b.write_uint16_le(i.to_uint16())
    b.write_uint24_le(256U)
    b.write_bytesview(payload[:256])
  }
  b.patch_uint32_le(4, (b.length() - 8).reinterpret_as_uint())
  b.length()
}

///|
fn push_utf8_buf(b : @buf.ByteBuf, text : String) -> Int32 {
  b.clear()
  b.write_string_utf8(text)
  b.length()
}

///|
fn push_utf8_core(b : @buffer.Buffer, text : String) -> Int32 {
  b.reset()
  b.write_string_utf8(text)
  b.length()
}

///|
fn find_byte_rb(rb : @buf.ReadBuf) -> Int32 {
  match rb.find_byte(0, b'\n') {
    Some(p) => p
    None => -1
  }
}

///|
fn find_byte_core(hay : BytesView) -> Int32 {
  match hay.find(b"\n") {
    Some(p) => p
    None => -1
  }
}

///|
fn find_crlf_rb(rb : @buf.ReadBuf) -> Int32 {
  match rb.find_crlf(0) {
    Some(p) => p
    None => -1
  }
}

///|
fn find_crlf_core(hay : BytesView) -> Int32 {
  match hay.find(b"\r\n") {
    Some(p) => p
    None => -1
  }
}

///|
fn parse_i64_rb(rb : @buf.ReadBuf, count : Int32) -> Int32 {
  let mut acc = 0L
  let mut off = 0
  for _ in 0..<count {
    match rb.parse_ascii_int64(off, 18) {
      Some(v) => acc = acc ^ v
      None => ()
    }
    off += 19
  }
  (acc & 0x7FFF_FFFFL).to_int()
}

///|
fn parse_i64_scalar(b : Bytes, count : Int32) -> Int32 {
  let mut acc = 0L
  let mut off = 0
  for _ in 0..<count {
    let mut v = 0L
    for j in 0..<18 {
      v = v * 10L + (b.unsafe_get(off + j).to_int() - b'0'.to_int()).to_int64()
    }
    acc = acc ^ v
    off += 19
  }
  (acc & 0x7FFF_FFFFL).to_int()
}

///|
fn mux_frame_core(b : @buffer.Buffer, payload : Bytes) -> Int32 {
  b.reset()
  b.write_uint_le(0x4646_4952U)
  b.write_uint_le(4176U)
  b.write_uint_le(0x5042_4557U)
  for i = 0; i < 16; i = i + 1 {
    b.write_uint16_le(i.to_uint16())
    b.write_byte(b'\x00')
    b.write_uint16_le(1U.to_uint16())
    b.write_bytesview(payload[:256])
  }
  b.length()
}

///|
fn main {
  let chunk4k = Bytes::makei(4096, i => (i * 31 + 7).to_byte())
  let b1 = @buf.ByteBuf(capacity=65536)
  let c1 = @buffer.Buffer(capacity=65536)
  let ascii_4k = String::make(4096, 'a')
  let hay_arr = FixedArray::make(4096, b'x')
  hay_arr[4094] = b'\r'
  hay_arr[4095] = b'\n'
  let hay_bytes = Bytes::from_array(hay_arr)
  let hay_view = hay_bytes[:]
  let rb_scan = @buf.ReadBuf()
  rb_scan.push(hay_view)
  let num_str = "123456789012345678\n".repeat(64)
  let num_buf = @buf.ByteBuf(capacity=num_str.length())
  num_buf.write_string_utf8(num_str)
  let num_bytes = num_buf.to_bytes()
  let rb_num = @buf.ReadBuf()
  rb_num.push(num_bytes)

  let (u32_o, s0) = @bench_util.measure_us(
    () => push_u32_buf(b1),
    max_iters=2048,
    med_iters=2,
  )
  let (u32_r, s1) = @bench_util.measure_us(
    () => push_u32_core(c1),
    max_iters=2048,
    med_iters=2,
  )
  let (u64_o, s2) = @bench_util.measure_us(
    () => push_u64_buf(b1),
    max_iters=2048,
    med_iters=2,
  )
  let (u64_r, s3) = @bench_util.measure_us(
    () => push_u64_core(c1),
    max_iters=2048,
    med_iters=2,
  )
  let (b64_o, s4) = @bench_util.measure_us(
    () => push_bytes_buf(b1, chunk4k),
    max_iters=2048,
    med_iters=2,
  )
  let (b64_r, s5) = @bench_util.measure_us(
    () => push_bytes_core(c1, chunk4k),
    max_iters=2048,
    med_iters=2,
  )
  let (mux_o, s6) = @bench_util.measure_us(
    () => mux_frame_buf(b1, chunk4k),
    max_iters=2048,
    med_iters=2,
  )
  let (mux_r, s7) = @bench_util.measure_us(
    () => mux_frame_core(c1, chunk4k),
    max_iters=2048,
    med_iters=2,
  )
  let (utf_o, s8) = @bench_util.measure_us(
    () => push_utf8_buf(b1, ascii_4k),
    max_iters=2048,
    med_iters=2,
  )
  let (utf_r, s9) = @bench_util.measure_us(
    () => push_utf8_core(c1, ascii_4k),
    max_iters=2048,
    med_iters=2,
  )
  let (fb_o, s10) = @bench_util.measure_us(
    () => find_byte_rb(rb_scan),
    max_iters=2048,
    med_iters=2,
  )
  let (fb_r, s11) = @bench_util.measure_us(
    () => find_byte_core(hay_view),
    max_iters=2048,
    med_iters=2,
  )
  let (fc_o, s12) = @bench_util.measure_us(
    () => find_crlf_rb(rb_scan),
    max_iters=2048,
    med_iters=2,
  )
  let (fc_r, s13) = @bench_util.measure_us(
    () => find_crlf_core(hay_view),
    max_iters=2048,
    med_iters=2,
  )
  let (pi_o, s14) = @bench_util.measure_us(
    () => parse_i64_rb(rb_num, 64),
    max_iters=2048,
    med_iters=2,
  )
  let (pi_r, s15) = @bench_util.measure_us(
    () => parse_i64_scalar(num_bytes, 64),
    max_iters=2048,
    med_iters=2,
  )

  let root : Map[String, Json] = Map([], capacity=2)
  root["sink"] = Json::number(
    (s0 ^
    s1 ^
    s2 ^
    s3 ^
    s4 ^
    s5 ^
    s6 ^
    s7 ^
    s8 ^
    s9 ^
    s10 ^
    s11 ^
    s12 ^
    s13 ^
    s14 ^
    s15).to_double(),
  )
  root["benchmarks"] = Json::array([
    @bench_util.metric_pair("push_u32_le_4k", u32_o, u32_r, 4096),
    @bench_util.metric_pair("push_u64_le_4k", u64_o, u64_r, 4096),
    @bench_util.metric_pair("push_bytes_64k", b64_o, b64_r, 65536),
    @bench_util.metric_pair(
      "frame_mux_4k",
      mux_o,
      mux_r,
      mux_frame_buf(b1, chunk4k),
    ),
    @bench_util.metric_pair("push_utf8_4k", utf_o, utf_r, 4096),
    @bench_util.metric_pair("find_byte_4k", fb_o, fb_r, 4096),
    @bench_util.metric_pair("find_crlf_4k", fc_o, fc_r, 4096),
    @bench_util.metric_pair("parse_i64_64x18", pi_o, pi_r, 64 * 18),
  ])
  println(Json::object(root).stringify())
}
