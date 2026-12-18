///|
fn make_rle(len : Int32, byte : Byte) -> Bytes {
  FixedArray::make(len, byte).unsafe_reinterpret_as_bytes()
}

///|
fn make_pattern(len : Int32, seed : UInt32) -> Bytes {
  let arr = FixedArray::make(len, b'\x00')
  let mut s = seed
  for i = 0; i < len; i = i + 1 {
    s = s ^ (s << 13)
    s = s ^ (s >> 17)
    s = s ^ (s << 5)
    arr[i] = (s & 0xFFU).to_byte()
  }
  arr.unsafe_reinterpret_as_bytes()
}

///|
fn make_structured_json(rows : Int32) -> Bytes {
  let buf = StringBuilder()
  buf.write_string("[")
  for i = 0; i < rows; i = i + 1 {
    if i > 0 {
      buf.write_string(",")
    }
    buf.write_string(
      "{\"id\":\{i},\"name\":\"user_\{i % 37}\",\"email\":\"user_\{i % 37}@example.com\",\"active\":true,\"score\":\{i * 17 % 1000},\"tags\":[\"alpha\",\"beta\",\"zstd\",\"http\"]}",
    )
  }
  buf.write_string("]")
  let s = buf.to_string()
  let arr = FixedArray::make(s.length(), b'\x00')
  for i = 0; i < s.length(); i = i + 1 {
    arr[i] = s.unsafe_get(i).to_byte()
  }
  arr.unsafe_reinterpret_as_bytes()
}

///|
test "cpu_features reports supported hardware SIMD backend" {
  let f = @zstd.cpu_features()
  assert_true(
    f == "arm64-neon" ||
    f == "x86_64-avx512+bmi2" ||
    f == "x86_64-avx2+bmi2" ||
    f == "scalar",
  )
}

///|
test "roundtrip empty, tiny, RLE, and random incompressible inputs" {
  for checksum in [false, true] {
    for lvl in [-3, 1, 3, 6] {
      let empty = b""
      let c_empty = @zstd.compress(empty, level=lvl, checksum~)
      assert_eq(@zstd.decompress(c_empty), empty)

      let one = b"X"
      let c_one = @zstd.compress(one, level=lvl, checksum~)
      assert_eq(@zstd.decompress(c_one), one)

      let tiny = b"hello zstd!"
      let c_tiny = @zstd.compress(tiny, level=lvl, checksum~)
      assert_eq(@zstd.decompress(c_tiny), tiny)

      let rle = make_rle(100_000, b'A')
      let c_rle = @zstd.compress(rle, level=lvl, checksum~)
      assert_true(c_rle.length() < 64)
      assert_eq(@zstd.decompress(c_rle), rle)

      let rnd = make_pattern(65_536, 0x12345678U)
      let c_rnd = @zstd.compress(rnd, level=lvl, checksum~)
      assert_eq(@zstd.decompress(c_rnd), rnd)
    }
  }
}

///|
test "roundtrip structured JSON across all levels and multi-block (>256KiB)" {
  let small_json = make_structured_json(120)
  let big_json = make_structured_json(3500) // ~450 KiB -> 4 blocks
  assert_true(big_json.length() > 300_000)

  for lvl in [-2, 1, 2, 3, 4, 5, 6, 9] {
    let comp = @zstd.Compressor::new(
      cfg=@core.ZstdConfig::http_buffered(level=lvl),
    )
    let cs = comp.compress(small_json)
    let cb = comp.compress(big_json)
    assert_true(cs.length() < small_json.length() / 4)
    assert_true(cb.length() < big_json.length() / 4)

    // Verify Chrome 8 MiB window limit on frame headers
    let hs = @core.parse_frame_header(cs)
    let hb = @core.parse_frame_header(cb)
    assert_true(hs.window_size <= @core.HTTP_ZSTD_MAX_WINDOW_BYTES.to_int64())
    assert_true(hb.window_size <= @core.HTTP_ZSTD_MAX_WINDOW_BYTES.to_int64())

    assert_eq(@zstd.decompress(cs), small_json)
    let big_dec = @zstd.decompress(cb) catch {
      e => fail("failed big_json at lvl=\{lvl} c_len=\{cb.length()}: \{e}")
    }
    assert_eq(big_dec, big_json)
  }
}

///|
test "reusable Compressor produces valid results across many calls without zeroing cost" {
  let comp = @zstd.Compressor::new(cfg=@core.ZstdConfig::http_buffered())
  let decomp = @zstd.Decompressor::new()
  let d1 = make_structured_json(60)
  let d2 = make_rle(5000, b'Z')
  let d3 = make_pattern(2000, 0x9E3779B9U)
  let d4 = make_structured_json(400)

  for i = 0; i < 10; i = i + 1 {
    let p = match i % 4 {
      0 => d1
      1 => d2
      2 => d3
      _ => d4
    }
    let c = comp.compress(p)
    assert_eq(decomp.decompress(c), p)
  }
}

///|
test "streaming compress with incremental sync-flush and incremental decompress" {
  let sc = @zstd.StreamCompressor::new(cfg={
    ..@core.ZstdConfig::http_streaming(level=3),
    checksum: true,
  })
  let sd = @zstd.StreamDecompressor::new()
  let chunk1 = make_structured_json(80)
  let chunk2 = make_structured_json(200)
  let chunk3 = make_pattern(3000, 0xCAFEBABEU)

  let out_wire : Array[Bytes] = []
  let out_dec : Array[Bytes] = []

  let w1 = sc.push(chunk1)
  if !w1.is_empty() {
    out_wire.push(w1)
    out_dec.push(sd.push(w1))
  }
  let wf1 = sc.flush()
  // Sync flush MUST produce bytes immediately so HTTP streaming never stalls!
  assert_true(wf1.length() > 0)
  out_wire.push(wf1)
  let d1 = sd.push(wf1)
  out_dec.push(d1)
  assert_eq(d1, chunk1)

  let w2 = sc.push(chunk2)
  if !w2.is_empty() {
    out_wire.push(w2)
    out_dec.push(sd.push(w2))
  }
  let wf2 = sc.flush()
  assert_true(wf2.length() > 0)
  out_wire.push(wf2)
  let d2 = sd.push(wf2)
  out_dec.push(d2)
  assert_eq(d2, chunk2)

  let w3 = sc.push(chunk3)
  if !w3.is_empty() {
    out_wire.push(w3)
    out_dec.push(sd.push(w3))
  }
  let wfin = sc.finish()
  assert_true(wfin.length() > 0)
  out_wire.push(wfin)
  let d3 = sd.push(wfin)
  out_dec.push(d3)
  sd.finish()
  assert_eq(d3, chunk3)

  // Also test one-shot Decompressor handles concatenated streaming frame without FCS
  let total_wire = FixedArray::make(
    out_wire.fold(init=0, (acc, b) => acc + b.length()),
    b'\x00',
  )
  let mut off = 0
  for b in out_wire {
    total_wire.unsafe_blit(off, FixedArray::from_iter(b.iter()), 0, b.length())
    off += b.length()
  }
  let wire_bytes = total_wire.unsafe_reinterpret_as_bytes()
  let hdr = @core.parse_frame_header(wire_bytes)
  assert_eq(hdr.content_size, None)
  assert_eq(hdr.window_size, 65536L)
  assert_eq(
    @zstd.decompress(wire_bytes).length(),
    chunk1.length() + chunk2.length() + chunk3.length(),
  )
}

///|
test "security limits reject >8MiB window, output bombs, and corrupted checksums" {
  let payload = make_structured_json(150)
  // Frame declaring window_log = 24 (16 MiB), disallowed by Chrome max 23
  let comp24 = @zstd.Compressor::new(cfg={
    level: 3,
    window_log: 24,
    checksum: true,
    content_size_flag: false,
  })
  let c24 = comp24.compress(payload)
  let win_err = try {
    ignore(@zstd.decompress(c24, max_window_log=@core.HTTP_ZSTD_MAX_WINDOW_LOG))
    false
  } catch {
    WindowTooLarge(_) => true
    _ => false
  }
  assert_true(win_err)

  // Same frame succeeds when general limit allows 24, fails output bomb limit
  assert_eq(@zstd.decompress(c24, max_window_log=24), payload)
  let out_err = try {
    ignore(@zstd.decompress(c24, max_window_log=24, max_output_bytes=100))
    false
  } catch {
    OutputTooLarge(_) => true
    _ => false
  }
  assert_true(out_err)

  // Corrupt trailing checksum byte
  let arr = FixedArray::from_iter(c24.iter())
  arr[arr.length() - 1] = (arr[arr.length() - 1].to_int() ^ 0xFF).to_byte()
  let csum_err = try {
    ignore(
      @zstd.decompress(arr.unsafe_reinterpret_as_bytes(), max_window_log=24),
    )
    false
  } catch {
    ChecksumMismatch => true
    _ => false
  }
  assert_true(csum_err)
}

///|
fn concat_bytes(parts : Array[Bytes]) -> Bytes {
  let total = parts.fold(init=0, (acc, b) => acc + b.length())
  let out = FixedArray::make(total, b'\x00')
  let mut off = 0
  for b in parts {
    let arr = FixedArray::from_iter(b.iter())
    out.unsafe_blit(off, arr, 0, b.length())
    off += b.length()
  }
  out.unsafe_reinterpret_as_bytes()
}

///|
fn make_skippable_frame(tag : UInt32, payload : Bytes) -> Bytes {
  let n = payload.length()
  let out = FixedArray::make(8 + n, b'\x00')
  let magic = @core.ZSTD_MAGIC_SKIPPABLE_START | (tag & 0xFU)
  out[0] = (magic & 0xFFU).to_byte()
  out[1] = ((magic >> 8) & 0xFFU).to_byte()
  out[2] = ((magic >> 16) & 0xFFU).to_byte()
  out[3] = ((magic >> 24) & 0xFFU).to_byte()
  let len_u = n.reinterpret_as_uint()
  out[4] = (len_u & 0xFFU).to_byte()
  out[5] = ((len_u >> 8) & 0xFFU).to_byte()
  out[6] = ((len_u >> 16) & 0xFFU).to_byte()
  out[7] = ((len_u >> 24) & 0xFFU).to_byte()
  out.unsafe_blit(8, FixedArray::from_iter(payload.iter()), 0, n)
  out.unsafe_reinterpret_as_bytes()
}

///|
test "small windows (<128KiB) respect RFC 8878 block_max <= window_size" {
  // 100 KiB payload in 64 KiB window (one-shot and un-flushed streaming)
  let p100k = make_structured_json(900)
  assert_true(p100k.length() > 80_000)

  let c16 = @zstd.Compressor::new(cfg={
    level: 3,
    window_log: 16,
    checksum: true,
    content_size_flag: true,
  })
  let w16 = c16.compress(p100k)
  assert_eq(@zstd.decompress(w16), p100k)

  let sc16 = @zstd.StreamCompressor::new(cfg={
    level: 3,
    window_log: 16,
    checksum: true,
    content_size_flag: false,
  })
  let s1 = sc16.push(p100k)
  let s2 = sc16.finish()
  let stream_wire = concat_bytes([s1, s2])
  assert_eq(@zstd.decompress(stream_wire), p100k)

  // 10 KiB payload in 1 KiB window (window_log = 10)
  let p10k = make_structured_json(100)
  let sc10 = @zstd.StreamCompressor::new(cfg={
    level: 5,
    window_log: 10,
    checksum: true,
    content_size_flag: false,
  })
  let b1 = sc10.push_flush(p10k)
  let b2 = sc10.finish()
  let wire10 = concat_bytes([b1, b2])
  assert_eq(@zstd.decompress(wire10), p10k)
}

///|
test "multi-frame decompression, skippable frames, and byte-by-byte streaming" {
  let a = b"first-frame-"
  let b = make_structured_json(20)
  let c = make_rle(500, b'R')

  // Concatenated pledged FCS frames + skippable frames + empty-FCS first frame
  let f_empty = @zstd.compress(b"", checksum=true)
  let f1 = @zstd.compress(a, checksum=true)
  let f2 = @zstd.compress(b, checksum=true)
  let f3 = @zstd.Compressor::new(cfg={
    level: 3,
    window_log: 16,
    checksum: true,
    content_size_flag: false,
  }).compress(c)
  let skip = make_skippable_frame(3U, b"metadata-skip")

  let multi1 = concat_bytes([skip, f_empty, f1, skip, f2, f3, skip])
  let expected = concat_bytes([a, b, c])
  assert_eq(@zstd.decompress(multi1), expected)

  // 1-byte-at-a-time streaming decompression across multi-frame input
  let sd = @zstd.StreamDecompressor::new()
  let out_parts : Array[Bytes] = []
  for i = 0; i < multi1.length(); i = i + 1 {
    let part = sd.push(multi1[i:i + 1])
    if !part.is_empty() {
      out_parts.push(part)
    }
  }
  sd.finish()
  assert_eq(concat_bytes(out_parts), expected)
}

///|
test "security: zip bomb across frames, max_output_bytes=0, DstTooSmall vs OutputTooLarge, dict_id, and cross-frame ref" {
  // Multi-frame zip-bomb (unknown FCS frames) must enforce cumulative max_output_bytes
  let sc = @zstd.StreamCompressor::new(
    cfg=@core.ZstdConfig::http_streaming(level=1),
  )
  let chunk = make_rle(400, b'Z')
  let p1 = sc.push_flush(chunk)
  let p2 = sc.finish()
  let uf = concat_bytes([p1, p2])
  let bomb = concat_bytes([uf, uf, uf])

  let one_shot_bomb = try {
    ignore(@zstd.decompress(bomb, max_output_bytes=1000))
    false
  } catch {
    OutputTooLarge(_) => true
    _ => false
  }
  assert_true(one_shot_bomb)

  let sd_bomb = @zstd.StreamDecompressor::new(max_output_bytes=1000)
  let stream_bomb = try {
    ignore(sd_bomb.push(uf))
    ignore(sd_bomb.push(uf))
    ignore(sd_bomb.push(uf))
    sd_bomb.finish()
    false
  } catch {
    OutputTooLarge(_) => true
    _ => false
  }
  assert_true(stream_bomb)

  // max_output_bytes = 0 allows empty frame, rejects non-empty frame, and rejects negative reset
  let d0 = @zstd.Decompressor::new(max_output_bytes=0)
  assert_eq(d0.decompress(@zstd.compress(b"")), b"")
  let reject0 = try {
    ignore(d0.decompress(@zstd.compress(b"X")))
    false
  } catch {
    OutputTooLarge(_) => true
    _ => false
  }
  assert_true(reject0)

  let neg_reset = try {
    let sd0 = @zstd.StreamDecompressor::new(max_output_bytes=0)
    sd0.reset(max_output_bytes=-1)
    false
  } catch {
    InvalidConfig(_) => true
    _ => false
  }
  assert_true(neg_reset)

  // decompress_into distinguishes DstTooSmall vs OutputTooLarge and reset works
  let d = @zstd.Decompressor::new(max_output_bytes=1024)
  let c100 = @zstd.compress(make_structured_json(5))
  let small_dst = FixedArray::make(8, b'\x00')
  let dst_err = try {
    ignore(d.decompress_into(c100, small_dst))
    false
  } catch {
    DstTooSmall => true
    _ => false
  }
  assert_true(dst_err)

  d.reset(max_output_bytes=20)
  let big_dst = FixedArray::make(1024, b'\x00')
  let out_lim_err = try {
    ignore(d.decompress_into(c100, big_dst))
    false
  } catch {
    OutputTooLarge(_) => true
    _ => false
  }
  assert_true(out_lim_err)

  // Frame declaring non-zero dict_id -> UnsupportedFeature
  // Magic(4) + FHD(0x21 = single_seg | did_flag=1) + dict_id=1 + fcs=0 + last empty raw block(3)
  let with_did = b"\x28\xb5\x2f\xfd\x21\x01\x00\x01\x00\x00"
  let did_err = try {
    ignore(@zstd.decompress(with_did))
    false
  } catch {
    UnsupportedFeature(_) => true
    _ => false
  }
  assert_true(did_err)

  // Huge skippable frame length in StreamDecompressor does not OOM and reports CorruptData on finish
  let sd_skip = @zstd.StreamDecompressor::new()
  assert_eq(
    sd_skip.push(b"\x50\x2a\x4d\x18\xff\xff\xff\x7f" + make_rle(64, b'\x00')),
    b"",
  )
  let skip_err = try {
    sd_skip.finish()
    false
  } catch {
    CorruptData(_) => true
    _ => false
  }
  assert_true(skip_err)

  // Reserved bits in sequence mode byte (mode = 0x03) -> CorruptData
  // Block: last compressed (len=5): raw 0 lits (0x00), nb_seq=1 (0x01), mode=0x03, dummy bytes
  let bad_mode = b"\x28\xb5\x2f\xfd\x20\x05\x2d\x00\x00\x00\x01\x03\x01\x01"
  let mode_err = try {
    ignore(@zstd.decompress(bad_mode))
    false
  } catch {
    CorruptData(_) => true
    _ => false
  }
  assert_true(mode_err)

  // Trailing garbage in nb_seq == 0 sequence section -> CorruptData
  let trailing_seq = b"\x28\xb5\x2f\xfd\x20\x02\x25\x00\x00\x00\x00\x99"
  let seq_err = try {
    ignore(@zstd.decompress(trailing_seq))
    false
  } catch {
    CorruptData(_) => true
    _ => false
  }
  assert_true(seq_err)

  // Small dst_cap (< 16) with FCS=8, RLE literals of len 16? No, valid small payload FCS=4 with Compressor::reset across strategies
  let comp = @zstd.Compressor::new(cfg={
    level: -5,
    window_log: 12,
    checksum: true,
    content_size_flag: true,
  })
  for lvl in [-5, -4, 0, 4, 7, 12] {
    comp.reset(cfg={
      level: lvl,
      window_log: 16,
      checksum: true,
      content_size_flag: true,
    })
    let src = make_structured_json(250)
    assert_eq(@zstd.decompress(comp.compress(src)), src)
  }
  ignore(d0)
}

///|
test "many small flushes across non-aligned window slides and context resets" {
  let sc = @zstd.StreamCompressor::new()
  let data = make_structured_json(2200)
  for level in [1, 3, 6] {
    sc.reset(cfg={ ..@core.ZstdConfig::http_streaming(level~), checksum: true, })
    let sd = @zstd.StreamDecompressor::new()
    for off = 0; off < data.length(); off = off + 509 {
      let chunk = data[off:(off + 509).min(data.length())]
      assert_eq(sd.push(sc.push_flush(chunk)), chunk.to_owned())
    }
    assert_true(sd.push(sc.finish()).is_empty())
    sd.finish()
  }
}

///|
test "short-frame DFAST and dense history produce identical blocks across promotion" {
  let data = make_pattern(2048, 719U)
  for level in [3, 4] {
    let cfg = { ..@core.ZstdConfig::http_streaming(level~), checksum: true, }
    let dense = @zstd.StreamCompressor::new(cfg~)
    ignore(dense.push_flush(data))
    dense.reset()
    let small = @zstd.StreamCompressor::new(cfg~)
    for n in [0, 3, 128, 128, 512, 2048, 128] {
      assert_eq(small.push_flush(data[:n]), dense.push_flush(data[:n]))
    }
    assert_eq(small.finish(), dense.finish())
    small.reset()
    assert_eq(small.finish(), @zstd.StreamCompressor::new(cfg~).finish())
  }
}
