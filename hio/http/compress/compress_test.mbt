///|
fn compressible_json(repeat : Int32) -> String {
  let sb = StringBuilder()
  sb.write_string("{\"items\":[")
  for i = 0; i < repeat; i = i + 1 {
    if i > 0 {
      sb.write_string(",")
    }
    sb.write_string("{\"id\":\{i},\"name\":\"hix_zstd\",\"ok\":true}")
  }
  sb.write_string("]}")
  sb.to_string()
}

///|
test "negotiate_zstd follows RFC 9110 q-values and wildcards" {
  let h1 = @base.Headers()
  assert_eq(@compress.negotiate_zstd(h1), false)

  h1.set("Accept-Encoding", "gzip, deflate, br, zstd")
  assert_eq(@compress.negotiate_zstd(h1), true)

  let h2 = @base.Headers()
  h2.set("Accept-Encoding", "zstd;q=0, *;q=0.8")
  assert_eq(@compress.negotiate_zstd(h2), false)

  let h3 = @base.Headers()
  h3.set("Accept-Encoding", "gzip;q=0.9, *;q=0.5")
  assert_eq(@compress.negotiate_zstd(h3), true)

  let h4 = @base.Headers()
  h4.set("Accept-Encoding", "identity;q=1.0, *;q=0.5")
  assert_eq(@compress.negotiate_zstd(h4), false)

  let h5 = @base.Headers()
  h5.append("Accept-Encoding", "gzip")
  h5.append("Accept-Encoding", "zstd;q=0.9")
  assert_eq(@compress.negotiate_zstd(h5), true)

  // Explicit higher identity q-value rejects zstd per RFC 9110 §12.5.3
  let h6 = @base.Headers()
  h6.set("Accept-Encoding", "identity;q=1.0, zstd;q=0.5")
  assert_eq(@compress.negotiate_zstd(h6), false)

  // Duplicate zstd with q=0 rejects zstd
  let h7 = @base.Headers()
  h7.set("Accept-Encoding", "zstd, zstd;q=0")
  assert_eq(@compress.negotiate_zstd(h7), false)
}

///|
test "Chrome window_log cap is strictly enforced even if user passes > 23" {
  let cfg : @compress.CompressConfig = {
    ..@compress.CompressConfig::default(),
    window_log: 27,
    stream_window_log: 26,
    max_req_window_log: 27,
  }
  assert_eq(cfg.effective_window_log(), @zstd_core.HTTP_ZSTD_MAX_WINDOW_LOG)
  assert_eq(
    cfg.effective_stream_window_log(),
    @zstd_core.HTTP_ZSTD_MAX_WINDOW_LOG,
  )
  assert_eq(
    cfg.effective_max_req_window_log(),
    @zstd_core.HTTP_ZSTD_MAX_WINDOW_LOG,
  )
}

///|
test "policy checks MIME exclusions, Vary merge, and ETag weakening" {
  let h = @base.Headers()
  h.set("Content-Type", "image/webp")
  assert_eq(@compress.is_head_eligible(Get, 200, h), false)

  h.set("Content-Type", "image/svg+xml; charset=utf-8")
  assert_eq(@compress.is_head_eligible(Get, 200, h), true)
  assert_eq(@compress.is_head_eligible(Head, 200, h), false)
  assert_eq(@compress.is_head_eligible(Get, 204, h), false)
  assert_eq(@compress.is_head_eligible(Get, 206, h), false)

  h.set("Cache-Control", "public, no-transform")
  assert_eq(@compress.is_head_eligible(Get, 200, h), false)

  let v = @base.Headers()
  v.set("Vary", "Origin")
  @compress.ensure_vary_accept_encoding(v)
  assert_eq(v.get("vary"), Some("Origin, Accept-Encoding"))
  @compress.ensure_vary_accept_encoding(v)
  assert_eq(v.get("vary"), Some("Origin, Accept-Encoding"))

  let e = @base.Headers()
  e.set("ETag", "\"v1\"")
  @compress.weaken_strong_etag(e)
  assert_eq(e.get("etag"), Some("W/\"v1\""))
  @compress.weaken_strong_etag(e)
  assert_eq(e.get("etag"), Some("W/\"v1\""))
}

///|
test "CompressLayer compresses buffered response with Chrome window cap and weak ETag" {
  @exec.run_test(() => {
    let text = compressible_json(60)
    let app = @srv.FnService(async fn(_req, sink) {
      let h = @base.Headers()
      h.set("Content-Type", "application/json; charset=utf-8")
      h.set("ETag", "\"abc123\"")
      @srv.send_bytes(
        sink,
        200,
        "application/json; charset=utf-8",
        @utf8.encode(text),
        headers=h,
      )
    })
    let wrapped = @srv.Layer::wrap(@compress.CompressLayer(), app)

    let h_req = @base.Headers()
    h_req.set("Accept-Encoding", "zstd, gzip")
    let sink = @srv.MemSink()
    wrapped.handle(@srv.Request(Get, "/api", headers=h_req), sink)

    assert_eq(sink.status(), 200)
    assert_eq(sink.headers().get("content-encoding"), Some("zstd"))
    assert_eq(sink.headers().get("vary"), Some("Accept-Encoding"))
    assert_eq(sink.headers().get("etag"), Some("W/\"abc123\""))

    let wire = sink.body_bytes()
    assert_true(wire.length() < @utf8.encode(text).length() / 3)
    let hdr = @zstd_core.parse_frame_header(wire)
    assert_true(
      hdr.window_size <= @zstd_core.HTTP_ZSTD_MAX_WINDOW_BYTES.to_int64(),
    )
    assert_eq(@zstd.decompress(wire), @utf8.encode(text))
  })
}

///|
test "CompressLayer streams sync-flushed zstd chunks immediately" {
  @exec.run_test(() => {
    let chunk1 = @utf8.encode(compressible_json(30))
    let chunk2 = @utf8.encode(compressible_json(40))
    let app = @srv.FnService(async fn(_req, sink) {
      let h = @base.Headers()
      h.set("Content-Type", "application/octet-stream")
      sink.send_head(200, h)
      let _ = sink.write_chunk(chunk1)
      let _ = sink.write_chunk(chunk2)
      sink.finish()
    })
    let wrapped = @srv.Layer::wrap(@compress.CompressLayer(), app)
    let h_req = @base.Headers()
    h_req.set("Accept-Encoding", "zstd")
    let sink = @srv.MemSink()
    wrapped.handle(@srv.Request(Post, "/hix/stream", headers=h_req), sink)

    assert_eq(sink.headers().get("content-encoding"), Some("zstd"))
    // Expect at least 2 flushed chunks (chunk1 sync-flushed + chunk2 sync-flushed + trailer)
    assert_true(sink.chunks().length() >= 2)
    let hdr = @zstd_core.parse_frame_header(sink.body_bytes())
    assert_true(hdr.window_size <= 65536L)
    let dec = @zstd.decompress(sink.body_bytes())
    let expected = FixedArray::make(chunk1.length() + chunk2.length(), b'\x00')
    expected.unsafe_blit(
      0,
      FixedArray::from_iter(chunk1.iter()),
      0,
      chunk1.length(),
    )
    expected.unsafe_blit(
      chunk1.length(),
      FixedArray::from_iter(chunk2.iter()),
      0,
      chunk2.length(),
    )
    assert_eq(dec, expected.unsafe_reinterpret_as_bytes())
  })
}

///|
test "CompressLayer decompresses zstd request body and rejects bombs / >8MiB window" {
  @exec.run_test(() => {
    let app = @srv.FnService(async fn(req, sink) {
      let body = req.body.read_all(max_len=1024 * 1024)
      @srv.send_bytes(sink, 200, "application/octet-stream", body)
    })
    let wrapped = @srv.Layer::wrap(
      @compress.CompressLayer(cfg={
        ..@compress.CompressConfig::default(),
        max_req_body_len: 4096,
      }),
      app,
    )

    let raw = @utf8.encode(compressible_json(25))
    let comp = @zstd.compress(raw)
    let h1 = @base.Headers()
    h1.set("Content-Encoding", "zstd")
    let s1 = @srv.MemSink()
    wrapped.handle(
      @srv.Request(Post, "/echo", headers=h1, body=@srv.BytesBody(comp)),
      s1,
    )
    assert_eq(s1.status(), 200)
    assert_eq(s1.body_bytes(), raw)

    // Window > 8 MiB (window_log = 24) -> 400
    let c24 = @zstd.Compressor::new(cfg={
      level: 3,
      window_log: 24,
      checksum: false,
      content_size_flag: false,
    }).compress(raw)
    let h2 = @base.Headers()
    h2.set("Content-Encoding", "zstd")
    let s2 = @srv.MemSink()
    wrapped.handle(
      @srv.Request(Post, "/echo", headers=h2, body=@srv.BytesBody(c24)),
      s2,
    )
    assert_eq(s2.status(), 400)

    // Decompression bomb > 4096 bytes -> 413
    let big_raw = FixedArray::make(8192, b'A').unsafe_reinterpret_as_bytes()
    let c_big = @zstd.compress(big_raw)
    let h3 = @base.Headers()
    h3.set("Content-Encoding", "zstd")
    let s3 = @srv.MemSink()
    wrapped.handle(
      @srv.Request(Post, "/echo", headers=h3, body=@srv.BytesBody(c_big)),
      s3,
    )
    assert_eq(s3.status(), 413)

    // Unsupported coding -> 415
    let h4 = @base.Headers()
    h4.set("Content-Encoding", "br")
    let s4 = @srv.MemSink()
    wrapped.handle(@srv.Request(Post, "/echo", headers=h4), s4)
    assert_eq(s4.status(), 415)

    // Empty request body with Content-Encoding: zstd -> 400
    let h5 = @base.Headers()
    h5.set("Content-Encoding", "zstd")
    let s5 = @srv.MemSink()
    wrapped.handle(
      @srv.Request(Post, "/echo", headers=h5, body=@srv.BytesBody(b"")),
      s5,
    )
    assert_eq(s5.status(), 400)

    // Multi-frame zip-bomb exceeding max_req_body_len -> 413
    let part = @zstd.compress(
      FixedArray::make(2500, b'B').unsafe_reinterpret_as_bytes(),
      window_log=16,
    )
    let bomb = FixedArray::make(part.length() * 2, b'\x00')
    let p_arr = FixedArray::from_iter(part.iter())
    bomb.unsafe_blit(0, p_arr, 0, part.length())
    bomb.unsafe_blit(part.length(), p_arr, 0, part.length())
    let h6 = @base.Headers()
    h6.set("Content-Encoding", "zstd")
    let s6 = @srv.MemSink()
    wrapped.handle(
      @srv.Request(
        Post,
        "/echo",
        headers=h6,
        body=@srv.BytesBody(bomb.unsafe_reinterpret_as_bytes()),
      ),
      s6,
    )
    assert_eq(s6.status(), 413)
  })
}

///|
test "CompressLayer preserves multiple Vary headers, strips Accept-Ranges, handles HEAD, and streams >64KiB" {
  @exec.run_test(() => {
    // 1. Multiple Vary headers preserved & Accept-Ranges stripped on compressed response
    let text = @utf8.encode(compressible_json(60))
    let app = @srv.FnService(async fn(_req, sink) {
      let h = @base.Headers()
      h.append("Vary", "Origin")
      h.append("Vary", "Accept-Language")
      h.set("Accept-Ranges", "bytes")
      @srv.send_bytes(
        sink,
        200,
        "application/json; charset=utf-8",
        text,
        headers=h,
      )
    })
    let wrapped = @srv.Layer::wrap(@compress.CompressLayer(), app)

    let h_get = @base.Headers()
    h_get.set("Accept-Encoding", "zstd")
    let s_get = @srv.MemSink()
    wrapped.handle(@srv.Request(Get, "/doc", headers=h_get), s_get)
    assert_eq(s_get.headers().get("content-encoding"), Some("zstd"))
    assert_eq(s_get.headers().has("accept-ranges"), false)
    let varies = s_get.headers().get_all("vary")
    assert_eq(varies, ["Origin", "Accept-Language", "Accept-Encoding"])
    assert_eq(@zstd.decompress(s_get.body_bytes()), text)

    // 2. HEAD preserves Vary: Accept-Encoding without compressing or setting Content-Encoding
    let s_head = @srv.MemSink()
    wrapped.handle(@srv.Request(Head, "/doc", headers=h_get), s_head)
    assert_eq(s_head.headers().has("content-encoding"), false)
    assert_eq(s_head.headers().get_all("vary"), [
      "Origin", "Accept-Language", "Accept-Encoding",
    ])

    // 3. Streaming single chunk > 64 KiB (default stream_window_log = 16 -> 64 KiB)
    let big_chunk = @utf8.encode(compressible_json(2200))
    assert_true(big_chunk.length() > 70_000)
    let stream_app = @srv.FnService(async fn(_req, sink) {
      let h = @base.Headers()
      h.set("Content-Type", "application/json")
      h.set("Accept-Ranges", "bytes")
      sink.send_head(200, h)
      let _ = sink.write_chunk(big_chunk)
      sink.finish()
    })
    let s_stream = @srv.MemSink()
    @srv.Layer::wrap(@compress.CompressLayer(), stream_app).handle(
      @srv.Request(Get, "/big", headers=h_get),
      s_stream,
    )
    assert_eq(s_stream.headers().has("accept-ranges"), false)
    assert_eq(@zstd.decompress(s_stream.body_bytes()), big_chunk)
  })
}

///|
test "explicit exclusions apply even when compression would increase size" {
  @exec.run_test(() => {
    let wrapped = @srv.Layer::wrap(
      @compress.CompressLayer(),
      @srv.FnService((_, sink) => @srv.send_text(sink, 200, "tiny")),
    )
    for ae in ["identity;q=0, zstd", "*;q=0, zstd;q=0.5"] {
      let h = @base.Headers::from_array([("accept-encoding", ae)])
      let sink = @srv.MemSink()
      wrapped.handle(@srv.Request(Get, "/", headers=h), sink)
      assert_eq(sink.headers().get("content-encoding"), Some("zstd"))
      assert_eq(@zstd.decompress(sink.body_bytes()), b"tiny")
    }
    for ae in ["*;q=0", "zstd;q=0, identity;q=0, *;q=1"] {
      let h = @base.Headers::from_array([("accept-encoding", ae)])
      let sink = @srv.MemSink()
      wrapped.handle(@srv.Request(Get, "/", headers=h), sink)
      assert_eq(sink.status(), 406)
      assert_true(sink.body_bytes().is_empty())
      assert_eq(sink.headers().get("vary"), Some("Accept-Encoding"))
    }
    let h = @base.Headers::from_array([("accept-encoding", "zstd;q=oops, *")])
    assert_true(!@compress.negotiate_zstd(h))
  })
}

///|
test "returning from handler finishes compressed stream before protocol auto-finish" {
  @exec.run_test(() => {
    let app = @srv.FnService(async fn(_, sink) {
      sink.send_head(200, @base.Headers())
      ignore(sink.write_chunk(b"streamed"))
    })
    let wrapped = @srv.Layer::wrap(@compress.CompressLayer(), app)
    for ae in ["zstd", "identity", "*;q=0", "zstd"] {
      let sink = @srv.MemSink()
      let h = @base.Headers::from_array([("accept-encoding", ae)])
      wrapped.handle(@srv.Request(Get, "/", headers=h), sink)
      match ae {
        "zstd" => {
          assert_true(sink.is_finished())
          assert_eq(@zstd.decompress(sink.body_bytes()), b"streamed")
        }
        "identity" => assert_eq(sink.body_bytes(), b"streamed")
        _ => {
          assert_eq(sink.status(), 406)
          assert_true(sink.body_bytes().is_empty())
        }
      }
    }
  })
}

///|
test "compressed buffered chunks preserve explicit transfer framing" {
  @exec.run_test(() => {
    let data = Bytes::make(8192, 0xab)
    let app = @srv.FnService(async fn(_, sink) {
      let h = @base.Headers::from_array([("Transfer-Encoding", "chunked")])
      sink.send_full(200, h, data)
    })
    let h = @base.Headers::from_array([("Accept-Encoding", "zstd")])
    let sink = @srv.MemSink()
    @srv.Layer::wrap(@compress.CompressLayer(), app).handle(
      @srv.Request(Get, "/", headers=h),
      sink,
    )
    assert_eq(sink.headers().get("transfer-encoding"), Some("chunked"))
    assert_true(!sink.headers().has("content-length"))
    assert_eq(@zstd.decompress(sink.body_bytes()), data)
  })
}

///|
test "implicit response and send_full after streaming use one coding and finish once" {
  @exec.run_test(() => {
    let app = @srv.FnService(async fn(_, sink) {
      ignore(sink.write_chunk(b"\x00a"))
      sink.send_full(201, @base.Headers(), b"\xffb")
      sink.finish()
    })
    let svc = @srv.Layer::wrap(@compress.CompressLayer(), app)
    for ae in ["zstd", "identity", "*;q=0"] {
      let h = @base.Headers::from_array([("Accept-Encoding", ae)])
      let sink = @srv.MemSink()
      svc.handle(@srv.Request(Get, "/", headers=h), sink)
      assert_true(sink.is_finished())
      if ae == "*;q=0" {
        assert_eq(sink.status(), 406)
        assert_true(sink.body_bytes().is_empty())
      } else {
        assert_eq(sink.status(), 200)
        let body = if ae == "zstd" {
          @zstd.decompress(sink.body_bytes())
        } else {
          sink.body_bytes()
        }
        assert_eq(body, b"\x00a\xffb")
      }
    }
  })
}

///|
test "a second response head cannot replace an active zstd stream" {
  @exec.run_test(() => {
    let app = @srv.FnService(async fn(_, sink) {
      sink.send_head(200, @base.Headers())
      ignore(sink.write_chunk(b"one"))
      sink.send_head(201, @base.Headers())
      sink.send_full(200, @base.Headers(), b"two")
    })
    let h = @base.Headers::from_array([("Accept-Encoding", "zstd")])
    let sink = @srv.MemSink()
    @srv.Layer::wrap(@compress.CompressLayer(), app).handle(
      @srv.Request(Get, "/", headers=h),
      sink,
    )
    assert_eq(sink.status(), 200)
    assert_eq(@zstd.decompress(sink.body_bytes()), b"onetwo")
  })
}

///|
test "negotiation handles decimal boundaries and malformed explicit weights" {
  let h = @base.Headers()
  for q in ["1", "1.", "1.000", "0.001", "0.97"] {
    h.set("Accept-Encoding", " , ZSTD ; Q = \{q}\t,")
    assert_true(@compress.negotiate_zstd(h))
  }
  for q in ["", "0", "0.", "0.000", "0.0001", ".5", "2", "1.001", "1;q=1"] {
    h.set("Accept-Encoding", "*, zstd;q=\{q}")
    assert_true(!@compress.negotiate_zstd(h))
  }
  h.append("Vary", "Origin")
  h.append("Vary", "User-Agent, *")
  @compress.ensure_vary_accept_encoding(h)
  assert_eq(h.get_all("vary"), ["Origin", "User-Agent, *"])
}

///|
test "ordered coding API and bounded request decoding agree across fields" {
  @exec.run_test(() => {
    let h = @base.Headers::from_array([
      ("Content-Encoding", "identity, zstd"),
      ("Content-Encoding", "ZSTD"),
      ("Transfer-Encoding", "chunked"),
    ])
    assert_true(
      @compress.parse_request_codings(h, max_layers=3) is [Identity, Zstd, Zstd],
    )
    assert_true(
      @compress.parse_request_codings(h) is [Identity, Zstd, Zstd, Unsupported],
    )
    let app = @srv.FnService(async fn(req, sink) {
      assert_true(!req.headers.has("transfer-encoding"))
      assert_true(!req.headers.has("content-encoding"))
      assert_eq(req.headers.get("content-length"), Some("3"))
      @srv.send_bytes(
        sink,
        200,
        "application/octet-stream",
        req.body.read_all(max_len=3),
      )
    })
    let payload = @zstd.compress(@zstd.compress(b"a\x00b"))
    for limit in [2, 3] {
      let layer = @compress.CompressLayer(cfg={
        ..@compress.CompressConfig::default(),
        max_req_layers: limit,
      })
      let req = @srv.Request(
        Post,
        "/",
        headers=h.clone(),
        body=@srv.BytesBody(payload),
      )
      let sink = @srv.MemSink()
      @srv.Layer::wrap(layer, app).handle(req, sink)
      if limit == 2 {
        assert_eq(sink.status(), 415)
      } else {
        assert_eq(sink.status(), 200)
        assert_eq(sink.body_bytes(), b"a\x00b")
      }
    }
  })
}

///|
test "streamed zstd input validates EOF and resets the decoder before reuse" {
  @exec.run_test(() => {
    let svc = @srv.Layer::wrap(
      @compress.CompressLayer(cfg={
        ..@compress.CompressConfig::default(),
        stream_req_decompress: true,
      }),
      @srv.FnService(async fn(req, sink) {
        assert_true(!req.headers.has("content-length"))
        assert_true(!req.headers.has("content-encoding"))
        let data = req.body.read_all(max_len=4096)
        sink.send_full(200, @base.Headers(), data)
      }),
    )
    let raw = Bytes::make(4096, 0xef)
    let wire = @zstd.compress(raw)
    let truncated = wire[:wire.length() - 1].to_owned()
    for data in [truncated, wire, b"", wire] {
      let headers = @base.Headers::from_array([
        ("Content-Encoding", "zstd"),
        ("Content-Length", data.length().to_string()),
      ])
      let sink = @srv.MemSink()
      svc.handle(
        @srv.Request(Post, "/", headers~, body=@srv.BytesBody(data)),
        sink,
      )
      if data == wire {
        assert_eq(sink.status(), 200)
        assert_eq(sink.body_bytes(), raw)
      } else {
        assert_eq(sink.status(), 400)
      }
    }
  })
}
