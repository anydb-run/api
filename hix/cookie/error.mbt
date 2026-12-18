///|
/// Invalid cookie configuration.
#derive(Eq, Debug)
pub(all) suberror CookieError {
  /// The domain is invalid or lacks a registrable part.
  BadDomain
  /// A cookie name is not an RFC 9110 token.
  BadName
}

///|
/// Return a human-readable message describing `CookieError`.
pub fn CookieError::message(self : CookieError) -> String {
  match self {
    BadDomain => "invalid cookie domain"
    BadName => "cookie name is not an RFC 9110 token"
  }
}

///|
pub impl Show for CookieError with fn output(self, logger) {
  logger.write_string(self.message())
}
