///|
priv struct MultiChunkBody {
  chunks : Array[Bytes]
  mut idx : Int32
}

///|
impl @srv.BodyReader for MultiChunkBody with fn read_chunk(self) {
  if self.idx >= self.chunks.length() {
    return None
  }
  let c = self.chunks[self.idx]
  self.idx += 1
  Some(c)
}

///|
impl @srv.BodyReader for MultiChunkBody with fn read_all(self, max_len~) {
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
async fn run_mw_acceptance() -> Unit {
  // 1) BodyLimit across multi-chunk body: <= limit passes, > limit returns 413
  let limit_app = @srv.Router()
    .post("/upload", (req, sink) => {
      let all = req.body.read_all(max_len=1024)
      @srv.send_bytes(sink, @base.STATUS_OK, "application/octet-stream", all)
    })
    .layer(@mw.BodyLimit(5))

  let s_exact = @srv.MemSink()
  limit_app.handle(
    @srv.Request(@base.Post, "/upload").with_body(
      ({ chunks: [b"ab", b"cde"], idx: 0, } : MultiChunkBody),
    ),
    s_exact,
  )
  assert_eq(s_exact.status(), @base.STATUS_OK)
  assert_eq(s_exact.body_bytes(), b"abcde")

  let s_over = @srv.MemSink()
  limit_app.handle(
    @srv.Request(@base.Post, "/upload").with_body(
      ({ chunks: [b"abc", b"def"], idx: 0, } : MultiChunkBody),
    ),
    s_over,
  )
  assert_eq(s_over.status(), @base.STATUS_PAYLOAD_TOO_LARGE)

  // 2) Cors::Any, custom methods/headers/max_age, and fixed origin preflight
  let cors_any = @mw.Cors()
    .with_origin(@mw.CorsOrigin::Any)
    .with_methods("GET, POST")
    .with_headers("Content-Type, X-Api-Key")
    .with_max_age(3600)
    .wrap(
      @srv.FnService((_, sink) => @srv.send_text(sink, @base.STATUS_OK, "ok")),
    )

  let h_any = @base.Headers()
  h_any.set("Origin", "https://any.example")
  let s_preflight = @srv.MemSink()
  cors_any.handle(@srv.Request(@base.Options, "/x", headers=h_any), s_preflight)
  assert_eq(s_preflight.status(), @base.STATUS_NO_CONTENT)
  assert_eq(s_preflight.headers().get("access-control-allow-origin"), Some("*"))
  assert_eq(
    s_preflight.headers().get("access-control-allow-methods"),
    Some("GET, POST"),
  )
  assert_eq(
    s_preflight.headers().get("access-control-allow-headers"),
    Some("Content-Type, X-Api-Key"),
  )
  assert_eq(s_preflight.headers().get("access-control-max-age"), Some("3600"))

  // 3) RealIp + TraceLog integration
  let records : Array[@mw.TraceRecord] = []
  let traced_app = @srv.Router()
    .get("/whoami", (req, sink) => {
      assert_eq(req.attrs.get(@mw.real_ip_key), Some(@mw.real_ip_of(req)))
      @srv.send_text(sink, @base.STATUS_OK, @mw.real_ip_of(req))
    })
    .layer(@mw.TraceLog(on_log=r => records.push(r)))
    .layer(@mw.RealIp().with_trusted_proxies(["10.0.0.1"]))

  // Request without RealIp middleware falls back to req.peer_ip
  let bare_req = @srv.Request(@base.Get, "/bare", peer_ip="192.0.2.10")
  assert_eq(@mw.real_ip_of(bare_req), "192.0.2.10")

  let h_xff = @base.Headers()
  h_xff.set("X-Forwarded-For", "198.51.100.7, 10.0.0.1")
  let s_who = @srv.MemSink()
  traced_app.handle(
    @srv.Request(@base.Get, "/whoami", headers=h_xff, peer_ip="10.0.0.1"),
    s_who,
  )
  assert_eq(s_who.status(), @base.STATUS_OK)
  assert_eq(s_who.body_text(), "198.51.100.7")

  let s_404 = @srv.MemSink()
  traced_app.handle(@srv.Request(@base.Get, "/nope", peer_ip="10.0.0.9"), s_404)
  assert_eq(s_404.status(), @base.STATUS_NOT_FOUND)

  assert_eq(records.length(), 2)
  assert_eq(records[0].meth, "GET")
  assert_eq(records[0].path, "/whoami")
  assert_eq(records[0].status, @base.STATUS_OK)
  assert_true(records[0].duration_ms >= 0.0)
  assert_eq(records[1].path, "/nope")
  assert_eq(records[1].status, @base.STATUS_NOT_FOUND)
}

///|
test "mw acceptance via run_test" {
  @exec.run_test(() => run_mw_acceptance())
}
