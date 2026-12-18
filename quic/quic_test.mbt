///|
test "standalone endpoint owns an ephemeral port and closes idempotently" {
  let pem = "_build/quic-test.pem"
  let key = "_build/quic-test.key"
  assert_true(@tls13.generate_test_cert(pem, key, "localhost"))
  let ep = @quic.bind("127.0.0.1", 0, pem, key, alpn="rpc-v1").unwrap()
  defer ep.close()
  assert_true(ep.local_port() > 0)
  assert_true(ep.tick() > 0)
  assert_eq(ep.pending(), 0)
  assert_true(ep.accept() is None)
  assert_true(ep.open_uni() is None)
  assert_true(ep.accept_stream() is None)
  assert_true(
    @quic.bind("127.0.0.1", ep.local_port(), pem, key, alpn="h3") is None,
  )
  ep.close()
  assert_true(ep.tick() < 0)
  assert_eq(ep.local_port(), -1)
  assert_true(ep.accept() is None)
}

///|
test "bind validates port, credentials and ALPN before starting" {
  for port in [-1, 0, 65536] {
    assert_true(@quic.bind("127.0.0.1", port, "", "", alpn="h3") is None)
  }
  assert_true(@quic.bind("127.0.0.1", 0, "", "", alpn="") is None)
  assert_true(@quic.bind("127.0.0.1", 0, "", "", alpn="h3\u0000") is None)
}

///|
test "two listeners share a loaded context across reloads and bind failures" {
  let ctx = @tls13.ServerContext::new()
  let host = "127.0.0.1"
  assert_true(@quic.bind_with_context(host, 0, ctx, alpn="h3") is None)
  let pem = "_build/quic-shared.pem"
  let key = "_build/quic-shared.key"
  assert_true(@tls13.generate_test_cert(pem, key, "localhost"))
  let first = @quic.bind(host, 0, pem, key, alpn="h3", context=ctx).unwrap()
  defer first.close()
  let port = first.local_port()
  assert_true(@quic.bind_with_context(host, port, ctx, alpn="h3") is None)
  let second = @quic.bind_with_context(host, 0, ctx, alpn="rpc").unwrap()
  defer second.close()
  let next = "_build/quic-next.pem"
  let secret = "_build/quic-next.key"
  assert_true(@tls13.generate_test_cert(next, secret, "localhost"))
  assert_false(ctx.load_files(next, key))
  assert_true(ctx.load_files(next, secret))
  assert_eq(first.local_port(), port)
  assert_true(first.tick() > 0)
  first.close()
  assert_true(second.tick() > 0)
}

///|
test "dynamic listeners bind without an identity and cannot consume connection lookups" {
  let ctx = @tls13.ServerContext::sni()
  let ep = @quic.bind_with_context("127.0.0.1", 0, ctx, alpn="h3").unwrap()
  assert_true(ep.local_port() > 0)
  assert_eq(ep.take_sni(), None)
  assert_false(ep.resume_handshake(ctx))
  ep.close()
  assert_eq(ep.take_sni(), None)
  assert_false(ep.resume_handshake(ctx))
}

///|
test "worker UDP port selection rejects invalid groups and integer overflow" {
  assert_eq(@quic.worker_port(15443, 0, 2), 15443)
  let second = @quic.worker_port(15443, 1, 2)
  assert_true(second == 15443 || second == 15444)
  if second == 15443 {
    assert_eq(@quic.worker_port(65535, 255, 256), 65535)
    assert_eq(@quic.worker_port(15443, 0, 257), -1)
  } else {
    assert_eq(@quic.worker_port(65535, 1, 2), -1)
    assert_eq(@quic.worker_port(65534, 1, 2), 65535)
  }
  assert_eq(@quic.worker_port(15443, 2, 2), -1)
  assert_eq(@quic.worker_port(15443, -1, 2), -1)
  assert_eq(@quic.worker_port(0, 0, 1), -1)
  assert_eq(@quic.worker_port(65536, 0, 1), -1)
}
