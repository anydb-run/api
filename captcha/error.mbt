// Error types for CAPTCHA generation, layout, and click verification

///|
/// Errors returned by CAPTCHA configuration, generation, storage, and verification.
#derive(Eq, Debug)
pub(all) suberror CaptchaError {
  InvalidConfig
  InvalidRound
  InvalidLength
  VerifyFail
  Expired
  WebpEncode
  StoreError(String)
}

///|
/// Returns a human-readable description for `CaptchaError`.
pub fn CaptchaError::message(self : CaptchaError) -> String {
  match self {
    InvalidConfig => "invalid captcha config"
    InvalidRound => "invalid captcha round"
    InvalidLength => "invalid captcha salt or seed length"
    VerifyFail => "captcha verification failed"
    Expired => "captcha challenge expired"
    WebpEncode => "captcha WebP encoding failed"
    StoreError(msg) => msg
  }
}
