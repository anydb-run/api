///|
/// Middleware enforcing a maximum request body byte limit (`413 Content Too Large`).
pub struct BodyLimit {
  priv max_bytes : Int32
}

///|
/// Create a `BodyLimit` middleware rejecting bodies larger than `max_bytes`.
pub fn BodyLimit::BodyLimit(max_bytes : Int32) -> BodyLimit {
  { max_bytes, }
}

///|
priv struct LimitedBody {
  inner : &@srv.BodyReader
  max_bytes : Int32
  mut seen : Int32
}

///|
impl @srv.BodyReader for LimitedBody with fn read_chunk(self) {
  match self.inner.read_chunk() {
    Some(chunk) => {
      let n = chunk.length()
      if n > self.max_bytes - self.seen {
        raise @srv.HttpError::BodyTooLarge(self.max_bytes)
      }
      self.seen += n
      Some(chunk)
    }
    None => None
  }
}

///|
impl @srv.BodyReader for LimitedBody with fn read_all(self, max_len~) {
  let rem = self.max_bytes - self.seen
  let eff = if max_len < rem { max_len } else { rem }
  let res = self.inner.read_all(max_len=eff)
  if res.length() > rem {
    raise @srv.HttpError::BodyTooLarge(self.max_bytes)
  }
  self.seen += res.length()
  res
}

///|
pub impl @srv.Layer for BodyLimit with fn wrap(self, next) {
  @srv.FnService((req, sink) => {
    if req.headers.get("content-length") is Some(cl) {
      if @base.parse_dec_nonneg(cl) is Some(len) && len > self.max_bytes {
        @srv.send_empty(sink, @base.STATUS_PAYLOAD_TOO_LARGE) catch {
          _ => ()
        }
        return
      }
    }
    let limited : LimitedBody = {
      inner: req.body,
      max_bytes: self.max_bytes,
      seen: 0,
    }
    let head_sent : Ref[Bool] = { val: false, }
    let tracked = @srv.HeadHookSink(sink, (_, _) => head_sent.val = true)
    next.handle(req.with_body(limited), tracked) catch {
      @srv.HttpError::BodyTooLarge(limit) =>
        if !head_sent.val {
          @srv.send_empty(sink, @base.STATUS_PAYLOAD_TOO_LARGE) catch {
            _ => ()
          }
        } else {
          raise @srv.HttpError::BodyTooLarge(limit)
        }
      err => raise err
    }
  })
}

///|
pub extend BodyLimit with @srv.Layer::{wrap}
