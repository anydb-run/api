///|
/// Zstandard compression parameters.
#derive(Eq, Debug)
pub(all) struct ZstdConfig {
  level : Int32
  window_log : Int32
  checksum : Bool
  content_size_flag : Bool
}

///|
/// Default Zstandard compression configuration (level 3, 1 MiB window, FCS enabled).
pub fn ZstdConfig::default() -> ZstdConfig {
  {
    level: HTTP_ZSTD_DEFAULT_LEVEL,
    window_log: HTTP_ZSTD_BUF_WINDOW_LOG,
    checksum: false,
    content_size_flag: true,
  }
}

///|
/// Chrome/RFC 9659-safe one-shot HTTP response configuration (`window_log <= 20`).
pub fn ZstdConfig::http_buffered(
  level~ : Int32 = HTTP_ZSTD_DEFAULT_LEVEL,
) -> ZstdConfig {
  {
    level,
    window_log: HTTP_ZSTD_BUF_WINDOW_LOG,
    checksum: false,
    content_size_flag: true,
  }
}

///|
/// Chrome/RFC 9659-safe streaming HTTP response configuration (`window_log = 16`).
pub fn ZstdConfig::http_streaming(
  level~ : Int32 = HTTP_ZSTD_DEFAULT_LEVEL,
) -> ZstdConfig {
  {
    level,
    window_log: HTTP_ZSTD_STREAM_WINDOW_LOG,
    checksum: false,
    content_size_flag: false,
  }
}

///|
/// Validates configuration bounds, enforcing `window_log <= max_window_log`.
pub fn ZstdConfig::validate(
  self : ZstdConfig,
  max_window_log~ : Int32 = MAX_WINDOW_LOG,
) -> Unit raise ZstdError {
  if self.level < -5 || self.level > 19 {
    raise InvalidConfig("level must be in -5..=19, got \{self.level}")
  }
  if max_window_log < MIN_WINDOW_LOG || max_window_log > MAX_WINDOW_LOG {
    raise InvalidConfig(
      "max_window_log must be in \{MIN_WINDOW_LOG}..=\{MAX_WINDOW_LOG}",
    )
  }
  if self.window_log < MIN_WINDOW_LOG || self.window_log > MAX_WINDOW_LOG {
    raise InvalidConfig(
      "window_log must be in \{MIN_WINDOW_LOG}..=\{MAX_WINDOW_LOG}, got \{self.window_log}",
    )
  }
  if self.window_log > max_window_log {
    raise WindowTooLarge(1L << self.window_log)
  }
}
