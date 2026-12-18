///|
/// Protocol-level framing or message parsing error.
#derive(Eq, Debug)
pub(all) suberror ProtoError {
  ProtoError(String)
}

///|
/// Return the human-readable error message.
pub fn ProtoError::message(self : ProtoError) -> String {
  match self {
    ProtoError(msg) => msg
  }
}

///|
/// Error raised when converting a decoded `Value` to a typed MoonBit value fails.
#derive(Eq, Debug)
pub(all) suberror DecodeError {
  DecodeError(String)
}

///|
/// Return the human-readable decode error message.
pub fn DecodeError::message(self : DecodeError) -> String {
  match self {
    DecodeError(msg) => msg
  }
}

///|
/// Structured PostgreSQL `ErrorResponse` / `NoticeResponse` payload fields.
#derive(Eq, Debug)
pub struct ServerError {
  severity : String
  code : String
  message : String
  detail : String?
  hint : String?
  position : String?
  schema : String?
  table : String?
  column : String?
  constraint : String?
  data_type : String?
}

///|
pub impl Show for ServerError with fn output(self, logger) {
  logger.write_string(self.message)
  if self.code != "" {
    logger.write_string(" (\{self.code})")
  }
}
