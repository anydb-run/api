///|
priv struct ChunkedBody {
  chunks : Array[Bytes]
  mut idx : Int32
}

///|
impl @srv.BodyReader for ChunkedBody with fn read_chunk(self) {
  if self.idx >= self.chunks.length() {
    return None
  }
  let c = self.chunks[self.idx]
  self.idx += 1
  Some(c)
}

///|
impl @srv.BodyReader for ChunkedBody with fn read_all(self, max_len~) {
  let out : Array[Byte] = []
  for ;; {
    match @srv.BodyReader::read_chunk(self) {
      None => break
      Some(c) => {
        if out.length() + c.length() > max_len {
          raise @srv.HttpError::BodyTooLarge(max_len)
        }
        for b in c {
          out.push(b)
        }
      }
    }
  }
  Bytes::from_array(out[:])
}

///|
async fn run_srv_acceptance() -> Unit {
  // 1) Method dispatch (GET/POST/PUT/DELETE/OPTIONS/custom), prefix, fallback, 404, 405
  let fallback_svc = @srv.FnService((req, sink) => {
    @srv.send_text(
      sink,
      @base.STATUS_NOT_FOUND,
      "fallback:\{req.meth}:\{req.path}",
    )
  })
  let app = @srv.Router()
    .get("/items", (_, sink) => @srv.send_json(sink, @base.STATUS_OK, "[]"))
    .post("/items", (req, sink) => {
      let body = req.body.read_all(max_len=16)
      @srv.send_bytes(sink, 201, "application/octet-stream", body)
    })
    .put("/items", (_, sink) => @srv.send_empty(sink, @base.STATUS_NO_CONTENT))
    .delete("/items", (_, sink) => @srv.send_text(sink, @base.STATUS_OK, "del"))
    .options("/items", (_, sink) => {
      @srv.send_empty(sink, @base.STATUS_NO_CONTENT)
    })
    .route(
      @base.Method::Other("PURGE"),
      "/cache",
      @srv.FnService((_, sink) => {
        @srv.send_text(sink, @base.STATUS_OK, "purged")
      }),
    )
    .prefix(
      "/files/",
      @srv.FnService((req, sink) => {
        @srv.send_text(sink, @base.STATUS_OK, req.path + "?" + req.query)
      }),
    )

  // Match custom method & prefix
  let s_purge = @srv.MemSink()
  app.handle(@srv.Request(@base.Other("PURGE"), "/cache"), s_purge)
  assert_eq(s_purge.status(), @base.STATUS_OK)
  assert_eq(s_purge.body_text(), "purged")

  let s_file = @srv.MemSink()
  app.handle(@srv.Request(@base.Get, "/files/a.txt", query="v=1"), s_file)
  assert_eq(s_file.body_text(), "/files/a.txt?v=1")

  // 405 Method Not Allowed includes all allowed methods for path
  let s_405 = @srv.MemSink()
  app.handle(@srv.Request(@base.Patch, "/items"), s_405)
  assert_eq(s_405.status(), @base.STATUS_METHOD_NOT_ALLOWED)
  let allow = s_405.headers().get("allow").unwrap_or("")
  for m in ["GET", "POST", "PUT", "DELETE", "OPTIONS"] {
    assert_true(allow.contains(m))
  }

  // Default 404 vs custom fallback
  let s_404 = @srv.MemSink()
  app.handle(@srv.Request(@base.Get, "/unknown"), s_404)
  assert_eq(s_404.status(), @base.STATUS_NOT_FOUND)

  let with_fb = @srv.Router().merge(app).fallback(fallback_svc)
  let s_fb = @srv.MemSink()
  with_fb.handle(@srv.Request(@base.Get, "/unknown"), s_fb)
  assert_eq(s_fb.status(), @base.STATUS_NOT_FOUND)
  assert_eq(s_fb.body_text(), "fallback:GET:/unknown")

  // 2) BodyReader max_len / BodyTooLarge & BytesBody chunking
  let s_post = @srv.MemSink()
  let req_ok = @srv.Request(@base.Post, "/items").with_body(
    ({ chunks: [b"hi", b"-", b"there"], idx: 0, } : ChunkedBody),
  )
  app.handle(req_ok, s_post)
  assert_eq(s_post.status(), 201)
  assert_eq(s_post.body_bytes(), b"hi-there")

  let big_body = @srv.BytesBody(Bytes::make(17, b'x'))
  let mut caught_big = false
  try {
    let _ = big_body.read_all(max_len=16)
  } catch {
    @srv.HttpError::BodyTooLarge(limit) => {
      assert_eq(limit, 16)
      caught_big = true
    }
    err => raise err
  }
  assert_true(caught_big)

  // 3) Request env_get & MemSink streaming + HeadHookSink + HttpError messages
  let req_env = @srv.Request(@base.Get, "/env", env=k => {
    if k == "APP_ENV" {
      Some("prod")
    } else {
      None
    }
  })
  assert_eq(req_env.env_get("APP_ENV"), Some("prod"))
  assert_eq(req_env.env_get("MISSING"), None)

  let stream_sink = @srv.MemSink()
  assert_true(!stream_sink.is_head_sent())
  let h = @base.Headers()
  h.set("X-Stream", "yes")
  stream_sink.send_head(@base.STATUS_OK, h)
  assert_true(stream_sink.is_head_sent())
  assert_true(stream_sink.write_chunk(b"part1"))
  assert_true(stream_sink.write_chunk(b"part2"))
  stream_sink.finish()
  assert_true(stream_sink.is_finished())
  assert_eq(stream_sink.chunks().length(), 2)
  assert_eq(stream_sink.body_text(), "part1part2")

  assert_eq(
    @srv.HttpError::BodyTooLarge(8).message(),
    "request body exceeded limit: 8",
  )
  assert_eq(@srv.HttpError::BadRequest("bad").message(), "bad request: bad")
  assert_eq(@srv.HttpError::IoError("eof").message(), "http io error: eof")
  assert_eq(@srv.HttpError::Closed.message(), "connection closed")
  assert_eq(@srv.HttpError::HeadTimeout.message(), "request head timeout")
  assert_eq(@srv.HttpError::ReadTimeout.message(), "request read timeout")
}

///|
test "srv acceptance via run_with_driver (cross-target)" {
  let drv = @mock.MockDriver::new()
  @exec.run_with_driver(drv as &@trait.IoDriver, () => run_srv_acceptance())
}
