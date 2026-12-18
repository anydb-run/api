///|
/// Status error raised by extractors or RPC helpers, mapped directly to a wire `State` frame.
#derive(Eq, Debug)
pub(all) suberror StatusError {
  Status(@wire.State, Bytes)
}

///|
/// Construct a `StatusError` with an empty payload.
pub fn StatusError::from_state(state : @wire.State) -> StatusError {
  Status(state, b"")
}

///|
/// Construct a `StatusError` with an `icode`-encoded payload.
pub fn[T : @icode.Encode] StatusError::with_payload(
  state : @wire.State,
  val : T,
) -> StatusError {
  Status(state, @icode.encode(val))
}

///|
/// Returns a human-readable description for `StatusError`.
pub fn StatusError::message(self : StatusError) -> String {
  match self {
    Status(st, _) => Show::to_string(st)
  }
}

///|
pub impl Show for StatusError with fn output(self, logger) {
  logger.write_string(self.message())
}
