///|
/// Platform-neutral I/O error classification.
#derive(Eq, Debug)
pub(all) enum ErrorKind {
  TimedOut
  Interrupted
  WouldBlock
  NotFound
  PermissionDenied
  ConnectionRefused
  ConnectionReset
  ConnectionAborted
  BrokenPipe
  AddrInUse
  AddrNotAvailable
  InvalidInput
  Unsupported
  UnexpectedEof
  Other
}

///|
/// Structured OS/driver I/O error carrying a platform-neutral `ErrorKind`,
/// raw OS/driver errno/status `code`, and diagnostic `msg`.
#derive(Eq, Debug)
pub(all) suberror IoError {
  IoError(kind~ : ErrorKind, code~ : Int32, msg~ : String)
}

///|
/// Returns the diagnostic message for `self`.
pub fn IoError::message(self : IoError) -> String {
  match self {
    IoError(msg~, ..) => msg
  }
}

///|
/// Returns the platform-neutral `ErrorKind` for `self`.
pub fn IoError::kind(self : IoError) -> ErrorKind {
  match self {
    IoError(kind~, ..) => kind
  }
}

///|
/// Returns the raw OS or driver status code for `self`.
pub fn IoError::code(self : IoError) -> Int32 {
  match self {
    IoError(code~, ..) => code
  }
}

///|
/// Network and transport error compatible with legacy `@net/types.NetError`.
#derive(Eq, Debug)
pub(all) suberror NetError {
  ConnectFailed(String)
  IoError(String)
  TlsError(String)
  Closed
  InvalidAddress(String)
}

///|
/// Returns a human-readable message describing `self`.
pub fn NetError::message(self : NetError) -> String {
  match self {
    ConnectFailed(msg) | IoError(msg) | TlsError(msg) | InvalidAddress(msg) =>
      msg
    Closed => "connection closed"
  }
}
