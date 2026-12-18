///|
/// Protocol-level error raised when decoding or converting RESP frames.
#derive(Eq, Debug)
pub(all) suberror RespError {
  RespError(String)
}

///|
/// Return the human-readable message for this `RespError`.
pub fn RespError::message(self : RespError) -> String {
  match self {
    RespError(msg) => msg
  }
}
