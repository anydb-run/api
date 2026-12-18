///|
test "mw real_ip untrusted and trusted" {
  @exec.run_test(() => test_real_ip_untrusted_and_trusted())
}

///|
test "mw cors, body limit, and trace log" {
  @exec.run_test(() => test_cors_and_body_limit_and_trace())
}
