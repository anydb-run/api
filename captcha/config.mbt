// Configuration and constants for CAPTCHA generation and verification

///|
/// Default challenge seed lifetime in seconds.
pub const DEFAULT_TTL_S : Int32 = 600

///|
/// Maximum number of rounds allowed in one challenge.
pub const MAX_ROUND : Int32 = 8

///|
/// Configuration for CAPTCHA canvas dimensions, WebP quality, seed TTL, rounds, and hitbox padding.
#derive(Eq, Debug)
pub(all) struct Config {
  width : Int32
  height : Int32
  quality : Int32
  ttl_s : Int32
  round_count : Int32
  hit_pad : Int32
}

///|
/// Returns the default CAPTCHA configuration (`318×318`, quality `35`, `600s` TTL, `1` round, `hit_pad = 2`).
pub fn Config::default() -> Config {
  {
    width: 318,
    height: 318,
    quality: 35,
    ttl_s: DEFAULT_TTL_S,
    round_count: 1,
    hit_pad: 2,
  }
}

///|
/// Implements `Default` for `Config`.
pub impl Default for Config with fn default() -> Config {
  Config::default()
}

///|
/// Validates configuration bounds, raising `InvalidConfig` if any field is out of range.
fn Config::validate(self : Config) -> Unit raise CaptchaError {
  if self.width < 240 ||
    self.width > 800 ||
    self.height < 240 ||
    self.height > 800 ||
    self.quality < 25 ||
    self.quality > 100 ||
    self.ttl_s < 1 ||
    self.ttl_s > 86400 ||
    self.round_count < 1 ||
    self.round_count > MAX_ROUND ||
    self.hit_pad < 0 ||
    self.hit_pad > 32 {
    raise InvalidConfig
  }
}

///|
/// Uniform scale factor normalized to a 320px baseline canvas.
#inline
fn Config::scale(self : Config) -> Float {
  let m = if self.width < self.height { self.width } else { self.height }
  Float::from_int(m) / 320.0F
}
