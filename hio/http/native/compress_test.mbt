///|
fn native_test_json(n : Int32) -> String {
  let sb = StringBuilder()
  sb.write_string("{\"data\":[")
  for i = 0; i < n; i = i + 1 {
    if i > 0 {
      sb.write_string(",")
    }
    sb.write_string("{\"id\":\{i},\"service\":\"hio-native\",\"zstd\":true}")
  }
  sb.write_string("]}")
  sb.to_string()
}

///|
fn parse_int_radix(s : StringView, radix : Int32) -> Int32 {
  let mut acc = 0
  for ch in s {
    let d = if ch >= '0' && ch <= '9' {
      ch.to_int() - '0'.to_int()
    } else if radix == 16 && ch >= 'a' && ch <= 'f' {
      10 + (ch.to_int() - 'a'.to_int())
    } else if radix == 16 && ch >= 'A' && ch <= 'F' {
      10 + (ch.to_int() - 'A'.to_int())
    } else {
      break
    }
    acc = acc * radix + d
  }
  acc
}

///|
async fn compress_h1_request(
  port : Int32,
  method_str : String,
  path : String,
  headers : Array[(String, String)],
  body : Bytes,
) -> (Int32, @base.Headers, Bytes) {
  let req = StringBuilder()
  req.write_string(
    "\{method_str} \{path} HTTP/1.1\r\nHost: 127.0.0.1\r\nConnection: close\r\n",
  )
  for h in headers {
    req.write_string("\{h.0}: \{h.1}\r\n")
  }
  if !body.is_empty() {
    req.write_string("Content-Length: \{body.length()}\r\n")
  }
  req.write_string("\r\n")
  let raw = native_request(port, @utf8.encode(req.to_string()) + body)
  guard @simd.find_crlf2(raw) is Some(split) else {
    fail("missing CRLFCRLF in HTTP response")
  }
  let head_str = @utf8.decode(raw[:split])
  let hdrs = @base.Headers()
  let mut status = 0
  let mut first = true
  for line in head_str.split("\r\n") {
    if first {
      first = false
      let parts = line.split(" ").collect()
      guard parts.length() >= 2 else { fail("bad status line: \{line}") }
      status = parse_int_radix(parts[1], 10)
    } else if line.find(":") is Some(idx) {
      let name = line[:idx].to_owned()
      let val = line[idx + 1:].trim().to_owned()
      hdrs.set(name, val)
    }
  }
  let resp_body = raw[split + 4:].to_owned()
  (status, hdrs, resp_body)
}

///|
test "native Server serves Chrome-safe zstd responses and decodes zstd request bodies" {
  @sys.run(() => {
    let router = @srv.Router()
      .get("/json", async fn(_req, sink) {
        let h = @base.Headers()
        h.set("ETag", "\"n1\"")
        @srv.send_json(sink, 200, native_test_json(50), headers=h)
      })
      .get("/stream", async fn(_req, sink) {
        let h = @base.Headers()
        h.set("Content-Type", "application/octet-stream")
        sink.send_head(200, h)
        let c1 = @utf8.encode(native_test_json(20))
        let c2 = @utf8.encode(native_test_json(25))
        let _ = sink.write_chunk(c1)
        let _ = sink.write_chunk(c2)
        sink.finish()
      })
      .post("/echo", async fn(req, sink) {
        let body = req.body.read_all(max_len=1024 * 1024)
        @srv.send_bytes(sink, 200, "application/octet-stream", body)
      })

    let shutdown = @native.DrainTracker()
    let ready : @exec.Waiter[Int32] = @exec.Waiter()
    @exec.with_task_group(tg => {
      tg.spawn_bg(() => {
        @native.Server::serve_addr("127.0.0.1", 0, router, shutdown~, on_ready=p => {
          ready.resolve(p)
        })
      })
      let port = ready.wait()

      // 1. Buffered GET with Accept-Encoding: zstd
      let (code1, hdrs1, wire1) = compress_h1_request(
        port,
        "GET",
        "/json",
        [("Accept-Encoding", "zstd, gzip")],
        b"",
      )
      assert_eq(code1, 200)
      assert_eq(hdrs1.get("content-encoding"), Some("zstd"))
      assert_eq(hdrs1.get("vary"), Some("Accept-Encoding"))
      assert_eq(hdrs1.get("etag"), Some("W/\"n1\""))
      let hdr1 = @zstd_core.parse_frame_header(wire1)
      assert_true(
        hdr1.window_size <= @zstd_core.HTTP_ZSTD_MAX_WINDOW_BYTES.to_int64(),
      )
      assert_eq(@zstd.decompress(wire1), @utf8.encode(native_test_json(50)))

      // 2. Streaming GET with Accept-Encoding: zstd
      let (code2, hdrs2, body2) = compress_h1_request(
        port,
        "GET",
        "/stream",
        [("Accept-Encoding", "zstd")],
        b"",
      )
      assert_eq(code2, 200)
      assert_eq(hdrs2.get("content-encoding"), Some("zstd"))
      assert_eq(hdrs2.get("transfer-encoding"), Some("chunked"))
      let dec = Buffer()
      let mut pos = 0
      for ;; {
        guard @simd.find_crlf(body2[pos:]) is Some(n) && n > 0 else {
          fail("missing HTTP chunk length")
        }
        let sz = parse_int_radix(@utf8.decode(body2[pos:pos + n]), 16)
        pos += n + 2
        guard sz >= 0 && sz <= body2.length() - pos - 2 else {
          fail("incomplete HTTP chunk")
        }
        dec.write_bytesview(body2[pos:pos + sz])
        pos += sz
        assert_eq(body2[pos:pos + 2].to_owned(), b"\r\n")
        pos += 2
        if sz == 0 {
          break
        }
      }
      assert_eq(pos, body2.length())
      let wire2 = dec.to_bytes()
      let hdr2 = @zstd_core.parse_frame_header(wire2)
      assert_true(hdr2.window_size <= 65536L)
      let expected2 = @utf8.encode(native_test_json(20)) +
        @utf8.encode(native_test_json(25))
      assert_eq(@zstd.decompress(wire2), expected2)

      // 3. POST with Content-Encoding: zstd request body + Accept-Encoding: zstd response
      let raw_req = @utf8.encode(native_test_json(45))
      let comp_req = @zstd.compress(raw_req)
      let (code3, hdrs3, wire3) = compress_h1_request(
        port,
        "POST",
        "/echo",
        [("Content-Encoding", "zstd"), ("Accept-Encoding", "zstd")],
        comp_req,
      )
      assert_eq(code3, 200)
      assert_eq(hdrs3.get("content-encoding"), Some("zstd"))
      assert_eq(@zstd.decompress(wire3), raw_req)

      shutdown.trigger()
    })
  })
}
