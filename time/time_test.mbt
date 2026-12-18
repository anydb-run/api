///|
test "format_http_date RFC 7231 known timestamps" {
  assert_eq(
    @time.format_http_date(0L),
    b"Date: Thu, 01 Jan 1970 00:00:00 GMT\r\n",
  )
  assert_eq(
    @time.format_http_date(784111777L),
    b"Date: Sun, 06 Nov 1994 08:49:37 GMT\r\n",
  )
  // Leap year 2000-02-29 23:59:59 UTC
  assert_eq(
    @time.format_http_date(951868799L),
    b"Date: Tue, 29 Feb 2000 23:59:59 GMT\r\n",
  )
  // Leap year 2024-02-29 12:34:56 UTC
  assert_eq(
    @time.format_http_date(1709210096L),
    b"Date: Thu, 29 Feb 2024 12:34:56 GMT\r\n",
  )
  // 2026-12-18 00:00:00 UTC
  assert_eq(
    @time.format_http_date(1797552000L),
    b"Date: Fri, 18 Dec 2026 00:00:00 GMT\r\n",
  )
}

///|
test "mock clock, update, lazy wall calibration, and cached http_date_bytes" {
  @time.set_mock_clock(mono_ns=10_000_000L, wall_ms=784_111_777_123L)
  defer @time.clear_mock_clock()
  assert_eq(@time.mono_ns(), 10_000_000L)
  assert_eq(@time.mono_us(), 10_000L)
  assert_eq(@time.mono_ms(), 10L)
  assert_eq(@time.coarse_mono_ms(), 10L)
  assert_eq(@time.recent_ms(), 10L)
  assert_eq(@time.recent_wall_ms(), 784_111_777_123L)
  assert_eq(@time.recent_wall_sec(), 784_111_777L)
  let d1 = @time.http_date_bytes()
  assert_eq(d1, b"Date: Sun, 06 Nov 1994 08:49:37 GMT\r\n"[:])
  let d2 = @time.http_date_bytes()
  assert_true(physical_equal(d1.data(), d2.data()))
  @time.set_mock_clock(mono_ns=11_000_000L, wall_ms=784_111_778_000L)
  assert_eq(
    @time.http_date_bytes(),
    b"Date: Sun, 06 Nov 1994 08:49:38 GMT\r\n"[:],
  )
}

///|
test "monotonic & wall clock sanity" {
  let t0 = @time.mono_ns()
  let c0 = @time.coarse_mono_ns()
  let u0 = @time.update()
  let t1 = @time.mono_ns()
  let c1 = @time.coarse_mono_ns()
  assert_true(t1 >= t0)
  assert_true(c1 >= c0)
  assert_true(u0 >= 0L)
  assert_true(@time.recent_ms() >= 0L)
  assert_true(@time.recent_wall_ms() >= 0L)
  @time.mark_wall_stale()
  ignore(@time.update())
}
