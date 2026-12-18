///|
/// Per-call status code carried inside one RPC response frame.
/// The numeric values are part of the wire protocol compatible with Rust `hix`.
#derive(Eq, Debug)
pub(all) enum State {
  Ok
  StreamItem
  StreamEnd
  Err
  Captcha
  NeedSignin
  NoPermission
  RateLimit
  Timeout
  MissFunc
  ArgsInvalid
  BatchLimit
  Internal
  MiddlewareErr
}

///|
/// Decode a wire status byte into a `State`, returning `None` for unknown codes.
#inline
pub fn State::from_byte(raw : Byte) -> State? {
  match raw {
    b'\x00' => Some(Ok)
    b'\x01' => Some(StreamItem)
    b'\x02' => Some(StreamEnd)
    b'\x03' => Some(Err)
    b'\x0a' => Some(Captcha)
    b'\x0b' => Some(NeedSignin)
    b'\x0c' => Some(NoPermission)
    b'\x0d' => Some(RateLimit)
    b'\x0e' => Some(Timeout)
    b'\x64' => Some(MissFunc)
    b'\x65' => Some(ArgsInvalid)
    b'\x66' => Some(BatchLimit)
    b'\x67' => Some(Internal)
    b'\x68' => Some(MiddlewareErr)
    _ => None
  }
}

///|
/// Return the wire status byte for this `State`.
#inline
pub fn State::to_byte(self : State) -> Byte {
  match self {
    Ok => b'\x00'
    StreamItem => b'\x01'
    StreamEnd => b'\x02'
    Err => b'\x03'
    Captcha => b'\x0a'
    NeedSignin => b'\x0b'
    NoPermission => b'\x0c'
    RateLimit => b'\x0d'
    Timeout => b'\x0e'
    MissFunc => b'\x64'
    ArgsInvalid => b'\x65'
    BatchLimit => b'\x66'
    Internal => b'\x67'
    MiddlewareErr => b'\x68'
  }
}

///|
/// Return whether this status terminates its RPC call.
/// Only `StreamItem` allows subsequent frames for the same `call_id`.
#inline
pub fn State::is_terminal(self : State) -> Bool {
  !(self is StreamItem)
}

///|
pub impl Show for State with fn output(self, logger) {
  let name = match self {
    Ok => "ok"
    StreamItem => "stream item"
    StreamEnd => "stream end"
    Err => "business error"
    Captcha => "captcha"
    NeedSignin => "need signin"
    NoPermission => "no permission"
    RateLimit => "rate limit"
    Timeout => "timeout"
    MissFunc => "miss func"
    ArgsInvalid => "args invalid"
    BatchLimit => "batch limit"
    Internal => "internal"
    MiddlewareErr => "middleware error"
  }
  logger.write_string(name)
}
