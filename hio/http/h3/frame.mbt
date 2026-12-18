///|
priv struct Reader {
  stream : @quic.Handle
  wake : @exec.Cond
  buf : FixedArray[Byte]
  mut pos : Int32
  mut end : Int32
}

///|
async fn Reader::ready(self : Reader) -> Bool {
  if self.pos < self.end {
    return true
  }
  self.pos = 0
  self.end = 0
  for ;; {
    let n = self.stream.read(self.buf)
    if n == -2 {
      return false
    }
    guard n >= 0 else { fail("QUIC stream read") }
    if n > 0 {
      self.end = n
      return true
    }
    self.wake.wait()
  }
}

///|
async fn Reader::byte(self : Reader) -> Int32 {
  guard self.ready() else { fail("truncated HTTP/3 frame") }
  let b = self.buf[self.pos]
  self.pos += 1
  b.to_int()
}

///|
async fn Reader::integer(self : Reader) -> Int64 {
  let first = self.byte()
  let mut value = (first & 63).to_int64()
  for _ in 1..<(1 << (first >> 6)) {
    value = (value << 8) | self.byte().to_int64()
  }
  value
}

///|
async fn Reader::take(self : Reader, n : Int32, out : Buffer?) -> Unit {
  let mut left = n
  while left > 0 {
    guard self.ready() else { fail("truncated HTTP/3 payload") }
    let count = left.min(self.end - self.pos)
    if out is Some(b) {
      b.write_bytesview(
        self.buf.unsafe_reinterpret_as_bytes()[self.pos:self.pos + count],
      )
    }
    self.pos += count
    left -= count
  }
}

///|
fn frame(scratch : @mux.FrameBuf, header : Bool, data : BytesView) -> BytesView {
  let n = data.length()
  let prefix = if n < 64 { 2 } else if n < 16384 { 3 } else { 5 }
  let b = scratch.reserve(prefix + n)
  b[0] = if header { b'\x01' } else { b'\x00' }
  if prefix == 2 {
    b[1] = n.to_byte()
  } else if prefix == 3 {
    b.unsafe_write_uint16_be(1, (n | 0x4000).to_uint16())
  } else {
    b.unsafe_write_uint32_be(1, n.reinterpret_as_uint() | 0x80000000U)
  }
  b.blit_from_bytesview(prefix, data)
  b.unsafe_reinterpret_as_bytes()[:prefix + n]
}

///|
priv struct Budget {
  body : @mux.BodyBudget
  mut active : Int32
  mut uni : Int32
  mut critical : Int32
}

///|
/// Hold only the unconsumed length of a DATA frame. Application reads
/// drive QUIC credit and do not wait for the entire frame to arrive.
priv struct Incoming {
  reader : Reader
  mut remaining : Int32
  mut ignored : Int32
  mut frames : Int32
  mut available : Int32
}

///|
async fn Incoming::next_frame(self : Incoming, kind : Int64) -> Int64? {
  while self.reader.ready() {
    let typ = self.reader.integer()
    let len = self.reader.integer()
    if typ == kind && len != 0L {
      return Some(len)
    }
    // Bound empty frames and extension work independently of real DATA.
    self.frames += 1
    guard self.frames <= 4096 else { fail("too many empty or unknown frames") }
    if typ == 0L && kind == 0L {
      continue
    }
    match typ {
      0L | 1L | 2L | 3L | 4L | 5L | 6L | 7L | 8L | 9L | 13L =>
        fail("invalid request frame")
      _ => {
        guard len <= self.ignored.to_int64() else {
          fail("unknown frame limit")
        }
        self.ignored -= len.to_int()
        self.reader.take(len.to_int(), None)
      }
    }
  }
  None
}

///|
async fn Incoming::read(self : Incoming) -> Bytes? {
  if self.remaining == 0 {
    guard self.next_frame(0L) is Some(n) else { return None }
    guard n <= self.available.to_int64() else {
      raise @srv.HttpError::BodyTooLarge(self.available)
    }
    self.remaining = n.to_int()
    self.available -= self.remaining
  }
  let r = self.reader
  guard r.ready() else { fail("truncated DATA") }
  let start = r.pos
  let n = self.remaining.min(r.end - start)
  self.remaining -= n
  r.pos += n
  Some(Bytes::from_array(r.buf[start:r.pos]))
}

///|
async fn Incoming::pull(self : Incoming, timeout : Int32) -> Bytes? {
  if self.remaining > 0 && self.reader.pos < self.reader.end {
    self.read()
  } else {
    @mux.with_read_timeout(timeout, () => self.read())
  }
}

///|
async fn Reader::request(
  self : Reader,
  service : &@srv.Service,
  cfg : @mux.Limits,
  peer : String,
  drain : @sys.DrainTracker,
  env : (String) -> String?,
  budget : Budget,
) -> Unit {
  let input = Incoming::{
    reader: self,
    remaining: 0,
    ignored: cfg.max_head_len,
    frames: 0,
    available: cfg.max_body_len,
  }
  let head = @mux.with_read_timeout(cfg.head_timeout_ms, () => {
    guard input.next_frame(1L) is Some(len) &&
      len <= cfg.max_head_len.to_int64() else {
      fail("missing or oversized HEADERS")
    }
    // Decode before the next read reuses the stream buffer.
    let n = len.to_int()
    let section : BytesView = if n <= self.end - self.pos {
      let start = self.pos
      self.pos += n
      self.buf.unsafe_reinterpret_as_bytes()[start:self.pos]
    } else {
      let block = Buffer(capacity=n)
      self.take(n, Some(block))
      block.to_bytes()[:]
    }
    let fields = @mux.Decoder::new(h3=true).decode(
      section,
      cfg.max_head_len,
      cfg.max_header_cnt,
    )

    @mux.read_head(fields, peer, env, h3=true)
  })
  let timeout = cfg.write_timeout_ms
  let request = match head {
    Ok(req) => req
    Err(reply) => {
      send(
        self.stream,
        frame(@mux.FrameBuf::new(), true, reply),
        self.wake,
        timeout,
      )
      send(self.stream, b"", self.wake, timeout)
      return
    }
  }
  drain.on_req_start()
  defer drain.on_req_end()
  let scratch = @mux.FrameBuf::new()
  let writer = @exec.Mutex()
  @mux.dispatch(
    service,
    request,
    budget.body,
    pull=() => input.pull(cfg.read_timeout_ms),
    h3=true,
    send=(h, data, last) => {
      if !writer.try_acquire() {
        writer.acquire()
      }
      defer writer.release()
      if last {
        send(self.stream, b"", self.wake, timeout)
      } else if h {
        guard data.length() <= 0x3fffffff else {
          fail("HTTP/3 response head too large")
        }
        send(self.stream, frame(scratch, true, data), self.wake, timeout)
      } else {
        let mut pos = 0
        while pos < data.length() {
          let end = pos + (data.length() - pos).min(16383)
          let packet = frame(scratch, false, data[pos:end])
          let written = self.stream.write(packet)
          guard written >= 0 else { fail("QUIC stream write") }
          if written < packet.length() {
            send(self.stream, packet[written:], self.wake, timeout)
          }
          pos = end
        }
      }
    },
  )
}
