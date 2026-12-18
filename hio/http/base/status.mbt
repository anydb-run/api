///|
/// HTTP 200 OK.
pub const STATUS_OK : Int32 = 200

///|
/// HTTP 204 No Content.
pub const STATUS_NO_CONTENT : Int32 = 204

///|
/// HTTP 400 Bad Request.
pub const STATUS_BAD_REQUEST : Int32 = 400

///|
/// HTTP 401 Unauthorized.
pub const STATUS_UNAUTHORIZED : Int32 = 401

///|
/// HTTP 403 Forbidden.
pub const STATUS_FORBIDDEN : Int32 = 403

///|
/// HTTP 404 Not Found.
pub const STATUS_NOT_FOUND : Int32 = 404

///|
/// HTTP 405 Method Not Allowed.
pub const STATUS_METHOD_NOT_ALLOWED : Int32 = 405

///|
/// HTTP 408 Request Timeout.
pub const STATUS_REQUEST_TIMEOUT : Int32 = 408

///|
/// HTTP 413 Content Too Large.
pub const STATUS_PAYLOAD_TOO_LARGE : Int32 = 413

///|
/// HTTP 425 Too Early (RFC 8470).
pub const STATUS_TOO_EARLY : Int32 = 425

///|
/// HTTP 429 Too Many Requests.
pub const STATUS_TOO_MANY_REQUESTS : Int32 = 429

///|
/// HTTP 500 Internal Server Error.
pub const STATUS_INTERNAL_ERROR : Int32 = 500

///|
/// HTTP 503 Service Unavailable.
pub const STATUS_SERVICE_UNAVAILABLE : Int32 = 503

///|
/// Return the standard HTTP reason phrase for a status code.
pub fn status_reason(status : Int32) -> String {
  match status {
    200 => "OK"
    201 => "Created"
    204 => "No Content"
    301 => "Moved Permanently"
    302 => "Found"
    304 => "Not Modified"
    400 => "Bad Request"
    401 => "Unauthorized"
    403 => "Forbidden"
    404 => "Not Found"
    405 => "Method Not Allowed"
    408 => "Request Timeout"
    413 => "Content Too Large"
    425 => "Too Early"
    429 => "Too Many Requests"
    500 => "Internal Server Error"
    502 => "Bad Gateway"
    503 => "Service Unavailable"
    504 => "Gateway Timeout"
    _ => ""
  }
}

///|
/// Return the pre-encoded HTTP/1.1 status line including trailing `\r\n` for common statuses.
pub fn status_line_bytes(status : Int32) -> Bytes? {
  match status {
    200 => Some(b"HTTP/1.1 200 OK\r\n")
    201 => Some(b"HTTP/1.1 201 Created\r\n")
    204 => Some(b"HTTP/1.1 204 No Content\r\n")
    301 => Some(b"HTTP/1.1 301 Moved Permanently\r\n")
    302 => Some(b"HTTP/1.1 302 Found\r\n")
    304 => Some(b"HTTP/1.1 304 Not Modified\r\n")
    400 => Some(b"HTTP/1.1 400 Bad Request\r\n")
    401 => Some(b"HTTP/1.1 401 Unauthorized\r\n")
    403 => Some(b"HTTP/1.1 403 Forbidden\r\n")
    404 => Some(b"HTTP/1.1 404 Not Found\r\n")
    405 => Some(b"HTTP/1.1 405 Method Not Allowed\r\n")
    408 => Some(b"HTTP/1.1 408 Request Timeout\r\n")
    413 => Some(b"HTTP/1.1 413 Content Too Large\r\n")
    425 => Some(b"HTTP/1.1 425 Too Early\r\n")
    429 => Some(b"HTTP/1.1 429 Too Many Requests\r\n")
    500 => Some(b"HTTP/1.1 500 Internal Server Error\r\n")
    502 => Some(b"HTTP/1.1 502 Bad Gateway\r\n")
    503 => Some(b"HTTP/1.1 503 Service Unavailable\r\n")
    504 => Some(b"HTTP/1.1 504 Gateway Timeout\r\n")
    _ => None
  }
}

///|
/// Return `true` when RFC 9112 forbids a message body for `status` (`1xx`, `204`, `205`, `304`).
#inline
pub fn is_bodyless_status(status : Int32) -> Bool {
  (status >= 100 && status < 200) ||
  status == 204 ||
  status == 205 ||
  status == 304
}
