///|
/// Protocol-agnostic classification of runtime, network and coalescing errors,
/// shared by the `pg` and `vk` error mappers.
#derive(Eq, Debug)
pub(all) enum ErrKind {
  /// Connection was closed locally or by the peer.
  Closed
  /// A deadline elapsed.
  Timeout
  /// Connection-level failure (dial, I/O, TLS, address).
  Transport(String)
  /// Not a transport/runtime error; the caller should map it itself.
  Other
}

///|
/// Classify `err` raised by `@exec`, `@net` or `@singleflight`.
pub fn classify_error(err : Error) -> ErrKind {
  match err {
    @exec.TimeoutError => Timeout
    @net.NetError::Closed | @singleflight.FlightCancelled => Closed
    @net.NetError::ConnectFailed(m)
    | @net.NetError::IoError(m)
    | @net.NetError::TlsError(m)
    | @net.NetError::InvalidAddress(m) => Transport(m)
    _ => Other
  }
}
