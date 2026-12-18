///|
fn make_compress_payload(repeat : Int32) -> Bytes {
  let sb = StringBuilder()
  sb.write_string("{\"entries\":[")
  for i = 0; i < repeat; i = i + 1 {
    if i > 0 {
      sb.write_string(",")
    }
    sb.write_string("{\"k\":\{i},\"v\":\"acceptance-payload\"}")
  }
  sb.write_string("]}")
  @utf8.encode(sb.to_string())
}

///|
test "hio/http/compress negotiation, Vary merge, ETag weakening, and skip policy" {
  // Accept-Encoding negotiation
  let cases : Array[(String, Bool)] = [
    ("zstd", true),
    ("gzip, zstd;q=0.8", true),
    ("zstd;q=0.8, identity;q=0.5", true),
    ("*;q=0.5", true),
    ("zstd;q=0", false),
    ("zstd;q=0, *;q=0.9", false),
    ("identity;q=1.0, zstd;q=0.5", false),
    ("identity", false),
    ("gzip, br", false),
  ]
  for c in cases {
    let h = @base.Headers()
    h.set("Accept-Encoding", c.0)
    assert_eq(@compress.negotiate_zstd(h), c.1)
  }

  // Vary merging idempotency
  let v1 = @base.Headers()
  @compress.ensure_vary_accept_encoding(v1)
  assert_eq(v1.get("vary"), Some("Accept-Encoding"))

  let v2 = @base.Headers()
  v2.set("Vary", "Origin, accept-encoding")
  @compress.ensure_vary_accept_encoding(v2)
  assert_eq(v2.get_all("vary"), ["Origin, accept-encoding"])

  let v3 = @base.Headers()
  v3.set("Vary", "*")
  @compress.ensure_vary_accept_encoding(v3)
  assert_eq(v3.get("vary"), Some("*"))

  let v4 = @base.Headers()
  v4.append("Vary", "Origin")
  v4.append("Vary", "Accept-Language")
  @compress.ensure_vary_accept_encoding(v4)
  assert_eq(v4.get_all("vary"), ["Origin", "Accept-Language", "Accept-Encoding"])

  // ETag weakening (strong weakened, weak untouched)
  let e1 = @base.Headers()
  e1.set("ETag", "\"strong-1\"")
  @compress.weaken_strong_etag(e1)
  assert_eq(e1.get("etag"), Some("W/\"strong-1\""))
  @compress.weaken_strong_etag(e1)
  assert_eq(e1.get("etag"), Some("W/\"strong-1\""))

  // Policy eligibility: HEAD, 204/206/304, Content-Encoding, Content-Range, no-transform, MIME
  let h_svg = @base.Headers()
  h_svg.set("Content-Type", "image/svg+xml")
  assert_true(@compress.is_head_eligible(Get, 200, h_svg))
  assert_true(!@compress.is_head_eligible(Head, 200, h_svg))
  assert_true(!@compress.is_head_eligible(Get, 204, h_svg))
  assert_true(!@compress.is_head_eligible(Get, 206, h_svg))
  assert_true(!@compress.is_head_eligible(Get, 304, h_svg))

  for
    mime in [
      "image/png", "audio/mpeg", "video/mp4", "font/woff2", "application/zstd", "application/pdf",
    ] {
    let hm = @base.Headers()
    hm.set("Content-Type", mime)
    assert_true(!@compress.is_head_eligible(Get, 200, hm))
  }

  let h_nt = @base.Headers()
  h_nt.set("Content-Type", "application/json")
  h_nt.set("Cache-Control", "max-age=60, no-transform")
  assert_true(!@compress.is_head_eligible(Get, 200, h_nt))

  let h_cr = @base.Headers()
  h_cr.set("Content-Type", "text/plain")
  h_cr.set("Content-Range", "bytes 0-10/20")
  assert_true(!@compress.is_head_eligible(Get, 200, h_cr))
}

///|
test "hio/http/compress CompressLayer zstd negotiation, skip policies, and request decompression" {
  @exec.run_test(() => {
    let big_payload = make_compress_payload(60)
    let small_payload = b"tiny"
    let app = @srv.Router()
      .get("/big", (_, sink) => {
        let h = @base.Headers()
        h.set("ETag", "\"big-v1\"")
        h.set("Vary", "Origin")
        @srv.send_bytes(
          sink,
          @base.STATUS_OK,
          "application/json",
          big_payload,
          headers=h,
        )
      })
      .route(
        @base.Head,
        "/big",
        @srv.FnService((_, sink) => {
          let h = @base.Headers()
          h.set("ETag", "\"big-v1\"")
          @srv.send_bytes(
            sink,
            @base.STATUS_OK,
            "application/json",
            big_payload,
            headers=h,
          )
        }),
      )
      .get("/small", (_, sink) => {
        let h = @base.Headers()
        h.set("ETag", "\"small-v1\"")
        @srv.send_bytes(
          sink,
          @base.STATUS_OK,
          "text/plain",
          small_payload,
          headers=h,
        )
      })
      .post("/echo", (req, sink) => {
        assert_eq(req.headers.get("content-encoding"), None)
        let body = req.body.read_all(max_len=1024 * 1024)
        @srv.send_bytes(sink, @base.STATUS_OK, "application/octet-stream", body)
      })

    let wrapped = @srv.Layer::wrap(@compress.CompressLayer(), app)

    // 1) Accept-Encoding: zstd compresses, merges Vary, and weakens ETag
    let h_zstd = @base.Headers()
    h_zstd.set("Accept-Encoding", "zstd")
    let s1 = @srv.MemSink()
    wrapped.handle(@srv.Request(@base.Get, "/big", headers=h_zstd), s1)
    assert_eq(s1.status(), @base.STATUS_OK)
    assert_eq(s1.headers().get("content-encoding"), Some("zstd"))
    assert_eq(s1.headers().get("vary"), Some("Origin, Accept-Encoding"))
    assert_eq(s1.headers().get("etag"), Some("W/\"big-v1\""))
    assert_eq(@zstd.decompress(s1.body_bytes()), big_payload)

    // 2) Accept-Encoding: identity or zstd;q=0 skips compression, keeps strong ETag, adds Vary
    for ae in ["identity", "zstd;q=0"] {
      let h_id = @base.Headers()
      h_id.set("Accept-Encoding", ae)
      let s_id = @srv.MemSink()
      wrapped.handle(@srv.Request(@base.Get, "/big", headers=h_id), s_id)
      assert_eq(s_id.headers().get("content-encoding"), None)
      assert_eq(s_id.headers().get("vary"), Some("Origin, Accept-Encoding"))
      assert_eq(s_id.headers().get("etag"), Some("\"big-v1\""))
      assert_eq(s_id.body_bytes(), big_payload)
    }

    // 3) Small body (< min_len) skips compression even with Accept-Encoding: zstd
    let s_small = @srv.MemSink()
    wrapped.handle(@srv.Request(@base.Get, "/small", headers=h_zstd), s_small)
    assert_eq(s_small.headers().get("content-encoding"), None)
    assert_eq(s_small.headers().get("vary"), Some("Accept-Encoding"))
    assert_eq(s_small.headers().get("etag"), Some("\"small-v1\""))
    assert_eq(s_small.body_bytes(), small_payload)

    // 4) HEAD request skips compression while preserving Vary: Accept-Encoding
    let s_head = @srv.MemSink()
    wrapped.handle(@srv.Request(@base.Head, "/big", headers=h_zstd), s_head)
    assert_eq(s_head.headers().get("content-encoding"), None)
    assert_eq(s_head.headers().get("vary"), Some("Accept-Encoding"))

    // 5) Request decompression: identity, zstd chain + empty zstd 400 + disabled passthrough
    let raw_req = make_compress_payload(25)
    let comp_req = @zstd.compress(raw_req)
    let h_req = @base.Headers()
    h_req.set("Content-Encoding", "identity, zstd")
    let s_echo = @srv.MemSink()
    wrapped.handle(
      @srv.Request(
        @base.Post,
        "/echo",
        headers=h_req,
        body=@srv.BytesBody(comp_req),
      ),
      s_echo,
    )
    assert_eq(s_echo.status(), @base.STATUS_OK)
    assert_eq(s_echo.body_bytes(), raw_req)

    let h_empty = @base.Headers()
    h_empty.set("Content-Encoding", "zstd")
    let s_empty = @srv.MemSink()
    wrapped.handle(@srv.Request(@base.Post, "/echo", headers=h_empty), s_empty)
    assert_eq(s_empty.status(), @base.STATUS_BAD_REQUEST)

    // Disabled CompressLayer passes compressed body through untouched
    let passthrough = @srv.Layer::wrap(
      @compress.CompressLayer(cfg={
        ..@compress.CompressConfig::default(),
        enabled: false,
      }),
      @srv.FnService((req, sink) => {
        let b = req.body.read_all(max_len=1024 * 1024)
        @srv.send_bytes(sink, @base.STATUS_OK, "application/octet-stream", b)
      }),
    )
    let h_pt = @base.Headers()
    h_pt.set("Content-Encoding", "zstd")
    h_pt.set("Accept-Encoding", "zstd")
    let s_pt = @srv.MemSink()
    passthrough.handle(
      @srv.Request(
        @base.Post,
        "/echo",
        headers=h_pt,
        body=@srv.BytesBody(comp_req),
      ),
      s_pt,
    )
    assert_eq(s_pt.headers().get("content-encoding"), None)
    assert_eq(s_pt.body_bytes(), comp_req)
  })
}
