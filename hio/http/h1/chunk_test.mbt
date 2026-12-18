///|
/// Transport returning short gather writes at controlled positions.
priv struct Partial {
  input : Array[Bytes]
  out : Buffer
  limit : Int32
  mut pos : Int32
  mut closed : Bool
  mut largest_write : Int32
}

///|
fn Partial::new(input : Array[Bytes], limit~ : Int32 = 0) -> Partial {
  { input, out: Buffer(), limit, pos: 0, closed: false, largest_write: 0, }
}

///|
impl @trait.Transport for Partial with fn read(self) {
  if self.pos == self.input.length() {
    return None
  }
  let b = self.input[self.pos]
  self.pos += 1
  Some(b)
}

///|
impl @trait.Transport for Partial with fn write(self, data) {
  self.largest_write = self.largest_write.max(data.length())
  self.out.write_bytesview(data)
}

///|
impl @trait.Transport for Partial with fn try_writev(self, head, data, tail) {
  let mut left = self.limit
  for v in [head, data, tail] {
    let n = left.min(v.length())
    self.out.write_bytesview(v[:n])
    left -= n
  }
  self.limit - left
}

///|
impl @trait.Transport for Partial with fn start_tls(_self, host~, tls_config~) {
  ignore(host)
  ignore(tls_config)
  raise Closed
}

///|
impl @trait.Transport for Partial with fn close(self) {
  self.closed = true
}

///|
impl @trait.Transport for Partial with fn is_closed(self) {
  self.closed
}

///|
async fn send_request(
  input : Array[Bytes],
  app : @srv.Router,
  limit~ : Int32 = 0,
) -> Bytes {
  let t = Partial::new(input, limit~)
  @h1.serve_conn(t, "127.0.0.1", app)
  t.out.to_bytes()
}

///|
test "explicit chunked, sliced binary payload, empty writes, short writes and final chunk" {
  @exec.run_with_driver(@mock.MockDriver::new(), () => {
    let app = @srv.Router().get("/", (_, sink) => {
      let h = @base.Headers()
      h.set("Transfer-Encoding", "Chunked")
      sink.send_head(200, h)
      ignore(sink.write_chunk(b""))
      ignore(sink.write_chunk(b"x\x00\xff\r\ny"[1:5]))
      ignore(sink.write_chunk(b"123456789abcdef0"))
      sink.finish()
      sink.finish()
    })
    for limit in [0, 1, 3, 4, 6, 7, 8, 9, 11, 20, 21, 22, 99] {
      let raw = send_request(
        [b"GET / HTTP/1.1\r\nHost: x\r\nConnection: close\r\n\r\n"],
        app,
        limit~,
      )
      assert_eq(
        raw, b"HTTP/1.1 200 OK\r\nTransfer-Encoding: Chunked\r\nConnection: close\r\n\r\n4\r\n\x00\xff\r\n\r\n10\r\n123456789abcdef0\r\n0\r\n\r\n",
      )
    }
  })
}

///|
test "streaming and buffered chunked bodies share framing and keep pipelined requests intact" {
  @exec.run_with_driver(@mock.MockDriver::new(), () => {
    let app = @srv.Router().post("/", (req, sink) => {
      let h = @base.Headers()
      h.set("Transfer-Encoding", "chunked")
      let body = req.body.read_all(max_len=5)
      sink.send_full(200, h, body)
    })
    let input = [
      b"POST / HTTP/1.1\r\nHost: x\r\nTransfer-Encoding: chunked\r\n\r\n3;v=x\r",
      b"\n\x00", b"\xffa\r", b"\n2\r\nBC\r\n0\r\nX-End: 1\r\n\r", b"\nPOST / HTTP/1.1\r\nHost: x\r\nConnection: close\r\nContent-Length: 0\r\n\r\n",
    ]
    for limit in [0, 2, 73, 78, 81, 1024] {
      assert_eq(
        send_request(input, app, limit~),
        b"HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\nConnection: keep-alive\r\n\r\n5\r\n\x00\xffaBC\r\n0\r\n\r\nHTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\nConnection: close\r\n\r\n0\r\n\r\n",
      )
    }
  })
}

///|
test "blocked chunk does not concatenate a 64 KiB frame with its framing" {
  @exec.run_with_driver(@mock.MockDriver::new(), () => {
    let payload = Bytes::make(65538, 0xfe)
    let app = @srv.Router().get("/", (_, sink) => {
      sink.send_head(200, @base.Headers())
      ignore(sink.write_chunk(payload[1:65537]))
    })
    let t = Partial::new([
      b"GET / HTTP/1.1\r\nHost: x\r\nConnection: close\r\n\r\n",
    ])
    @h1.serve_conn(t, "127.0.0.1", app)
    assert_eq(t.largest_write, 65536)
    assert_true(t.out.to_bytes()[:].has_suffix(b"\xfe\r\n0\r\n\r\n"))
  })
}

///|
test "frame batch preserves binary payload, large frames, order and empty frames" {
  @exec.run_with_driver(@mock.MockDriver::new(), () => {
    let payload = Bytes::make(65537, 0xfe)
    let app = @srv.Router().get("/", (_, sink) => {
      sink.send_head(200, @base.Headers())
      let a : Array[Bytes] = [b"", b"a", b"\xff", payload, b"b", b"", b"c"]
      ignore(@srv.write_frames(sink, a[:]))
    })
    let raw = send_request(
      [b"GET / HTTP/1.1\r\nHost: x\r\nConnection: close\r\n\r\n"],
      app,
    )
    let out = Buffer()
    out.write_bytesview(
      b"HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\nConnection: close\r\n\r\n2\r\na\xff\r\n10001\r\n",
    )
    out.write_bytesview(payload)
    out.write_bytesview(b"\r\n2\r\nbc\r\n0\r\n\r\n")
    assert_true(raw == out.to_bytes())
  })
}

///|
test "a response cannot advertise both content length and transfer coding" {
  @exec.run_with_driver(@mock.MockDriver::new(), () => {
    let app = @srv.Router().get("/", (_, sink) => {
      let h = @base.Headers()
      h.set("Transfer-Encoding", "chunked")
      h.set("Content-Length", "3")
      sink.send_full(200, h, b"abc")
    })
    assert_eq(send_request([b"GET / HTTP/1.1\r\nHost: x\r\n\r\n"], app), b"")
  })
}

///|
test "a final response before 100 Continue does not wait for the upload" {
  @exec.run_with_driver(@mock.MockDriver::new(), () => {
    let app = @srv.Router().post("/", (_, sink) => @srv.send_empty(sink, 413))
    let t = Partial::new([
      b"POST / HTTP/1.1\r\nHost: x\r\nExpect: 100-continue\r\nContent-Length: 2\r\n\r\n",
      b"ab",
    ])
    @h1.serve_conn(t, "127.0.0.1", app)
    assert_eq(t.pos, 1)
    assert_true(t.out.to_bytes()[:].has_suffix(b"Connection: close\r\n\r\n"))
  })
}

///|
test "Early-Data returns 425 before reading a body or writing 100 Continue" {
  @exec.run_with_driver(@mock.MockDriver::new(), () => {
    let mut calls = 0
    let app = @srv.Router().post("/", (_, sink) => {
      calls += 1
      @srv.send_empty(sink, 200)
    })
    let t = Partial::new([
      b"POST / HTTP/1.1\r\nHost: x\r\nEaRlY-DaTa: 1\r\nExpect: 100-continue\r\nContent-Length: 2\r\n\r\n",
      b"ab",
    ])
    @h1.serve_conn(t, "127.0.0.1", app)
    assert_eq(t.pos, 1)
    assert_eq(calls, 0)
    assert_eq(
      t.out.to_bytes(),
      b"HTTP/1.1 425 Too Early\r\nContent-Length: 0\r\nConnection: close\r\n\r\n",
    )
  })
}
