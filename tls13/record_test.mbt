///|
test "fragmented hybrid handshake and coalesced first application record" {
  let pem = "_build/tls13-record.pem"
  let key = "_build/tls13-record.key"
  assert_true(@tls13.generate_test_cert(pem, key, "localhost"))
  let server = @tls13.ServerContext::new().accept(pem, key).unwrap()
  let client = @tls13.Session::client("localhost", ca_pem=pem).unwrap()
  defer client.close()
  defer server.close()
  assert_true(client.handshake() is NeedOutput)
  let hello = client.take_output()
  for i in 0..<hello.length() {
    assert_true(server.handshake() is NeedInput)
    assert_true(server.feed(hello[i:i + 1]))
  }
  assert_true(server.handshake() is NeedOutput)
  assert_true(client.feed(server.take_output()))
  assert_true(client.handshake() is NeedOutput)
  let finished = client.take_output()
  assert_true(client.handshake() is Connected)
  assert_true(client.is_hybrid())
  let message = Bytes::make(16385, b'\x8f')
  assert_eq(client.write(message), message.length())
  assert_true(server.feed(finished))
  assert_true(server.feed(client.take_output()))
  assert_true(server.handshake() is Connected)
  assert_true(server.is_hybrid())
  let out = FixedArray::make(16384, b'\x00')
  assert_eq(server.read_into(out), 16384)
  assert_eq(out[16383], b'\x8f')
  assert_eq(server.read_into(out), 1)
  assert_eq(server.read_into(out), -1)
  // Multiple writes before a take must preserve earlier records even when
  // the first write used a fixed output Bytes.
  let body = b"~payload~"
  assert_eq(client.writev(b"H", body[1:8], b"T"), 9)
  assert_eq(client.write(b"next"), 4)
  assert_true(server.feed(client.take_output()))
  assert_eq(server.read_into(out), 9)
  assert_eq(Bytes::from_array(out[:9]), b"HpayloadT")
  assert_eq(server.read_into(out), 4)
  assert_eq(Bytes::from_array(out[:4]), b"next")
  assert_eq(client.writev(b"[", message, b"]"), 16387)
  assert_true(server.feed(client.take_output()))
  assert_eq(server.read_into(out), 16384)
  assert_eq(out[0], b'[')
  assert_eq(server.read_into(out), 3)
  assert_eq(Bytes::from_array(out[:3]), b"\x8f\x8f]")
  for i in 0..<3 {
    assert_eq(client.update_keys(request_peer=true), 1)
    assert_eq(client.write(b"after rekey"), 11)
    assert_true(server.feed(client.take_output()))
    assert_eq(server.read_into(out), -2)
    assert_true(server.needs_update())
    assert_eq(server.write(b"must reply first"), 0)
    assert_eq(server.update_keys(), 1)
    assert_false(server.needs_update())
    assert_eq(server.read_into(out), 11)
    assert_eq(Bytes::from_array(out[:11]), b"after rekey")
    assert_eq(server.write(b"ok"), 2)
    let bytes = server.take_output()
    assert_true(client.feed(bytes[:i + 1]))
    assert_eq(client.read_into(out), -1)
    assert_true(client.feed(bytes[i + 1:]))
    assert_eq(client.read_into(out), 2)
    assert_eq(Bytes::from_array(out[:2]), b"ok")
  }
  assert_eq(client.write(b"xyz"), 3)
  let wire = client.take_output()
  let bad = FixedArray::make(wire.length(), b'\x00')
  bad.blit_from_bytesview(0, wire)
  bad[7] = bad[7] ^ b'\x01'
  assert_true(server.feed(bad.unsafe_reinterpret_as_bytes()))
  assert_eq(server.read_into(out), -3)
  assert_true(server.handshake() is Failed)
}

///|
test "a fragmented ClientHello selects the current complete certificate pair" {
  let a = "_build/tls-a.pem"
  let ak = "_build/tls-a.key"
  let b = "_build/tls-b.pem"
  let bk = "_build/tls-b.key"
  assert_true(@tls13.generate_test_cert(a, ak, "localhost"))
  assert_true(@tls13.generate_test_cert(b, bk, "localhost"))
  let ctx = @tls13.ServerContext::new()
  assert_true(ctx.cert_info() is None)
  assert_true(ctx.load_files(a, ak))
  let info = ctx.cert_info().unwrap()
  assert_eq(info.not_after_s - info.not_before_s, 2595600L)
  let server = ctx.accept_loaded(offer_h2=true).unwrap()
  defer server.close()
  let client = @tls13.Session::client("localhost", ca_pem=b).unwrap()
  defer client.close()
  let hello = client.take_output()
  assert_true(server.feed(hello[:20]))
  assert_true(server.handshake() is NeedInput)
  assert_true(ctx.load_files(b, bk))
  assert_false(ctx.load_files(a, bk))
  assert_false(ctx.load_pem(b"bad", b"bad"))
  assert_true(server.feed(hello[20:]))
  assert_true(server.handshake() is NeedOutput)
  assert_true(ctx.load_files(a, ak))
  assert_true(client.feed(server.take_output()))
  assert_true(client.handshake() is NeedOutput)
  assert_true(server.feed(client.take_output()))
  assert_true(server.handshake() is Connected)
  assert_true(client.handshake() is Connected)
}
