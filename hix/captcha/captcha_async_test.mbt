///|
test "captcha challenge endpoint, verification, and replay rejection" {
  @exec.run_test(() => test_captcha_endpoint_and_verify())
}
