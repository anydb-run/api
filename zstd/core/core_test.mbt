///|
test "compress_bound grows safely" {
  assert_eq(@core.compress_bound(0), 128)
  assert_true(@core.compress_bound(1024) > 1024)
  assert_true(@core.compress_bound(1_000_000) > 1_000_000)
}

///|
test "config validation enforces Chrome max window_log" {
  let ok_cfg = @core.ZstdConfig::http_buffered()
  ok_cfg.validate(max_window_log=@core.HTTP_ZSTD_MAX_WINDOW_LOG)
  let stream_cfg = @core.ZstdConfig::http_streaming()
  stream_cfg.validate(max_window_log=@core.HTTP_ZSTD_MAX_WINDOW_LOG)

  let too_big : @core.ZstdConfig = { ..ok_cfg, window_log: 24, }
  let res = try {
    too_big.validate(max_window_log=@core.HTTP_ZSTD_MAX_WINDOW_LOG)
    false
  } catch {
    WindowTooLarge(_) => true
    _ => false
  }
  assert_true(res)
}

///|
test "parse_frame_header parses single-segment and windowed headers" {
  // Magic LE + FHD(0x20: single_segment=1, fcs=0 => 1-byte FCS) + FCS(42)
  let ss_frame = b"\x28\xb5\x2f\xfd\x20\x2a"
  let h1 = @core.parse_frame_header(ss_frame)
  assert_eq(h1.single_segment, true)
  assert_eq(h1.content_size, Some(42L))
  assert_eq(h1.window_size, 42L)
  assert_eq(h1.has_checksum, false)
  assert_eq(h1.header_len, 6)

  // Magic LE + FHD(0x04: checksum=1, single_segment=0) + WD(0x50 => exp=10 => window=1MiB)
  let win_frame = b"\x28\xb5\x2f\xfd\x04\x50"
  let h2 = @core.parse_frame_header(win_frame)
  assert_eq(h2.single_segment, false)
  assert_eq(h2.content_size, None)
  assert_eq(h2.window_size, 1024L * 1024L)
  assert_eq(h2.has_checksum, true)
  assert_eq(h2.header_len, 6)
}
