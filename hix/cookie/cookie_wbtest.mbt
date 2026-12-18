///|
test "renewal interval rounds up to days" {
  assert_eq(renew_day_cnt(0U), 0)
  assert_eq(renew_day_cnt(1U), 1)
  assert_eq(renew_day_cnt(86_400U), 1)
  assert_eq(renew_day_cnt(86_401U), 2)
  assert_eq(renew_day_cnt(DEFAULT_RENEW_SEC), 12)
}

///|
test "renewal handles age and clock skew" {
  assert_false(needs_renew(91, 100, 10))
  assert_true(needs_renew(90, 100, 10))
  assert_false(needs_renew(110, 100, 10))
  assert_true(needs_renew(111, 100, 10))
  assert_true(needs_renew(100, 100, 0))
}

///|
test "ipv6 canonical normalization" {
  assert_eq(parse_ipv6_canonical("::1"), Some("::1"))
  assert_eq(parse_ipv6_canonical("0:0:0:0:0:0:0:1"), Some("::1"))
  assert_eq(parse_ipv6_canonical("0:0:0:0:0:0:0:0"), Some("::"))
  assert_eq(
    parse_ipv6_canonical("2001:0DB8:0000:0000:0000:0000:0000:0001"),
    Some("2001:db8::1"),
  )
  assert_eq(
    parse_ipv6_canonical("2001:db8:0:0:1:0:0:1"),
    Some("2001:db8::1:0:0:1"),
  )
  assert_eq(parse_ipv6_canonical("not-an-ip"), None)
  assert_eq(parse_ipv6_canonical("1::2::3"), None)
}
