///|
/// Cryptographic primitives for PostgreSQL & Valkey authentication and helpers.

///|
/// Errors raised by encoding/decoding helpers in `crypto`.
#derive(Eq, Debug)
pub suberror CryptoError {
  InvalidBase64(String)
  InvalidHex(String)
}

///|
/// Return the human-readable description for `CryptoError`.
pub fn CryptoError::message(self : CryptoError) -> String {
  match self {
    InvalidBase64(msg) | InvalidHex(msg) => msg
  }
}
