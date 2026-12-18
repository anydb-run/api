///|
/// Errors raised by Zstandard configuration, framing, compression, or decompression.
#derive(Eq, Debug)
pub(all) suberror ZstdError {
  InvalidConfig(String)
  DstTooSmall
  CorruptData(String)
  WindowTooLarge(Int64)
  OutputTooLarge(Int64)
  ChecksumMismatch
  UnsupportedFeature(String)
  InternalError(String)
}

///|
/// Formats a human-readable error message for `ZstdError`.
pub fn ZstdError::message(self : ZstdError) -> String {
  match self {
    InvalidConfig(msg) => "invalid zstd config: \{msg}"
    DstTooSmall => "zstd destination buffer too small"
    CorruptData(msg) => "corrupt zstd data: \{msg}"
    WindowTooLarge(bytes) => "zstd window size \{bytes} exceeds allowed limit"
    OutputTooLarge(bytes) => "zstd output size \{bytes} exceeds allowed limit"
    ChecksumMismatch => "zstd content checksum mismatch"
    UnsupportedFeature(msg) => "unsupported zstd feature: \{msg}"
    InternalError(msg) => "zstd internal error: \{msg}"
  }
}

///|
pub impl Show for ZstdError with fn output(self, logger) {
  logger.write_string(self.message())
}
