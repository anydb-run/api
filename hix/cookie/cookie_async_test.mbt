///|
test "cookie issue, renewal, and malformed handling" {
  @exec.run_test(() => test_cookie_issue_renew_and_malformed())
}

///|
test "cookie name, PSL domain policy, and forwarded host" {
  @exec.run_test(() => test_cookie_domain_and_forwarded_host())
}

///|
test "uid lookup, host normalization, and layer isolation" {
  @exec.run_test(() => test_uid_lookup_and_isolation())
}
