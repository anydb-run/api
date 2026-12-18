///|
/// Default maximum request head size in bytes (16 KiB).
pub const DEFAULT_MAX_HEAD_LEN : Int32 = 16384

///|
/// Default maximum number of HTTP header fields per request.
pub const DEFAULT_MAX_HEADER_CNT : Int32 = 100

///|
/// Default maximum request body size in bytes (16 MiB).
pub const DEFAULT_MAX_BODY_LEN : Int32 = 16 * 1024 * 1024

///|
/// Default budget in milliseconds for receiving one complete request head.
pub const DEFAULT_HEAD_TIMEOUT_MS : Int32 = 10000

///|
/// Default per-read idle timeout in milliseconds (`0` disables idle timeout).
pub const DEFAULT_READ_TIMEOUT_MS : Int32 = 30000

///|
/// Tuning parameters for the HTTP/1.1 connection loop.
#derive(Eq, @debug.Debug)
pub(all) struct H1Config {
  max_head_len : Int32
  max_header_cnt : Int32
  max_body_len : Int32
  keep_alive : Bool
  head_timeout_ms : Int32
  read_timeout_ms : Int32
  emit_date : Bool
}

///|
/// Return default `H1Config`.
pub fn H1Config::default() -> H1Config {
  {
    max_head_len: DEFAULT_MAX_HEAD_LEN,
    max_header_cnt: DEFAULT_MAX_HEADER_CNT,
    max_body_len: DEFAULT_MAX_BODY_LEN,
    keep_alive: true,
    head_timeout_ms: DEFAULT_HEAD_TIMEOUT_MS,
    read_timeout_ms: DEFAULT_READ_TIMEOUT_MS,
    emit_date: false,
  }
}

///|
/// Implements `Default` for `H1Config`.
pub impl Default for H1Config with fn default() -> H1Config {
  H1Config::default()
}
