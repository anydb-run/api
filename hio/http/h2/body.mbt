///|
/// Each stream can hold at most its advertised initial receive window.
/// Connection credit is returned independently, so a slow upload cannot
/// prevent another stream from making progress.
fn Stream::new(writer : Writer, ended : Bool, replied : Bool) -> Stream {
  {
    body: Buffer(),
    ready: @exec.Cond(),
    window: writer.initial,
    receive_window: 65535,
    received: 0,
    ended,
    replied,
    reset: false,
  }
}

///|
async fn Stream::refund(self : Stream, writer : Writer, id : Int32) -> Unit {
  if !self.ended && !self.reset && self.receive_window <= 32767 {
    let consumed = 65535 - self.receive_window - self.body.length()
    if consumed > 0 {
      self.receive_window += consumed
      writer.frame(8, 0, id, word(consumed))
    }
  }
}

///|
async fn Stream::await_data(self : Stream) -> Unit {
  while self.body.length() == 0 && !self.ended && !self.reset {
    self.ready.wait()
  }
}

///|
async fn Stream::pull(
  self : Stream,
  writer : Writer,
  id : Int32,
  timeout : Int32,
) -> Bytes? {
  if self.body.length() == 0 && !self.ended && !self.reset {
    // The timeout task can start after DATA or END_STREAM has arrived.
    @mux.with_read_timeout(timeout, () => self.await_data())
  }
  if self.reset {
    raise @srv.HttpError::Closed
  }
  if self.body.length() == 0 {
    return None
  }
  let data = self.body.to_bytes()
  self.body.reset()
  self.refund(writer, id)
  Some(data)
}

///|
async fn Stream::receive(
  self : Stream,
  writer : Writer,
  id : Int32,
  flags : Int32,
  data : BytesView,
  limit : Int32,
) -> Unit {
  guard data.length() <= self.receive_window else { fail("stream window") }
  let chunk = payload(data, flags, false)
  self.ended = (flags & 1) != 0
  self.receive_window -= data.length()
  if chunk.length() > limit - self.received {
    self.reset = true
    self.ready.signal()
    writer.credit.broadcast()
    writer.frame(3, 0, id, word(8))
  } else {
    self.received += chunk.length()
    if !self.replied {
      self.body.write_bytesview(chunk)
      if self.ended || !chunk.is_empty() {
        self.ready.signal()
      }
    }
  }
  if self.replied || data.length() != chunk.length() {
    self.refund(writer, id)
  }
}
