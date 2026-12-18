///|
test "MockDriver scheduled event, clock, wake_handle, and mock_pipe errors" {
  let drv = @mock.MockDriver::new()
  let driver = drv as &@trait.IoDriver

  @exec.run_with_driver(driver, () => {
    let waiter : @exec.Waiter[Int32] = @exec.Waiter()
    drv.schedule_event(25, () => waiter.resolve(42))
    let t0 = @time.recent_ms()
    let got = waiter.wait()
    let t1 = @time.recent_ms()
    assert_eq(got, 42)
    assert_eq(t1 - t0, 25L)

    // Test mock_pipe + StartTls + error injection
    let (a, b) = @mock.mock_pipe_pair()
    let ta = a as &@trait.Transport
    let tb = b as &@trait.Transport
    let scratch : FixedArray[Byte] = [b'1', b'\r', b'\n']
    ta.write(scratch.unsafe_reinterpret_as_bytes())
    scratch[0] = b'2'
    assert_eq(tb.read(), Some(b"1\r\n"))

    ta.start_tls(host="example.com", tls_config=@trait.TlsConfig::default())
    assert_eq(a.tls_upgrade_count(), 1)

    b.inject_read_error("simulated reset")
    try {
      let _ = tb.read()
      fail("expected read error")
    } catch {
      @trait.NetError::IoError(msg) => assert_eq(msg, "simulated reset")
      err => raise err
    }
  })

  driver.wake_handle().wake()
  assert_eq(driver.flush_submit(), 0)
  assert_true(drv.wait_count() > 0)
  assert_true(drv.flush_count() == 1)
}
