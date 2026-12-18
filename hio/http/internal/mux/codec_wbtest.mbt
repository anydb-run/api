///|
test "RFC 7541 C.4 Huffman request and connection-local table" {
  let d = Decoder::new(h3=false)
  let fields = d.decode(
    b"\x82\x87\x84\x41\x8c\xf1\xe3\xc2\xe5\xf2\x3a\x6b\xa0\xab\x90\xf4\xff", 1024,
    8,
  )
  let r = request(fields, "127.0.0.1", _ => None)
  assert_eq(r.host, "www.example.com")
  assert_eq(r.path, "/")
  assert_eq(d.decode(b"\xbe", 1024, 1), [(":authority", "www.example.com")])
  assert_true(
    (Some(Decoder::new(h3=false).decode(b"\xbe", 1024, 1)) catch { _ => None })
    is None,
  )
  assert_true(
    (Some(d.decode(b"\x20\xbe", 1024, 1)) catch { _ => None }) is None,
  )
}

///|
test "QPACK static and literal fields enter the same service" {
  let d = Decoder::new(h3=true)
  let fields = d.decode(
    b"\x00\x00\xd1\xd7\xc1\x50\x04test\x5f\x10\x04zstd", 1024, 8,
  )
  let r = request(fields, "::1", _ => None)
  assert_eq(r.headers.get("accept-encoding"), Some("zstd"))
  assert_eq(r.host, "test")
  assert_eq(r.peer_ip, "::1")
  assert_eq(encode(200, @base.Headers(), true), b"\x00\x00\xd9")
  assert_eq(encode(200, @base.Headers(), false), b"\x88")
  for
    raw in [b"\x01\x00", b"\x00\x00\x80", b"\x00\x00\xff", b"\x00\x00\xc1\xc1"] {
    assert_true((Some(d.decode(raw, 128, 1)) catch { _ => None }) is None)
  }
}

///|
test "reject malformed fields, invalid padding and decoded size overflow" {
  for bytes in [b"\xff", b"\xff\xff\xff\xff", b"\x00"] {
    assert_true((Some(unhuffman(bytes)) catch { _ => None }) is None)
  }
  let d = Decoder::new(h3=false)
  assert_true((Some(d.decode(b"\x82", 40, 3)) catch { _ => None }) is None)
  for
    extra in [
      (":path", "/"),
      ("connection", "close"),
      ("te", "chunked"),
      ("Bad", "value"),
      ("bad", "x\r\ny"),
      ("host", "other"),
      ("content-length", "-1"),
    ] {
    let fields = [
      (":method", "GET"),
      (":scheme", "https"),
      (":path", "/"),
      (":authority", "test"),
      extra,
    ]
    assert_true(
      (Some(request(fields, "", _ => None)) catch { _ => None }) is None,
    )
  }
}

///|
test "H2 and H3 refuse duplicate Early-Data fields before buffering the body" {
  let fields = [
    (":method", "GET"),
    (":path", "/"),
    (":scheme", "https"),
    (":authority", "test"),
  ]
  let expected = @base.Headers()
  expected.set("Content-Length", "0")
  for h3 in [false, true] {
    assert_true(read_head(fields, "::1", _ => None, h3~) is Ok(_))
    let marked = fields + [("early-data", "1"), ("early-data", "0")]
    guard read_head(marked, "::1", _ => None, h3~) is Err(reply) else {
      fail("expected 425")
    }
    assert_eq(reply, encode(425, expected, h3))
  }
}
