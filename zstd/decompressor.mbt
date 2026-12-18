///|
/// Reports the active native hardware acceleration ISA compiled/detected at runtime.
pub fn cpu_features() -> String {
  let mask = @nat.cpu_features()
  if (mask & 4) != 0 {
    "x86_64-avx512+bmi2"
  } else if (mask & 2) != 0 {
    "x86_64-avx2+bmi2"
  } else if (mask & 1) != 0 {
    "arm64-neon"
  } else {
    "scalar"
  }
}

///|
/// Reusable bounded Zstandard decompressor enforcing window size and output byte limits.
pub struct Decompressor {
  priv handle : @nat.DctxHandle
  priv mut max_window_log : Int32
  priv mut max_output_bytes : Int32
}

///|
/// Creates a `Decompressor` bounded to `max_window_log` (default Chrome/RFC 9659 8 MiB) and `max_output_bytes`.
pub fn Decompressor::new(
  max_window_log~ : Int32 = @core.HTTP_ZSTD_MAX_WINDOW_LOG,
  max_output_bytes~ : Int32 = 64 * 1024 * 1024,
) -> Decompressor raise @core.ZstdError {
  if max_window_log < @core.MIN_WINDOW_LOG ||
    max_window_log > @core.MAX_WINDOW_LOG {
    raise InvalidConfig(
      "max_window_log must be in \{@core.MIN_WINDOW_LOG}..=\{@core.MAX_WINDOW_LOG}",
    )
  }
  if max_output_bytes < 0 {
    raise InvalidConfig("max_output_bytes must be non-negative")
  }
  let handle = @nat.dctx_new(max_window_log, max_output_bytes)
  { handle, max_window_log, max_output_bytes, }
}

///|
/// Updates window and output byte limits on an existing `Decompressor` for reuse.
pub fn Decompressor::reset(
  self : Decompressor,
  max_window_log~ : Int32 = self.max_window_log,
  max_output_bytes~ : Int32 = self.max_output_bytes,
) -> Unit raise @core.ZstdError {
  if max_window_log < @core.MIN_WINDOW_LOG ||
    max_window_log > @core.MAX_WINDOW_LOG {
    raise InvalidConfig(
      "max_window_log must be in \{@core.MIN_WINDOW_LOG}..=\{@core.MAX_WINDOW_LOG}",
    )
  }
  if max_output_bytes < 0 {
    raise InvalidConfig("max_output_bytes must be non-negative")
  }
  self.max_window_log = max_window_log
  self.max_output_bytes = max_output_bytes
  @nat.dctx_set_limits(self.handle, max_window_log, max_output_bytes)
}

///|
/// Decompresses `src` directly into `dst` starting at `dst_offset`, returning bytes written.
pub fn Decompressor::decompress_into(
  self : Decompressor,
  src : BytesView,
  dst : FixedArray[Byte],
  dst_offset~ : Int32 = 0,
) -> Int32 raise @core.ZstdError {
  if dst_offset < 0 || dst_offset > dst.length() {
    raise DstTooSmall
  }
  let (sbytes, soff, slen) = view_parts(src)
  let cap = dst.length() - dst_offset
  let res = @nat.decompress_into(
    self.handle,
    sbytes,
    soff,
    slen,
    dst,
    dst_offset,
    cap,
  )
  if res < 0 {
    raise map_c_error(res)
  }
  res
}

///|
fn Decompressor::decompress_via_stream(
  self : Decompressor,
  src : BytesView,
) -> Bytes raise @core.ZstdError {
  let sd = StreamDecompressor::new(
    max_window_log=self.max_window_log,
    max_output_bytes=self.max_output_bytes,
  )
  let p1 = sd.push(src)
  sd.finish()
  p1
}

///|
/// Decompresses `src` into exact-sized `Bytes`, supporting pledged-size, unknown-size, and multi-frame streams.
pub fn Decompressor::decompress(
  self : Decompressor,
  src : BytesView,
) -> Bytes raise @core.ZstdError {
  let (sbytes, soff, slen) = view_parts(src)
  let probe = @nat.decompress_probe(self.handle, sbytes, soff, slen)
  if probe == -1000 {
    return self.decompress_via_stream(src)
  }
  if probe < 0 {
    raise map_c_error(probe)
  }
  if probe == 0 {
    // Still verify checksum / block structure on 0-byte frame (or fall back on multi-frame)
    let dummy = FixedArray::make(0, b'\x00')
    let n = @nat.decompress_into(self.handle, sbytes, soff, slen, dummy, 0, 0)
    if n == -3 {
      return self.decompress_via_stream(src)
    }
    if n < 0 {
      raise map_c_error(n)
    }
    return b""
  }
  let out = FixedArray::make(probe, b'\x00')
  let n = @nat.decompress_into(self.handle, sbytes, soff, slen, out, 0, probe)
  if n == -3 {
    return self.decompress_via_stream(src)
  }
  if n < 0 {
    raise map_c_error(n)
  }
  if n == probe {
    return out.unsafe_reinterpret_as_bytes()
  }
  let exact = FixedArray::make(n, b'\x00')
  FixedArray::unsafe_blit(exact, 0, out, 0, n)
  exact.unsafe_reinterpret_as_bytes()
}

///|
/// One-shot bounded Zstandard decompression convenience function.
pub fn decompress(
  src : BytesView,
  max_window_log~ : Int32 = @core.HTTP_ZSTD_MAX_WINDOW_LOG,
  max_output_bytes~ : Int32 = 64 * 1024 * 1024,
) -> Bytes raise @core.ZstdError {
  let d = Decompressor::new(max_window_log~, max_output_bytes~)
  d.decompress(src)
}

///|
/// Incremental bounded Zstandard streaming decompressor.
pub struct StreamDecompressor {
  priv handle : @nat.DctxHandle
  priv mut max_window_log : Int32
  priv mut max_output_bytes : Int32
}

///|
/// Creates a `StreamDecompressor` bounded by `max_window_log` and `max_output_bytes`.
pub fn StreamDecompressor::new(
  max_window_log~ : Int32 = @core.HTTP_ZSTD_MAX_WINDOW_LOG,
  max_output_bytes~ : Int32 = 64 * 1024 * 1024,
) -> StreamDecompressor raise @core.ZstdError {
  if max_window_log < @core.MIN_WINDOW_LOG ||
    max_window_log > @core.MAX_WINDOW_LOG {
    raise InvalidConfig(
      "max_window_log must be in \{@core.MIN_WINDOW_LOG}..=\{@core.MAX_WINDOW_LOG}",
    )
  }
  if max_output_bytes < 0 {
    raise InvalidConfig("max_output_bytes must be non-negative")
  }
  let handle = @nat.dctx_new(max_window_log, max_output_bytes)
  @nat.dstream_reset(handle, max_window_log, max_output_bytes)
  { handle, max_window_log, max_output_bytes, }
}

///|
/// Resets the streaming decompressor for reuse.
pub fn StreamDecompressor::reset(
  self : StreamDecompressor,
  max_window_log~ : Int32 = self.max_window_log,
  max_output_bytes~ : Int32 = self.max_output_bytes,
) -> Unit raise @core.ZstdError {
  if max_window_log < @core.MIN_WINDOW_LOG ||
    max_window_log > @core.MAX_WINDOW_LOG {
    raise InvalidConfig(
      "max_window_log must be in \{@core.MIN_WINDOW_LOG}..=\{@core.MAX_WINDOW_LOG}",
    )
  }
  if max_output_bytes < 0 {
    raise InvalidConfig("max_output_bytes must be non-negative")
  }
  self.max_window_log = max_window_log
  self.max_output_bytes = max_output_bytes
  @nat.dstream_reset(self.handle, max_window_log, max_output_bytes)
}

///|
/// Pushes a compressed chunk and returns newly decompressed bytes.
pub fn StreamDecompressor::push(
  self : StreamDecompressor,
  chunk : BytesView,
) -> Bytes raise @core.ZstdError {
  let (sbytes, soff, slen) = view_parts(chunk)
  let ready = @nat.dstream_push(self.handle, sbytes, soff, slen)
  if ready < 0 {
    raise map_c_error(ready)
  }
  if ready == 0 {
    return b""
  }
  let out = FixedArray::make(ready, b'\x00')
  let took = @nat.dstream_take_out(self.handle, ready, out, 0, ready)
  if took < 0 {
    raise map_c_error(took)
  }
  out.unsafe_reinterpret_as_bytes()
}

///|
/// Verifies end-of-frame completeness and any trailing XXH64 checksum.
pub fn StreamDecompressor::finish(
  self : StreamDecompressor,
) -> Unit raise @core.ZstdError {
  let r = @nat.dstream_finish(self.handle)
  if r < 0 {
    raise map_c_error(r)
  }
}
