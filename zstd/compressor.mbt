///|
fn map_c_error(code : Int32) -> @core.ZstdError {
  match code {
    -2 => InvalidConfig("invalid parameter")
    -3 => DstTooSmall
    -4 => CorruptData("malformed zstd stream")
    -5 => WindowTooLarge(0L)
    -6 => OutputTooLarge(0L)
    -7 => ChecksumMismatch
    -8 => UnsupportedFeature("unsupported zstd feature")
    _ => InternalError("native zstd error code \{code}")
  }
}

///|
fn view_parts(v : BytesView) -> (Bytes, Int32, Int32) {
  (v.data(), v.start_offset(), v.length())
}

///|
/// Reusable one-shot Zstandard compressor context.
pub struct Compressor {
  priv handle : @nat.CctxHandle
  priv mut scratch : FixedArray[Byte]
}

///|
/// Creates a reusable `Compressor` with validated `cfg`.
pub fn Compressor::new(
  cfg~ : @core.ZstdConfig = @core.ZstdConfig::default(),
) -> Compressor raise @core.ZstdError {
  cfg.validate()
  let handle = @nat.cctx_new(
    cfg.level,
    cfg.window_log,
    if cfg.checksum {
      1
    } else {
      0
    },
    if cfg.content_size_flag {
      1
    } else {
      0
    },
  )
  { handle, scratch: FixedArray::make(4096, b'\x00'), }
}

///|
/// Updates compression parameters on an existing `Compressor` and shrinks oversized scratch buffers.
pub fn Compressor::reset(
  self : Compressor,
  cfg~ : @core.ZstdConfig = @core.ZstdConfig::default(),
) -> Unit raise @core.ZstdError {
  cfg.validate()
  @nat.cctx_set_params(
    self.handle,
    cfg.level,
    cfg.window_log,
    if cfg.checksum {
      1
    } else {
      0
    },
    if cfg.content_size_flag {
      1
    } else {
      0
    },
  )
  if self.scratch.length() > 1_048_576 {
    self.scratch = FixedArray::make(65536, b'\x00')
  }
}

///|
/// Compresses `src` into caller-supplied `dst` starting at `dst_offset`, returning bytes written.
pub fn Compressor::compress_into(
  self : Compressor,
  src : BytesView,
  dst : FixedArray[Byte],
  dst_offset~ : Int32 = 0,
) -> Int32 raise @core.ZstdError {
  if dst_offset < 0 || dst_offset > dst.length() {
    raise DstTooSmall
  }
  let (sbytes, soff, slen) = view_parts(src)
  let cap = dst.length() - dst_offset
  let res = @nat.compress_into(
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
/// Compresses `src` into a newly allocated exact-sized `Bytes`.
pub fn Compressor::compress(
  self : Compressor,
  src : BytesView,
) -> Bytes raise @core.ZstdError {
  let bound = @core.compress_bound(src.length())
  if bound > self.scratch.length() {
    let mut new_cap = self.scratch.length()
    if new_cap < 4096 {
      new_cap = 4096
    }
    while new_cap < bound && new_cap <= 1_073_741_823 {
      new_cap = new_cap * 2
    }
    if new_cap < bound {
      new_cap = bound
    }
    self.scratch = FixedArray::make(new_cap, b'\x00')
  }
  let n = self.compress_into(src, self.scratch)
  let out = FixedArray::make(n, b'\x00')
  FixedArray::unsafe_blit(out, 0, self.scratch, 0, n)
  out.unsafe_reinterpret_as_bytes()
}

///|
/// One-shot Zstandard compression convenience function.
pub fn compress(
  src : BytesView,
  level~ : Int32 = @core.HTTP_ZSTD_DEFAULT_LEVEL,
  window_log~ : Int32 = @core.HTTP_ZSTD_BUF_WINDOW_LOG,
  checksum~ : Bool = false,
) -> Bytes raise @core.ZstdError {
  let c = Compressor::new(cfg={
    level,
    window_log,
    checksum,
    content_size_flag: true,
  })
  c.compress(src)
}

///|
/// Reusable incremental Zstandard streaming compressor with immediate `flush()` support.
pub struct StreamCompressor {
  priv handle : @nat.CctxHandle
  priv mut cfg : @core.ZstdConfig
}

///|
/// Creates a `StreamCompressor` initialized with `cfg`.
pub fn StreamCompressor::new(
  cfg~ : @core.ZstdConfig = @core.ZstdConfig::http_streaming(),
) -> StreamCompressor raise @core.ZstdError {
  cfg.validate()
  let handle = @nat.cctx_new(
    cfg.level,
    cfg.window_log,
    if cfg.checksum {
      1
    } else {
      0
    },
    0,
  )
  @nat.stream_reset(
    handle,
    cfg.level,
    cfg.window_log,
    if cfg.checksum {
      1
    } else {
      0
    },
  )
  { handle, cfg, }
}

///|
/// Resets the streaming compressor for a new frame, reusing internal window & hash tables.
pub fn StreamCompressor::reset(
  self : StreamCompressor,
  cfg~ : @core.ZstdConfig = self.cfg,
) -> Unit raise @core.ZstdError {
  cfg.validate()
  self.cfg = cfg
  @nat.stream_reset(
    self.handle,
    cfg.level,
    cfg.window_log,
    if cfg.checksum {
      1
    } else {
      0
    },
  )
}

///|
fn StreamCompressor::take_bytes(
  self : StreamCompressor,
  ready : Int32,
) -> Bytes raise @core.ZstdError {
  if ready < 0 {
    raise map_c_error(ready)
  }
  if ready == 0 {
    return b""
  }
  let out = FixedArray::make(ready, b'\x00')
  let took = @nat.stream_take_out(self.handle, out, 0, ready)
  if took < 0 {
    raise map_c_error(took)
  }
  out.unsafe_reinterpret_as_bytes()
}

///|
/// Feeds `src` into the stream and returns any complete compressed blocks immediately available.
pub fn StreamCompressor::push(
  self : StreamCompressor,
  src : BytesView,
) -> Bytes raise @core.ZstdError {
  let (sbytes, soff, slen) = view_parts(src)
  let ready = @nat.stream_push(self.handle, sbytes, soff, slen)
  self.take_bytes(ready)
}

///|
/// Flushes all pending buffered bytes as a non-last RFC 8878 block, preserving window history.
pub fn StreamCompressor::flush(
  self : StreamCompressor,
) -> Bytes raise @core.ZstdError {
  let ready = @nat.stream_flush(self.handle)
  self.take_bytes(ready)
}

///|
/// Pushes `src` and immediately sync-flushes any pending bytes as a non-last block in one FFI copy.
pub fn StreamCompressor::push_flush(
  self : StreamCompressor,
  src : BytesView,
) -> Bytes raise @core.ZstdError {
  let (sbytes, soff, slen) = view_parts(src)
  let pushed = @nat.stream_push(self.handle, sbytes, soff, slen)
  if pushed < 0 {
    raise map_c_error(pushed)
  }
  let ready = @nat.stream_flush(self.handle)
  self.take_bytes(ready)
}

///|
/// Finishes the current Zstandard frame (`Last_Block=1` + optional checksum) and returns trailing bytes.
pub fn StreamCompressor::finish(
  self : StreamCompressor,
) -> Bytes raise @core.ZstdError {
  let ready = @nat.stream_finish(self.handle)
  self.take_bytes(ready)
}
