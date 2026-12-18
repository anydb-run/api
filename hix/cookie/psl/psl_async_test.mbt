///|
test "auto_tld resolves eTLD+1 cookie domain with forwarded host" {
  @exec.run_test(() => test_auto_tld_middleware())
}
