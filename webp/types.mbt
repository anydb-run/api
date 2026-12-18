///|
/// Errors raised by WebP encoding, decoding, muxing, and demuxing operations.
#derive(Eq, Debug)
pub suberror WebpError {
  InvalidHeader
  InvalidBitstream
  InvalidDimensions
  UnsupportedFeature
  InvalidConfig
  TruncatedInput
}

///|
/// Returns a human-readable description for `WebpError`.
pub fn WebpError::message(self : WebpError) -> String {
  match self {
    InvalidHeader => "invalid WebP header"
    InvalidBitstream => "invalid WebP bitstream"
    InvalidDimensions => "invalid WebP dimensions"
    UnsupportedFeature => "unsupported WebP feature"
    InvalidConfig => "invalid WebP config"
    TruncatedInput => "truncated WebP input"
  }
}

///|
/// Input pixel layout for WebP frame encoding.
#derive(Eq, Debug)
pub(all) enum PixelLayout {
  Rgb8
  Rgba8
}

///|
/// Configuration for static and animated WebP frame encoding.
#derive(Eq, Debug)
pub struct EncodeConfig {
  quality : Int32
  effort : Int32
  lossless : Bool
}

///|
/// Creates a lossy VP8 encoding configuration.
///
/// `quality` must be in `0..=100` (default `75`) and `effort` in `0..=6` (default `1`).
pub fn EncodeConfig::lossy(
  quality~ : Int32 = 75,
  effort~ : Int32 = 1,
) -> EncodeConfig {
  { quality, effort, lossless: false, }
}

///|
/// Creates a lossless VP8L encoding configuration.
///
/// `effort` must be in `0..=6` (default `1`).
pub fn EncodeConfig::lossless(effort~ : Int32 = 1) -> EncodeConfig {
  { quality: 100, effort, lossless: true, }
}

///|
/// Creates the default lossy WebP encoding configuration (`quality = 75`, `effort = 1`).
pub fn EncodeConfig::default() -> EncodeConfig {
  EncodeConfig::lossy()
}

///|
/// Implements `Default` for `EncodeConfig`.
pub impl Default for EncodeConfig with fn default() -> EncodeConfig {
  EncodeConfig::default()
}

///|
/// Validates an `EncodeConfig`, raising `InvalidConfig` if parameters are out of range.
fn EncodeConfig::validate(self : EncodeConfig) -> Unit raise WebpError {
  if self.quality < 0 ||
    self.quality > 100 ||
    self.effort < 0 ||
    self.effort > 6 {
    raise InvalidConfig
  }
}

///|
/// Decoded static WebP image with tightly packed RGB8 or RGBA8 pixels.
#derive(Eq, Debug)
pub struct DecodedImage {
  width : Int32
  height : Int32
  has_alpha : Bool
  pixels : Bytes
}

///|
/// Metadata and raw payload slice for one frame inside a WebP container.
#derive(Eq, Debug)
pub struct AnimFrameInfo {
  x : Int32
  y : Int32
  width : Int32
  height : Int32
  duration_ms : Int32
  blend : Bool
  dispose_bg : Bool
  bitstream : BytesView
}

///|
/// Decoded animation frame with display duration and tightly packed pixels.
#derive(Eq, Debug)
pub struct DecodedFrame {
  duration_ms : Int32
  pixels : Bytes
}

///|
#inline
fn clamp_int(v : Int32, lo : Int32, hi : Int32) -> Int32 {
  if v < lo {
    lo
  } else if v > hi {
    hi
  } else {
    v
  }
}
