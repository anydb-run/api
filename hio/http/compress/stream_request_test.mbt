///|
priv struct Parts {
  chunks : Array[Bytes]
  mut next : Int32
}

///|
impl @srv.BodyReader for Parts with fn read_chunk(self) {
  if self.next == self.chunks.length() {
    return None
  }
  self.next += 1
  Some(self.chunks[self.next - 1])
}

///|
impl @srv.BodyReader for Parts with fn read_all(_self, max_len~) {
  ignore(max_len)
  raise IoError("streaming requests must use read_chunk")
}

///|
fn decoding_layer(limit~ : Int32 = 4096) -> @compress.CompressLayer {
  @compress.CompressLayer(cfg={
    ..@compress.CompressConfig::default(),
    stream_req_decompress: true,
    max_req_body_len: limit,
  })
}

///|
fn compressed_request(source : &@srv.BodyReader) -> @srv.Request {
  let h = @base.Headers()
  h.set("Content-Encoding", "zstd")
  h.set("Transfer-Encoding", "chunked")
  @srv.Request(Post, "/", headers=h, body=source)
}

///|
test "zstd stream consumes one fragment at a time and verifies EOF" {
  @exec.run_test(() => {
    let first = @zstd.compress(b"first", checksum=true)
    let second = @zstd.compress(b"second", checksum=true)
    let chunks : Array[Bytes] = [b""]
    for b in first {
      chunks.push(Bytes::make(1, b))
    }
    chunks.push(second)
    let input = Parts::{ chunks, next: 0, }
    let app = @srv.FnService(async fn(req, sink) {
      assert_eq(input.next, 0)
      assert_false(req.headers.has("content-encoding"))
      assert_false(req.headers.has("transfer-encoding"))
      assert_false(req.headers.has("content-length"))
      assert_eq(req.body.read_chunk(), Some(b"first"))
      assert_true(input.next < chunks.length())
      assert_eq(req.body.read_all(max_len=6), b"second")
      assert_eq(req.body.read_chunk(), None)
      @srv.send_empty(sink, 204)
    })
    let wrapped = @srv.Layer::wrap(decoding_layer(), app)
    let sink = @srv.MemSink()
    wrapped.handle(compressed_request(input), sink)
    assert_eq(sink.status(), 204)
  })
}

///|
test "zstd stream rejects truncation and bounds encoded, decoded and caller sizes" {
  @exec.run_test(() => {
    let valid = @zstd.compress(b"12345", checksum=true)
    let short = @zstd.compress(b"abc", checksum=true)
    let truncated = short[:short.length() - 1].to_owned()
    let big = @zstd.compress(Bytes::make(1024, b'X'))
    let app = @srv.FnService(async fn(req, sink) {
      let b = req.body.read_all(max_len=4)
      @srv.send_bytes(sink, 200, "text/plain", b)
    })
    for
      (wire, limit, status) in [
        (b"", 256, 400),
        (truncated, 256, 400),
        (valid, 256, 413),
        (valid, valid.length() - 1, 413),
        (big, 256, 413),
      ] {
      let service = @srv.Layer::wrap(decoding_layer(limit~), app)
      let sink = @srv.MemSink()
      service.handle(compressed_request(@srv.BytesBody(wire)), sink)
      assert_eq(sink.status(), status)
    }
  })
}

///|
test "zstd stream leaves unread request alone and revokes the decoder lease on abort" {
  @exec.run_test(() => {
    let layer = decoding_layer()
    let unused = Parts::{ chunks: [b"unused"], next: 0, }
    let ignore_body = @srv.FnService(async fn(_, sink) {
      @srv.send_empty(sink, 204)
    })
    @srv.Layer::wrap(layer, ignore_body).handle(
      compressed_request(unused),
      @srv.MemSink(),
    )
    assert_eq(unused.next, 0)
    let mut stale : &@srv.BodyReader? = None
    let aborting = @srv.FnService(async fn(req, _) {
      stale = Some(req.body)
      assert_eq(req.body.read_chunk(), Some(b"partial"))
      raise @srv.HttpError::Closed
    })
    let first = Parts::{
      chunks: [@zstd.compress(b"partial"), @zstd.compress(b"late")],
      next: 0,
    }
    let aborted = try {
      @srv.Layer::wrap(layer, aborting).handle(
        compressed_request(first),
        @srv.MemSink(),
      )
      false
    } catch {
      @srv.HttpError::Closed => true
      e => raise e
    }
    assert_true(aborted)
    let next = @srv.FnService(async fn(req, sink) {
      assert_eq(req.body.read_chunk(), Some(b"A"))
      assert_true(
        try {
          ignore(stale.unwrap().read_chunk())
          false
        } catch {
          Closed => true
          _ => false
        },
      )
      assert_eq(first.next, 1)
      assert_eq(req.body.read_all(max_len=1), b"B")
      @srv.send_empty(sink, 204)
    })
    let second = Parts::{
      chunks: [@zstd.compress(b"A"), @zstd.compress(b"B")],
      next: 0,
    }
    @srv.Layer::wrap(layer, next).handle(
      compressed_request(second),
      @srv.MemSink(),
    )
  })
}

///|
test "streaming clears encoded length and multiple layers keep verified length" {
  @exec.run_test(() => {
    let layer = decoding_layer()
    let wire = @zstd.compress(b"abc")
    for
      (coding, body, length) in [
        ("zstd", wire, None),
        ("zstd, zstd", @zstd.compress(wire), Some("3")),
      ] {
      let headers = @base.Headers()
      headers.set("Content-Encoding", coding)
      headers.set("Content-Length", body.length().to_string())
      let req = @srv.Request(Post, "/", headers~, body=@srv.BytesBody(body))
      let app = @srv.FnService(async fn(req, sink) {
        assert_eq(req.headers.get("content-length"), length)
        assert_eq(req.body.read_all(max_len=3), b"abc")
        @srv.send_empty(sink, 204)
      })
      let sink = @srv.MemSink()
      @srv.Layer::wrap(layer, app).handle(req, sink)
      assert_eq(sink.status(), 204)
    }
  })
}
