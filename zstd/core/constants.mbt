///|
/// RFC 8878 Zstandard frame magic number (little-endian `0xFD2FB528`).
pub const ZSTD_MAGIC : UInt32 = 0xFD2FB528U

///|
/// Minimum allowed Zstandard window log (`1 KiB`).
pub const MIN_WINDOW_LOG : Int32 = 10

///|
/// Maximum general-purpose Zstandard window log (`128 MiB`).
pub const MAX_WINDOW_LOG : Int32 = 27

///|
/// Chrome 123+ / Firefox 126+ / RFC 9659 HTTP Content-Encoding hard cap (`8 MiB`).
pub const HTTP_ZSTD_MAX_WINDOW_LOG : Int32 = 23

///|
/// Chrome / RFC 9659 maximum allowed HTTP window size in bytes (`8 MiB`).
pub const HTTP_ZSTD_MAX_WINDOW_BYTES : Int32 = 8 * 1024 * 1024

///|
/// Default buffered HTTP response window log (`1 MiB`).
pub const HTTP_ZSTD_BUF_WINDOW_LOG : Int32 = 20

///|
/// Default streaming HTTP response window log (`64 KiB`).
pub const HTTP_ZSTD_STREAM_WINDOW_LOG : Int32 = 16

///|
/// Default HTTP Zstandard compression level (`3`).
pub const HTTP_ZSTD_DEFAULT_LEVEL : Int32 = 3

///|
/// Maximum Zstandard uncompressed block size (`128 KiB`).
pub const MAX_BLOCK_SIZE : Int32 = 128 * 1024

///|
/// Maximum skippable frame magic range (`0x184D2A50..=0x184D2A5F`).
pub const ZSTD_MAGIC_SKIPPABLE_START : UInt32 = 0x184D2A50U

///|
/// Mask for detecting a skippable frame magic number.
pub const ZSTD_MAGIC_SKIPPABLE_MASK : UInt32 = 0xFFFFFFF0U

///|
/// Upper bound on compressed output size for one-shot input of `src_len` bytes.
pub fn compress_bound(src_len : Int32) -> Int32 {
  if src_len < 0 {
    return 0
  }
  let n = src_len.to_int64()
  let extra = if n < 131072L { (131072L - n) >> 11 } else { 0L }
  let bound = n + (n >> 8) + extra + 64L
  if bound > 0x7FFF_FFFFL {
    0x7FFF_FFFF
  } else {
    bound.to_int()
  }
}
