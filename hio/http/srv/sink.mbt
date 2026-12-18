///|
/// Abstract HTTP response writer supporting head-before-body, incremental streaming,
/// and client-disconnect detection (`is_closed`).
pub(open) trait RespSink {
  /// Send HTTP status code and headers once before writing any body chunks.
  async fn send_head(Self, Int32, @base.Headers) -> Unit raise HttpError

  /// Write and flush a response body chunk; returns `false` if the client closed.
  async fn write_chunk(Self, BytesView) -> Bool raise HttpError

  /// Finalize the response stream.
  async fn finish(Self) -> Unit raise HttpError

  /// Send status, headers, and a complete body in one coalesced operation.
  async fn send_full(Self, Int32, @base.Headers, BytesView) -> Unit raise HttpError = _

  /// Return whether the client connection or stream has been aborted/closed.
  fn is_closed(Self) -> Bool
}

///|
impl RespSink with fn send_full(self, status, headers, body) {
  if !@base.is_bodyless_status(status) &&
    !headers.has("content-length") &&
    !headers.has("transfer-encoding") {
    headers.set("Content-Length", body.length().to_string())
  }
  self.send_head(status, headers)
  if body.length() > 0 && !@base.is_bodyless_status(status) {
    let _ = self.write_chunk(body)
  }
  self.finish()
}

///|
fn clone_or_empty_headers(
  headers : @base.Headers?,
  cap_hint : Int32,
) -> @base.Headers {
  match headers {
    Some(h) => h.clone()
    None =>
      if cap_hint > 0 {
        @base.Headers::with_capacity(cap_hint)
      } else {
        @base.Headers()
      }
  }
}

///|
/// Write a complete binary response with `Content-Type` and `Content-Length`.
pub async fn send_bytes(
  sink : &RespSink,
  status : Int32,
  content_type : String,
  body : BytesView,
  headers? : @base.Headers,
) -> Unit raise HttpError {
  let h = clone_or_empty_headers(
    headers,
    if content_type != "" {
      1
    } else {
      0
    },
  )
  if content_type != "" && !h.has("content-type") {
    h.set("Content-Type", content_type)
  }
  sink.send_full(status, h, body)
}

///|
/// Write a UTF-8 plain-text response.
pub async fn send_text(
  sink : &RespSink,
  status : Int32,
  text : StringView,
  headers? : @base.Headers,
) -> Unit raise HttpError {
  let h = clone_or_empty_headers(headers, 1)
  if !h.has("content-type") {
    h.set("Content-Type", "text/plain; charset=utf-8")
  }
  sink.send_full(status, h, @utf8.encode(text))
}

///|
/// Write a UTF-8 JSON response.
pub async fn send_json(
  sink : &RespSink,
  status : Int32,
  json_text : StringView,
  headers? : @base.Headers,
) -> Unit raise HttpError {
  let h = clone_or_empty_headers(headers, 1)
  if !h.has("content-type") {
    h.set("Content-Type", "application/json; charset=utf-8")
  }
  sink.send_full(status, h, @utf8.encode(json_text))
}

///|
/// Write an empty response body (e.g., `204 No Content`).
pub async fn send_empty(
  sink : &RespSink,
  status : Int32,
  headers? : @base.Headers,
) -> Unit raise HttpError {
  sink.send_full(status, clone_or_empty_headers(headers, 0), b"")
}

///|
/// In-memory `RespSink` useful for unit testing services, middleware, and streaming RPCs.
pub struct MemSink {
  priv mut status_code : Int32
  priv mut resp_headers : @base.Headers
  priv mut head_sent : Bool
  priv chunk_list : Array[Bytes]
  priv mut finished : Bool
  priv mut closed : Bool
}

///|
/// Create a fresh `MemSink`.
pub fn MemSink::MemSink() -> MemSink {
  {
    status_code: 0,
    resp_headers: @base.Headers(),
    head_sent: false,
    chunk_list: [],
    finished: false,
    closed: false,
  }
}

///|
/// Simulate client disconnect on this `MemSink`.
pub fn MemSink::force_close(self : MemSink) -> Unit {
  self.closed = true
}

///|
/// Return the recorded HTTP status code (`0` if `send_head` was not called).
pub fn MemSink::status(self : MemSink) -> Int32 {
  self.status_code
}

///|
/// Return the recorded response headers.
pub fn MemSink::headers(self : MemSink) -> @base.Headers {
  self.resp_headers
}

///|
/// Return the individual chunks written via `write_chunk`.
pub fn MemSink::chunks(self : MemSink) -> ArrayView[Bytes] {
  self.chunk_list
}

///|
/// Return whether `send_head` was called.
pub fn MemSink::is_head_sent(self : MemSink) -> Bool {
  self.head_sent
}

///|
/// Return whether `finish` was called.
pub fn MemSink::is_finished(self : MemSink) -> Bool {
  self.finished
}

///|
/// Concatenate all written chunks into a single `Bytes`.
pub fn MemSink::body_bytes(self : MemSink) -> Bytes {
  let n = self.chunk_list.length()
  if n == 0 {
    return b""
  }
  if n == 1 {
    return self.chunk_list[0]
  }
  let mut total = 0
  for c in self.chunk_list {
    total += c.length()
  }
  if total == 0 {
    return b""
  }
  let out = FixedArray::make(total, b'\x00')
  let mut off = 0
  for c in self.chunk_list {
    let clen = c.length()
    if clen > 0 {
      out.blit_from_bytes(off, c, 0, clen)
      off += clen
    }
  }
  out.unsafe_reinterpret_as_bytes()
}

///|
/// Decode all written chunks as UTF-8 text.
pub fn MemSink::body_text(self : MemSink) -> String raise @utf8.Malformed {
  @utf8.decode(self.body_bytes())
}

///|
pub impl RespSink for MemSink with fn send_head(self, status, headers) {
  if self.closed {
    raise Closed
  }
  self.status_code = status
  self.resp_headers = headers
  self.head_sent = true
}

///|
pub impl RespSink for MemSink with fn write_chunk(self, chunk) {
  if self.closed {
    return false
  }
  if chunk.length() > 0 {
    self.chunk_list.push(chunk.to_owned())
  }
  true
}

///|
pub impl RespSink for MemSink with fn finish(self) {
  self.finished = true
}

///|
pub impl RespSink for MemSink with fn send_full(self, status, headers, body) {
  if self.closed {
    raise Closed
  }
  if self.finished {
    return
  }
  if self.head_sent {
    if body.length() > 0 && !@base.is_bodyless_status(self.status_code) {
      self.chunk_list.push(body.to_owned())
    }
    self.finished = true
    return
  }
  if !@base.is_bodyless_status(status) &&
    !headers.has("content-length") &&
    !headers.has("transfer-encoding") {
    headers.set("Content-Length", body.length().to_string())
  }
  self.status_code = status
  self.resp_headers = headers
  self.head_sent = true
  if body.length() > 0 && !@base.is_bodyless_status(status) {
    self.chunk_list.push(body.to_owned())
  }
  self.finished = true
}

///|
pub impl RespSink for MemSink with fn is_closed(self) {
  self.closed
}

///|
pub extend MemSink with RespSink::{
  send_head,
  write_chunk,
  finish,
  send_full,
  is_closed,
}

///|
/// Forwarding `RespSink` wrapper invoking `on_head(status, headers)` before sending response headers.
pub struct HeadHookSink {
  priv inner : &RespSink
  priv on_head : (Int32, @base.Headers) -> Unit
  priv mut head_sent : Bool
}

///|
/// Wrap `inner` so `on_head(status, headers)` runs once before `send_head` or `send_full`.
pub fn HeadHookSink::HeadHookSink(
  inner : &RespSink,
  on_head : (Int32, @base.Headers) -> Unit,
) -> HeadHookSink {
  { inner, on_head, head_sent: false, }
}

///|
pub impl RespSink for HeadHookSink with fn send_head(self, status, headers) {
  if !self.head_sent {
    self.head_sent = true
    (self.on_head)(status, headers)
  }
  self.inner.send_head(status, headers)
}

///|
pub impl RespSink for HeadHookSink with fn write_chunk(self, chunk) {
  self.inner.write_chunk(chunk)
}

///|
pub impl RespSink for HeadHookSink with fn finish(self) {
  if !self.head_sent {
    self.head_sent = true
    let h = @base.Headers()
    (self.on_head)(@base.STATUS_NO_CONTENT, h)
    self.inner.send_full(@base.STATUS_NO_CONTENT, h, b"")
    return
  }
  self.inner.finish()
}

///|
pub impl RespSink for HeadHookSink with fn send_full(
  self,
  status,
  headers,
  body,
) {
  if !self.head_sent {
    self.head_sent = true
    (self.on_head)(status, headers)
  }
  self.inner.send_full(status, headers, body)
}

///|
pub impl RespSink for HeadHookSink with fn is_closed(self) {
  self.inner.is_closed()
}

///|
pub extend HeadHookSink with RespSink::{
  send_head,
  write_chunk,
  finish,
  send_full,
  is_closed,
}
