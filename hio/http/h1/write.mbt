///|
priv struct H1RespSink {
  transport : &@trait.Transport
  write_buf : @buf.ByteBuf
  is_head : Bool
  emit_date : Bool
  request_body : H1BodyReader?
  mut force_close : Bool
  mut head_sent : Bool
  mut suppress_body : Bool
  mut remaining : Int64
  mut burst : Int32
  mut chunked : Bool
  mut finished : Bool
  mut closed : Bool
}

///|
fn H1RespSink::new(
  transport : &@trait.Transport,
  write_buf : @buf.ByteBuf,
  force_close : Bool,
  is_head : Bool,
  request_body : H1BodyReader?,
  emit_date~ : Bool = false,
) -> H1RespSink {
  {
    transport,
    write_buf,
    is_head,
    emit_date,
    request_body,
    force_close,
    head_sent: false,
    suppress_body: is_head,
    remaining: -1L,
    burst: 0,
    chunked: false,
    finished: false,
    closed: false,
  }
}

///|
/// Append the chunk length and CRLF directly into the reusable header.
fn write_chunk_size(buf : @buf.ByteBuf, val : Int32) -> Unit {
  let digits = (35 - val.clz()) >> 2
  buf.reserve(digits + 2)
  let raw = buf.raw_data()
  let start = buf.length()
  let mut n = val
  for i = start + digits - 1; i >= start; i = i - 1 {
    raw.unsafe_set(i, b"0123456789abcdef".unsafe_get(n & 15))
    n = n >> 4
  }
  raw.unsafe_set(start + digits, b'\r')
  raw.unsafe_set(start + digits + 1, b'\n')
  buf.set_length(start + digits + 2)
}

///|
fn write_status_line(buf : @buf.ByteBuf, status : Int32) -> Unit {
  match @base.status_line_bytes(status) {
    Some(line) => buf.write_bytesview(line)
    None => {
      buf.write_bytesview(b"HTTP/1.1 ")
      buf.write_ascii_int64(status.to_int64())
      buf.write_byte(b' ')
      let reason = @base.status_reason(status)
      if reason != "" {
        buf.write_string_utf8(reason)
      }
      buf.write_bytesview(b"\r\n")
    }
  }
}

///|
fn has_conn_close_token(val : String) -> Bool {
  let n = val.length()
  let mut i = 0
  while i < n {
    while i < n {
      let c = val.code_unit_at(i).to_int()
      if c == 32 || c == 9 || c == 44 {
        i += 1
      } else {
        break
      }
    }
    let start = i
    while i < n && val.code_unit_at(i).to_int() != 44 {
      i += 1
    }
    let mut end = i
    while end > start {
      let c = val.code_unit_at(end - 1).to_int()
      if c == 32 || c == 9 {
        end -= 1
      } else {
        break
      }
    }
    if end - start == 5 {
      let c0 = val.code_unit_at(start).to_int() | 0x20
      let c1 = val.code_unit_at(start + 1).to_int() | 0x20
      let c2 = val.code_unit_at(start + 2).to_int() | 0x20
      let c3 = val.code_unit_at(start + 3).to_int() | 0x20
      let c4 = val.code_unit_at(start + 4).to_int() | 0x20
      if c0 == 99 && c1 == 108 && c2 == 111 && c3 == 115 && c4 == 101 {
        return true
      }
    }
  }
  false
}

///|
fn write_headers_and_flags(
  buf : @buf.ByteBuf,
  headers : @base.Headers,
) -> (Int64, Bool, Bool, Bool, Bool) raise @srv.HttpError {
  let mut length = -1L
  let mut has_te = false
  let mut has_conn = false
  let mut has_conn_close = false
  let mut has_date = false
  for pair in headers.entries() {
    let name = pair.0
    if !@base.is_token(name) || @base.has_ctl_or_crlf(pair.1) {
      raise @srv.HttpError::IoError("invalid header name or value")
    }
    let nlen = name.length()
    if nlen == 4 && @base.ascii_eq_ignore_case(name, "date") {
      has_date = true
    } else if nlen == 14 && @base.ascii_eq_ignore_case(name, "content-length") {
      guard length < 0L && !has_te && !pair.1.is_empty() else {
        raise IoError("conflicting response length")
      }
      length = 0L
      for ch in pair.1 {
        let digit = (ch.to_int() - 48).to_int64()
        guard digit >= 0L &&
          digit <= 9L &&
          length <= (0x7fffffffffffffffL - digit) / 10L else {
          raise IoError("invalid content length")
        }
        length = length * 10L + digit
      }
    } else if nlen == 17 &&
      @base.ascii_eq_ignore_case(name, "transfer-encoding") {
      guard !has_te &&
        length < 0L &&
        @base.ascii_eq_ignore_case(pair.1.trim(), "chunked") else {
        raise IoError(
          "expected a single chunked transfer coding without content-length",
        )
      }
      has_te = true
    } else if nlen == 10 && @base.ascii_eq_ignore_case(name, "connection") {
      has_conn = true
      if has_conn_close_token(pair.1) {
        has_conn_close = true
      }
    }
    buf.write_string_utf8(name)
    buf.write_bytesview(b": ")
    buf.write_string_utf8(pair.1)
    buf.write_bytesview(b"\r\n")
  }
  (length, has_te, has_conn, has_conn_close, has_date)
}

///|
/// A missing size selects streaming. Explicit chunked framing applies to both paths.
fn H1RespSink::prepare(
  self : H1RespSink,
  status : Int32,
  headers : @base.Headers,
  size : Int32?,
) -> Unit raise @srv.HttpError {
  self.head_sent = true
  if self.request_body is Some(body) {
    // An early final response releases the client from sending the body.
    // Never wait for it or send a late 100 on this connection.
    if body.pending_continue {
      body.pending_continue = false
      self.force_close = true
    } else if status == @base.STATUS_PAYLOAD_TOO_LARGE &&
      !body.can_drain_cheaply(MAX_DRAIN_UNREAD_BYTES) {
      self.force_close = true
    }
  }
  let buf = self.write_buf
  buf.clear()
  write_status_line(buf, status)
  let (length, te, conn, close, has_date) = write_headers_and_flags(
    buf, headers,
  )
  if close {
    self.force_close = true
  }
  let bodyless = @base.is_bodyless_status(status)
  self.suppress_body = self.is_head || bodyless
  self.chunked = !self.suppress_body && (te || (length < 0L && size is None))
  if !self.suppress_body && length >= 0L {
    if size is Some(n) && n.to_int64() != length {
      raise IoError("wrong response length")
    }
    if size is None {
      self.remaining = length
    }
  }
  if !te && length < 0L && !bodyless {
    if size is Some(n) {
      buf.write_bytesview(b"Content-Length: ")
      buf.write_ascii_int64(n.to_int64())
      buf.write_bytesview(b"\r\n")
    } else if self.chunked {
      buf.write_bytesview(b"Transfer-Encoding: chunked\r\n")
    }
  }
  if !conn {
    buf.write_bytesview(
      if self.force_close {
        b"Connection: close\r\n"
      } else {
        b"Connection: keep-alive\r\n"
      },
    )
  }
  if self.emit_date && !has_date {
    buf.write_bytesview(@time.http_date_bytes())
  }
  buf.write_bytesview(b"\r\n")
}

///|
/// Plain TCP and kTLS TX send three borrowed slices in one syscall.
/// Keep a completed write out of the async continuation path.
fn H1RespSink::pending(
  self : H1RespSink,
  body : BytesView,
  tail : BytesView,
) -> Int32? {
  let head = self.write_buf.view()
  let n = self.transport.try_writev(head, body, tail)
  if n - head.length() - tail.length() == body.length() {
    None
  } else {
    Some(n)
  }
}

///|
/// A short gather write commits exactly one prefix. Leave the payload
/// with its owner, even if a slow transport suspends on the next write.
async fn H1RespSink::emit_remaining(
  self : H1RespSink,
  body : BytesView,
  tail : BytesView,
  n : Int32,
) -> Unit raise @trait.NetError {
  let head = self.write_buf.view()
  if n < head.length() {
    self.transport.writev(head[n:], body, tail)
  } else {
    let sent = n - head.length()
    if sent < body.length() {
      self.transport.writev(b"", body[sent:], tail)
    } else {
      self.transport.write(tail[sent - body.length():])
    }
  }
}

///|
impl @srv.RespSink for H1RespSink with fn send_head(self, status, headers) {
  if self.closed {
    raise Closed
  }
  if self.head_sent {
    return
  }
  errdefer {
    self.closed = true
  }
  self.prepare(status, headers, None)
  self.transport.write(self.write_buf.view()) catch {
    err => raise IoError(err.message())
  }
  // After the headers a chunk needs at most eight hex digits and CRLF.
  // Do not pin a large header block until a long-running response ends.
  self.write_buf.shrink_if_idle(256, 16)
}

///|
impl @srv.RespSink for H1RespSink with fn write_chunk(self, chunk) {
  if self.closed || self.finished {
    return false
  }
  if !self.head_sent {
    @srv.RespSink::send_head(self, @base.STATUS_OK, @base.Headers()) catch {
      _ => return false
    }
  }
  if self.suppress_body || chunk.is_empty() {
    return true
  }
  // Immediate writes may never await the driver. Share the worker between
  // streams after at most 64 small frames or about 256 KiB.
  if self.burst >= 262144 {
    self.burst = 0
    @exec.pause()
  }
  self.burst += chunk.length().clamp(min=4096, max=262144)
  try {
    if self.chunked {
      self.write_buf.clear()
      write_chunk_size(self.write_buf, chunk.length())
      if self.pending(chunk, b"\r\n") is Some(n) {
        self.emit_remaining(chunk, b"\r\n", n)
      }
    } else {
      if self.remaining >= 0L {
        guard self.remaining >= chunk.length().to_int64() else {
          self.closed = true
          return false
        }
        self.remaining -= chunk.length().to_int64()
      }
      self.transport.write(chunk)
    }
  } catch {
    _ => {
      self.closed = true
      return false
    }
  }
  true
}

///|
impl @srv.RespSink for H1RespSink with fn finish(self) {
  if self.finished || self.closed {
    return
  }
  if !self.head_sent {
    @srv.RespSink::send_head(self, @base.STATUS_NO_CONTENT, @base.Headers())
  }
  self.finished = true
  if self.remaining > 0L {
    self.closed = true
    raise IoError("short response body")
  }
  if self.chunked {
    self.transport.write(b"0\r\n\r\n") catch {
      _ => self.closed = true
    }
  }
}

///|
impl @srv.RespSink for H1RespSink with fn send_full(self, status, headers, body) {
  if self.closed {
    raise Closed
  }
  if self.finished {
    return
  }
  if self.head_sent {
    if !body.is_empty() {
      ignore(@srv.RespSink::write_chunk(self, body))
    }
    @srv.RespSink::finish(self)
    return
  }
  errdefer {
    self.closed = true
  }
  self.prepare(status, headers, Some(body.length()))
  self.finished = true
  let buf = self.write_buf
  try {
    if self.suppress_body || body.is_empty() {
      if self.chunked {
        buf.write_bytesview(b"0\r\n\r\n")
      }
      self.transport.write(buf.view())
    } else {
      let tail : BytesView = if self.chunked {
        write_chunk_size(buf, body.length())
        b"\r\n0\r\n\r\n"
      } else {
        b""
      }
      if self.pending(body, tail) is Some(n) {
        self.emit_remaining(body, tail, n)
      }
    }
  } catch {
    err => raise IoError(err.message())
  }
}

///|
impl @srv.RespSink for H1RespSink with fn is_closed(self) {
  self.closed || self.transport.is_closed()
}
