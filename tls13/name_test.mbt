///|
test "the active leaf SAN matches exact DNS names and IP addresses" {
  let ctx = @tls13.ServerContext::new()
  assert_false(ctx.matches_name("api.example.com"))
  let cert = "_build/tls-name.pem"
  let key = "_build/tls-name.key"
  assert_true(@tls13.generate_test_cert(cert, key, "api.example.com"))
  assert_true(ctx.load_files(cert, key))
  assert_true(ctx.matches_name("API.Example.COM"))
  assert_true(ctx.matches_name("127.0.0.1"))
  assert_false(ctx.matches_name("127.0.0.2"))
  assert_false(ctx.matches_name("example.com"))
  assert_false(ctx.matches_name("other.example.com"))
  assert_false(ctx.matches_name("api.example.com\u0000.invalid"))
  assert_false(ctx.matches_name(""))
}

///|
test "one-label wildcard matching follows the last successful reload" {
  let ctx = @tls13.ServerContext::new()
  let cert = "_build/tls-wildcard.pem"
  let key = "_build/tls-wildcard.key"
  assert_true(@tls13.generate_test_cert(cert, key, "*.example.com"))
  assert_true(ctx.load_files(cert, key))
  assert_true(ctx.matches_name("cdn.EXAMPLE.COM"))
  assert_false(ctx.matches_name("example.com"))
  assert_false(ctx.matches_name("a.b.example.com"))
  assert_false(ctx.matches_name("*.example.com"))
  assert_false(ctx.matches_name(".example.com"))
  assert_false(ctx.matches_name("a.example.com.invalid"))
  let next = "_build/tls-exact.pem"
  let next_key = "_build/tls-exact.key"
  assert_true(@tls13.generate_test_cert(next, next_key, "www.example.net"))
  assert_false(ctx.load_files(next, key))
  assert_true(ctx.matches_name("cdn.example.com"))
  assert_true(ctx.load_files(next, next_key))
  assert_false(ctx.matches_name("cdn.example.com"))
  assert_true(ctx.matches_name("www.example.net"))
}
