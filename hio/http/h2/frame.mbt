///|
priv struct Reader {
  transport : &@trait.Transport
  mut buf : Bytes
  mut pos : Int32
}

///|
async fn Reader::refill(self : Reader) -> Unit {
  guard self.transport.read() is Some(b) && !b.is_empty() else { fail("EOF") }
  self.buf = b
  self.pos = 0
}

///|
/// Borrow an intact frame from its immutable transport read. Only a
/// fragmented field or payload needs storage spanning multiple reads.
async fn Reader::take(self : Reader, n : Int32) -> BytesView {
  if n == 0 {
    return b""
  }
  if self.pos == self.buf.length() {
    self.refill()
  }
  let start = self.pos
  if n <= self.buf.length() - start {
    self.pos += n
    return self.buf[start:self.pos]
  }
  let out : FixedArray[Byte] = FixedArray::make(n, 0)
  let mut off = 0
  while off < n {
    if self.pos == self.buf.length() {
      self.refill()
    }
    let count = (n - off).min(self.buf.length() - self.pos)
    out.blit_from_bytes(off, self.buf, self.pos, count)
    off += count
    self.pos += count
  }
  out.unsafe_reinterpret_as_bytes()[:]
}

///|
fn u32(b : BytesView, i : Int32) -> Int32 {
  b.data().unsafe_read_uint32_be(b.start_offset() + i).reinterpret_as_int()
}

///|
fn frame_length(b : BytesView, pos : Int32) -> Int32 {
  (u32(b, pos) >> 8) & 0xffffff
}

///|
async fn Reader::frame(self : Reader) -> (Int32, Int32, Int32, BytesView) {
  let head = self.take(9)
  let n = frame_length(head, 0)
  guard n <= 16384 else { fail("frame too large") }
  (head[3].to_int(), head[4].to_int(), u32(head, 5) & 0x7fffffff, self.take(n))
}

///|
/// Between frames a streaming response can legitimately have no incoming
/// traffic. Keep reading WINDOW_UPDATE, RST and other streams while it
/// runs. An incomplete incoming frame still has a finite read deadline.
async fn Reader::next_frame(
  self : Reader,
  ms : Int32,
  streams : Map[Int32, Stream],
) -> (Int32, Int32, Int32, BytesView) {
  if ms <= 0 {
    return self.frame()
  }
  if self.pos == self.buf.length() && !streams.is_empty() {
    @exec.with_task_group(tg => {
      tg.spawn_bg(no_wait=true, () => {
        for ;; {
          @exec.sleep(ms)
          if !streams.values().any(s => !s.replied && !s.reset) {
            fail("HTTP/2 idle timeout")
          }
        }
      })
      self.refill()
    })
  }
  let available = self.buf.length() - self.pos
  if available >= 9 && frame_length(self.buf, self.pos) <= available - 9 {
    return self.frame()
  }
  @exec.with_timeout(ms, () => self.frame())
}

///|
priv struct Writer {
  transport : &@trait.Transport
  scratch : @mux.FrameBuf
  lock : @exec.Mutex
  credit : @exec.Cond
  write_timeout_ms : Int32
  mut window : Int32
  mut initial : Int32
}

///|
fn Writer::new(
  transport : &@trait.Transport,
  write_timeout_ms~ : Int32 = 0,
) -> Writer {
  Writer::{
    transport,
    lock: @exec.Mutex(),
    scratch: @mux.FrameBuf::new(),
    credit: @exec.Cond(),
    write_timeout_ms,
    window: 65535,
    initial: 65535,
  }
}

///|
async fn Writer::frame(
  self : Writer,
  kind : Int32,
  flags : Int32,
  id : Int32,
  data : BytesView,
) -> Unit {
  if !self.lock.try_acquire() {
    self.lock.acquire()
  }
  defer self.lock.release()
  let size = 9 + data.length()
  let b = self.scratch.reserve(size)
  b.unsafe_write_uint32_be(
    0,
    ((data.length() << 8) | kind).reinterpret_as_uint(),
  )
  b[4] = flags.to_byte()
  b.unsafe_write_uint32_be(5, id.reinterpret_as_uint())
  // The lock covers both the gather write and any unsent suffix. Only
  // software TLS or a short header write needs a contiguous frame.
  let sent = self.transport.try_writev(
    b.unsafe_reinterpret_as_bytes()[:9],
    data,
    b"",
  )
  if sent < 9 {
    b.blit_from_bytesview(9, data)
    self.transport.write(b.unsafe_reinterpret_as_bytes()[sent:size])
  } else if sent < size {
    self.transport.write(data[sent - 9:])
  }
}

///|
fn word(n : Int32) -> Bytes {
  let b = Buffer(capacity=4)
  b.write_int_be(n)
  b.to_bytes()
}

///|
priv struct Stream {
  body : Buffer
  ready : @exec.Cond
  mut window : Int32
  mut receive_window : Int32
  mut received : Int32
  mut ended : Bool
  mut replied : Bool
  mut reset : Bool
}

///|
async fn Writer::send(
  self : Writer,
  s : Stream,
  id : Int32,
  header : Bool,
  data : BytesView,
  last : Bool,
) -> Unit {
  guard !s.reset else { fail("reset stream") }
  if header {
    guard data.length() <= 16384 else { fail("response header too large") }
    self.frame(1, 4, id, data)
  } else if last {
    self.frame(0, 1, id, b"")
  } else {
    let mut off = 0
    while off < data.length() {
      if !s.reset && (self.window <= 0 || s.window <= 0) {
        self.await_credit(s, id)
      }
      guard !s.reset else { fail("reset stream") }
      // Keep DATA and its 9-byte header inside a single 16 KiB TLS record.
      let n = (data.length() - off)
        .min(16384 - 9)
        .min(self.window)
        .min(s.window)
      self.window -= n
      s.window -= n
      self.frame(0, 0, id, data[off:off + n])
      off += n
    }
  }
}

///|
/// Wait outside the connection's frame lock. A timeout cancels only this
/// stream and leaves the connection window untouched.
async fn Writer::await_credit(self : Writer, s : Stream, id : Int32) -> Unit {
  while !s.reset && (self.window <= 0 || s.window <= 0) {
    ignore(
      @mux.wait_write(self.write_timeout_ms, self.credit, () => {
        if s.reset || (self.window > 0 && s.window > 0) {
          1
        } else {
          0
        }
      }),
    ) catch {
      err if err is @exec.TimeoutError => {
        if !s.reset {
          s.reset = true
          s.ready.broadcast()
          self.credit.broadcast()
          self.frame(3, 0, id, word(8)) // RST_STREAM CANCEL
        }
        raise err
      }
      err => raise err
    }
  }
}

///|
fn payload(data : BytesView, flags : Int32, header : Bool) -> BytesView raise {
  let padded = (flags & 8) != 0
  let start = (if padded { 1 } else { 0 }) +
    (if header && (flags & 32) != 0 { 5 } else { 0 })
  guard start <= data.length() else { fail("truncated frame") }
  let end = data.length() - (if padded { data[0].to_int() } else { 0 })
  guard end >= start else { fail("bad padding") }
  data[start:end]
}
