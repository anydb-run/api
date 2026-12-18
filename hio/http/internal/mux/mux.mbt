///|
fn forbidden(k : String) -> Bool {
  k
  is ("connection"
  | "keep-alive"
  | "proxy-connection"
  | "transfer-encoding"
  | "upgrade")
}

///|
priv struct Sink {
  q : Bool
  head : Bool
  send : async (Bool, BytesView, Bool) -> Unit
  mut started : Bool
  mut closed : Bool
  mut skip : Bool
}

///|
async fn Sink::emit(
  self : Sink,
  header : Bool,
  data : BytesView,
  last : Bool,
) -> Unit raise @srv.HttpError {
  guard !self.closed else { raise Closed }
  (self.send)(header, data, last) catch {
    _ => {
      self.closed = true
      raise Closed
    }
  }
  self.closed = last
}

///|
impl @srv.RespSink for Sink with fn send_head(self, status, headers) {
  guard !self.started && status >= 200 && status <= 599 else {
    raise IoError("invalid response head")
  }
  self.started = true
  self.skip = self.head || @base.is_bodyless_status(status)
  self.emit(true, encode(status, headers, self.q), false)
}

///|
impl @srv.RespSink for Sink with fn write_chunk(self, chunk) {
  guard self.started && !self.closed else { raise Closed }
  if !self.skip && !chunk.is_empty() {
    self.emit(false, chunk, false)
  }
  true
}

///|
impl @srv.RespSink for Sink with fn finish(self) {
  if !self.started {
    @srv.RespSink::send_head(self, 204, @base.Headers())
  }
  if !self.closed {
    self.emit(false, b"", true)
  }
}

///|
impl @srv.RespSink for Sink with fn is_closed(self) {
  self.closed
}

///|
/// Reject proxy-marked requests as soon as the header block is complete.
/// Only the Ok branch can be handed to the service or buffer a body.
pub fn read_head(
  fields : Array[(String, String)],
  peer : String,
  env : (String) -> String?,
  h3~ : Bool,
) -> Result[@srv.Request, Bytes] raise {
  let req = request(fields, peer, env)
  if req.headers.is_early_data() {
    let headers = @base.Headers()
    headers.set("Content-Length", "0")
    Err(encode(@base.STATUS_TOO_EARLY, headers, h3))
  } else {
    Ok(req)
  }
}

///|
pub async fn dispatch(
  service : &@srv.Service,
  req : @srv.Request,
  budget : BodyBudget,
  pull~ : async () -> Bytes?,
  empty~ : Bool = false,
  h3~ : Bool,
  send~ : async (Bool, BytesView, Bool) -> Unit,
) -> Unit {
  let sink = Sink::{
    q: h3,
    head: req.meth is Head,
    send,
    started: false,
    closed: false,
    skip: false,
  }
  let expected = match req.headers.get("content-length") {
    Some(v) => @base.parse_dec_nonneg(v)
    None => None
  }
  if expected is Some(n) {
    if n > budget.limit {
      @srv.send_empty(sink, 413)
      return
    }
    if empty && n != 0 {
      @srv.send_empty(sink, 400)
      return
    }
  }
  let body = Input::{
    budget,
    expected,
    pull,
    received: 0,
    held: 0,
    ended: empty,
  }
  defer {
    body.ended = true
    budget.used -= body.held
  }
  service.handle(req.with_body(body), sink) catch {
    err => {
      if sink.started {
        raise err
      }
      let status = match err {
        @srv.HttpError::BodyTooLarge(_) => 413
        @srv.HttpError::BadRequest(_) => 400
        @srv.HttpError::ReadTimeout => 408
        @srv.HttpError::Closed => return
        _ => 500
      }
      @srv.send_empty(sink, status)
    }
  }
  @srv.RespSink::finish(sink)
}

///|
/// Per-connection bounds shared by the multiplexed protocols.
pub(all) struct Limits {
  max_head_len : Int32
  max_header_cnt : Int32
  max_body_len : Int32
  head_timeout_ms : Int32
  read_timeout_ms : Int32
  write_timeout_ms : Int32
}

///|
/// Only arm a timer after a write stalls. A shared connection notification
/// need not unblock this stream, so keep the deadline until actual progress
/// or a terminal error. Retry before sleeping in case a wake was coalesced.
pub async fn wait_write(
  ms : Int32,
  wake : @exec.Cond,
  retry : () -> Int32,
) -> Int32 {
  async fn wait() -> Int32 {
    for ;; {
      let n = retry()
      if n != 0 {
        return n
      }
      wake.wait()
    }
  }
  if ms > 0 {
    @exec.with_timeout(ms, wait)
  } else {
    wait()
  }
}

///|
/// Zero disables the configured timeout for both headers and body reads.
pub async fn[T] with_read_timeout(ms : Int32, read : async () -> T) -> T {
  if ms > 0 {
    @exec.with_timeout(ms, read)
  } else {
    read()
  }
}
