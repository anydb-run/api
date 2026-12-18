///|
test "bench shared H2 and H3 request fields" (b : @bench.T) {
  let fields = [
    (":method", "POST"),
    (":path", "/stream?v=1"),
    (":authority", "test"),
    (":scheme", "https"),
    ("accept-encoding", "gzip, br, zstd"),
    ("content-type", "application/octet-stream"),
    ("content-length", "4096"),
    ("user-agent", "mobile"),
    ("cookie", "id=a"),
  ]
  b.bench(name="request", () => {
    b.keep(request(fields, "::1", _ => None) catch { _ => abort("request") })
  })
}

///|
test "pseudo-fields, duplicate lengths and cookies share validation" {
  let fields = [
    (":scheme", "https"),
    (":method", "GET"),
    (":path", "/x?a=1"),
    ("host", "www.example.com"),
    ("te", "Trailers"),
    ("cookie", "id=1"),
    ("cookie", "lang=en"),
    ("content-length", "0"),
  ]
  let r = request(fields, "", _ => None)
  assert_eq(r.host, "www.example.com")
  assert_eq(r.path, "/x")
  assert_eq(r.query, "a=1")
  assert_eq(r.headers.get_all("cookie"), ["id=1; lang=en"])
  for
    extra in [
      ("content-length", "0"),
      ("host", "www.example.com"),
      (":authority", "www.example.com"),
      ("x-UPPER", ""),
    ] {
    fields.push(extra)
    assert_true(
      (Some(request(fields, "", _ => None)) catch { _ => None }) is None,
    )
    ignore(fields.pop())
  }
}
