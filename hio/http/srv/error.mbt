///|
/// Errors raised by HTTP body readers or response sinks.
#derive(Eq, Debug)
pub(all) suberror HttpError {
  BodyTooLarge(Int32)
  BadRequest(String)
  IoError(String)
  Closed
  HeadTimeout
  ReadTimeout
}

///|
/// Return a human-readable diagnostic message for this `HttpError`.
pub fn HttpError::message(self : HttpError) -> String {
  match self {
    BodyTooLarge(limit) => "request body exceeded limit: \{limit}"
    BadRequest(msg) => "bad request: " + msg
    IoError(msg) => "http io error: " + msg
    Closed => "connection closed"
    HeadTimeout => "request head timeout"
    ReadTimeout => "request read timeout"
  }
}

///|
pub impl Show for HttpError with fn output(self, logger) {
  logger.write_string(self.message())
}
