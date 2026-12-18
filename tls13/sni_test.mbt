///|
test "SNI is a bounded, normalized ASCII hostname" {
  assert_eq(@tls13.normalize_sni("LOCALhost"), Some("localhost"))
  assert_eq(
    @tls13.normalize_sni("Xn--FsQ.1-Test.Example"),
    Some("xn--fsq.1-test.example"),
  )
  let label = "a".repeat(63)
  let longest = (label + ".").repeat(3) + "b".repeat(61)
  assert_eq(@tls13.normalize_sni(longest), Some(longest))
  for
    name in [
      "",
      ".",
      ".host",
      "a..b",
      "host.",
      "foo-.bar",
      "-foo.bar",
      "foo.-bar",
      "a_b",
      "a/b",
      "a\\b",
      "a:b",
      "../host",
      "*.host",
      "a\u0000b",
      "例子.test",
      "127.0.0.1",
      "127.1",
      "::1",
      "[::1]",
      "host:443",
      label + "x.test",
      longest + "x",
    ] {
    assert_true(@tls13.normalize_sni(name) is None)
  }
}

///|
fn feed_record(server : @tls13.Session, body : BytesView) -> Unit raise {
  let n = body.length()
  let header = Bytes::from_array([
    b'\x16',
    b'\x03',
    b'\x03',
    (n >> 8).to_byte(),
    n.to_byte(),
  ])
  assert_true(server.feed(header))
  assert_true(server.feed(body))
}

///|
test "dynamic server resumes the original fragmented ClientHello exactly once" {
  let pem = "_build/tls13-sni.pem"
  let key = "_build/tls13-sni.key"
  assert_true(@tls13.generate_test_cert(pem, key, "localhost"))
  let selected = @tls13.ServerContext::new()
  assert_false(selected.is_dynamic())
  assert_true(selected.load_files(pem, key))
  let router = @tls13.ServerContext::sni()
  assert_true(router.is_dynamic())
  assert_false(router.load_files(pem, key))
  let server = router.accept_loaded().unwrap()
  let client = @tls13.Session::client("localhost", sni="LocalHost", ca_pem=pem).unwrap()
  defer client.close()
  defer server.close()
  let hello = client.take_output()
  feed_record(server, hello[5:64])
  assert_true(server.handshake() is NeedInput)
  assert_false(server.select_certificate(selected))
  feed_record(server, hello[64:])
  assert_true(server.feed(b"\x14\x03\x03\x00\x01\x01"))
  assert_true(server.handshake() is NeedCertificate("localhost"))
  assert_true(server.handshake() is NeedCertificate("localhost"))
  assert_true(server.take_output().is_empty())
  assert_true(server.select_certificate(selected))
  assert_false(server.select_certificate(selected))
  assert_true(server.handshake() is NeedOutput)
  assert_true(client.feed(server.take_output()))
  assert_true(client.handshake() is NeedOutput)
  assert_true(server.feed(client.take_output()))
  assert_true(server.handshake() is Connected)
  assert_true(client.handshake() is Connected)
  assert_true(server.is_hybrid())
  assert_false(server.select_certificate(selected))
}

///|
test "missing or invalid SNI never reaches the certificate resolver" {
  let router = @tls13.ServerContext::sni()
  for name in ["", "127.0.0.1", "a..b", "../x", "a".repeat(254)] {
    let server = router.accept_loaded().unwrap()
    let client = @tls13.Session::client("localhost", sni=name, verify=false).unwrap()
    defer server.close()
    defer client.close()
    assert_true(server.feed(client.take_output()))
    assert_true(server.handshake() is Failed)
    assert_true(server.take_output().is_empty())
  }
}

///|
test "duplicate server_name extensions and malformed ServerNameLists fail before selection" {
  let router = @tls13.ServerContext::sni()
  let client = @tls13.Session::client("example.com", verify=false).unwrap()
  defer client.close()
  let wire = client.take_output()
  // The native client sends an empty session ID and server_name first.
  // Keep the enclosing lengths and every other extension intact.
  let start = 52
  assert_eq(wire[start + 9:start + 20].to_owned(), b"example.com")
  for
    ext in [
      b"\x00\x00\x00\x06\x00\x04\x00\x00\x01a\x00\x00\x00\x06\x00\x04\x00\x00\x01b",
      b"\x00\x00\x00\x10\x00\x0e\x00\x00\x04host\x00\x00\x04name", b"\x00\x00\x00\x10\x00\x0e\x01\x00\x0bexample.com",
      b"\x00\x00\x00\x10\x00\x0e\x00\x00\x0cexample.com", b"\x00\x00\x00\x10\x00\x0e\x00\x00\x0bexample\x00com",
    ] {
    let server = router.accept_loaded().unwrap()
    defer server.close()
    assert_eq(ext.length(), 20)
    assert_true(server.feed(wire[:start]))
    assert_true(server.feed(ext))
    assert_true(server.feed(wire[start + 20:]))
    assert_true(server.handshake() is Failed)
  }
}

///|
test "selection cannot fall back to another dynamic or empty context" {
  let router = @tls13.ServerContext::sni()
  for ctx in [router, @tls13.ServerContext::new()] {
    let server = router.accept_loaded().unwrap()
    let client = @tls13.Session::client("localhost", verify=false).unwrap()
    defer server.close()
    defer client.close()
    assert_true(server.feed(client.take_output()))
    assert_true(server.handshake() is NeedCertificate("localhost"))
    assert_false(server.select_certificate(ctx))
    assert_true(server.handshake() is Failed)
    assert_false(server.select_certificate(ctx))
  }
}

///|
test "a shared dynamic context keeps pending names isolated across sessions" {
  let router = @tls13.ServerContext::sni()
  let a = router.accept_loaded().unwrap()
  let b = router.accept_loaded().unwrap()
  let ca = @tls13.Session::client("A.example", verify=false).unwrap()
  let cb = @tls13.Session::client("B.example", verify=false).unwrap()
  defer ca.close()
  defer cb.close()
  defer b.close()
  assert_true(a.feed(ca.take_output()))
  assert_true(a.handshake() is NeedCertificate("a.example"))
  assert_true(b.feed(cb.take_output()))
  assert_true(b.handshake() is NeedCertificate("b.example"))
  assert_true(a.handshake() is NeedCertificate("a.example"))
  a.close()
  assert_false(a.select_certificate(@tls13.ServerContext::new()))
  assert_true(a.handshake() is Failed)
  assert_true(b.handshake() is NeedCertificate("b.example"))
}

///|
test "a static identity still accepts a ClientHello without SNI" {
  let pem = "_build/tls13-static.pem"
  let key = "_build/tls13-static.key"
  assert_true(@tls13.generate_test_cert(pem, key, "localhost"))
  let server = @tls13.ServerContext::new().accept(pem, key).unwrap()
  let client = @tls13.Session::client("localhost", sni="", ca_pem=pem).unwrap()
  defer client.close()
  defer server.close()
  assert_true(server.feed(client.take_output()))
  assert_true(server.handshake() is NeedOutput)
  assert_true(client.feed(server.take_output()))
  assert_true(client.handshake() is NeedOutput)
  assert_true(server.feed(client.take_output()))
  assert_true(server.handshake() is Connected)
}
