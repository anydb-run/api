///|
test "opt parse_args and filters" {
  let opt = parse_args([
    "--json", "--filter", "simd/", "--workers", "4", "--pin-cpu", "auto", "--backend",
    "epoll", "--iters", "10", "--warmup", "1", "--sec", "0.005",
  ])
  assert_true(opt.json)
  assert_eq(opt.filter, "simd/")
  assert_eq(opt.workers, 4)
  assert_eq(opt.pin_cpu, PinAuto)
  assert_eq(opt.backend, Epoll)
  assert_eq(opt.iters, 10)
  assert_eq(opt.warmup, 1)
  assert_true(opt_matches(opt, "simd/scan_crlf2_4k/simd"))
  assert_true(!opt_matches(opt, "exec/spawn_join"))

  let opt_none = parse_args(["--pin-cpu", "none", "--backend", "uring"])
  assert_eq(opt_none.pin_cpu, PinNone)
  assert_eq(opt_none.backend, Uring)

  let opt_id = parse_args(["--pin-cpu", "3"])
  assert_eq(opt_id.pin_cpu, PinCpu(3))

  let bad = try {
    let _ = parse_args(["--unknown"])
    false
  } catch {
    OptError::InvalidFlag(_) => true
  }
  assert_true(bad)
}
