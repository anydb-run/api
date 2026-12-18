///|
/// Configuration for native HTTP Zstandard response compression and request decompression.
#derive(Eq, @debug.Debug)
pub(all) struct CompressConfig {
  enabled : Bool
  min_len : Int32
  level : Int32
  window_log : Int32
  stream_window_log : Int32
  req_decompress : Bool
  /// Decode one zstd layer on demand. Checksum validation requires reading to EOF.
  stream_req_decompress : Bool
  max_req_window_log : Int32
  max_req_body_len : Int32
  max_req_layers : Int32
}

///|
/// Default HTTP compression settings honoring Chrome 123+ / Firefox 126+ / RFC 9659 limits (`window_log <= 23`).
pub fn CompressConfig::default() -> CompressConfig {
  {
    enabled: true,
    min_len: 512,
    level: @zstd_core.HTTP_ZSTD_DEFAULT_LEVEL,
    window_log: @zstd_core.HTTP_ZSTD_BUF_WINDOW_LOG,
    stream_window_log: @zstd_core.HTTP_ZSTD_STREAM_WINDOW_LOG,
    req_decompress: true,
    stream_req_decompress: false,
    max_req_window_log: @zstd_core.HTTP_ZSTD_MAX_WINDOW_LOG,
    max_req_body_len: 16 * 1024 * 1024,
    max_req_layers: 2,
  }
}

///|
pub impl Default for CompressConfig with fn default() {
  CompressConfig::default()
}

///|
fn clamp_http_window_log(wlog : Int32) -> Int32 {
  if wlog < @zstd_core.MIN_WINDOW_LOG {
    @zstd_core.MIN_WINDOW_LOG
  } else if wlog > @zstd_core.HTTP_ZSTD_MAX_WINDOW_LOG {
    @zstd_core.HTTP_ZSTD_MAX_WINDOW_LOG
  } else {
    wlog
  }
}

///|
/// Clamps `level` strictly into `[-5, 19]`.
pub fn CompressConfig::effective_level(self : CompressConfig) -> Int32 {
  if self.level < -5 {
    -5
  } else if self.level > 19 {
    19
  } else {
    self.level
  }
}

///|
/// Clamps `window_log` strictly into `[10, 23]` (8 MiB Chrome / RFC 9659 hard cap).
pub fn CompressConfig::effective_window_log(self : CompressConfig) -> Int32 {
  clamp_http_window_log(self.window_log)
}

///|
/// Clamps `stream_window_log` strictly into `[10, 23]` (8 MiB Chrome / RFC 9659 hard cap).
pub fn CompressConfig::effective_stream_window_log(
  self : CompressConfig,
) -> Int32 {
  clamp_http_window_log(self.stream_window_log)
}

///|
/// Clamps `max_req_window_log` strictly into `[10, 23]` (8 MiB Chrome / RFC 9659 hard cap).
pub fn CompressConfig::effective_max_req_window_log(
  self : CompressConfig,
) -> Int32 {
  clamp_http_window_log(self.max_req_window_log)
}
