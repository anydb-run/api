// High-performance BLAKE3 hash & 1 MiB Merkle subtree library (`b3_tree`-compatible)

///|
/// Standard BLAKE3 digest length in bytes (`32`).
pub const OUT_LEN : Int32 = 32

///|
/// Standard BLAKE3 secret key length in bytes (`32`).
pub const KEY_LEN : Int32 = 32

///|
/// Internal BLAKE3 leaf chunk size in bytes (`1024`).
pub const CHUNK_LEN : Int32 = 1024

///|
/// Default and minimum user-level block size for subtree splitting (`1 MiB = 1048576` bytes).
pub const MIN_SIZE : Int32 = 1048576

///|
let empty_digest : Bytes = b"\xaf\x13\x49\xb9\xf5\xf9\xa1\xa6\xa0\x40\x4d\xea\x36\xdc\xc9\x49\x9b\xcb\x25\xc9\xad\xc1\x12\xb7\xcc\x9a\x93\xca\xe4\x1f\x32\x62"

///|
/// Errors raised by BLAKE3 block validation, keyed hashing, or merging APIs.
#derive(Eq, Debug)
pub suberror Blake3Error {
  InvalidBlockSize
  InvalidOffset
  InvalidLength
}

///|
/// Returns a human-readable description for `Blake3Error`.
pub fn Blake3Error::message(self : Blake3Error) -> String {
  match self {
    InvalidBlockSize => "invalid block size"
    InvalidOffset => "invalid offset"
    InvalidLength => "invalid length"
  }
}

///|
/// Returns the standard 32-byte BLAKE3 digest of an empty input.
pub fn empty_hash() -> Bytes {
  empty_digest
}

///|
fn check_block_size(block_size : Int32) -> Unit raise Blake3Error {
  if block_size < MIN_SIZE || block_size % MIN_SIZE != 0 {
    raise InvalidBlockSize
  }
  let m = block_size / MIN_SIZE
  if (m & (m - 1)) != 0 {
    raise InvalidBlockSize
  }
}

///|
fn encode_utf8(s : StringView) -> Bytes {
  let out = @buf.ByteBuf(capacity=s.length())
  out.write_string_utf8(s)
  out.to_bytes()
}
