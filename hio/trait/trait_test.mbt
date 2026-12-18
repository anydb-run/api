///|
priv struct TestTopo {
  cpus : Array[@trait.CpuInfo]
}

///|
impl @trait.Topology for TestTopo with fn allowed_cpus(self) {
  self.cpus[:]
}

///|
impl @trait.Topology for TestTopo with fn pin_current(_self, _cpu) {
  true
}

///|
impl @trait.Topology for TestTopo with fn pin_verify(_self, _cpu_id) {
  true
}

///|
test "DriverCfg default and validation" {
  let cfg = @trait.DriverCfg::default()
  cfg.validate()
  assert_eq(cfg.sq_cap, 256)
  assert_eq(cfg.cq_mult, 2)

  let bad_sq : @trait.DriverCfg = { ..cfg, sq_cap: 0, }
  try bad_sq.validate() catch {
    err => assert_eq(err.kind(), @trait.ErrorKind::InvalidInput)
  } noraise {
    _ => fail("expected zero sq_cap to fail")
  }

  let bad_busy : @trait.DriverCfg = { ..cfg, poll_mode: BusyPoll(us=0), }
  try bad_busy.validate() catch {
    err => assert_eq(err.kind(), @trait.ErrorKind::InvalidInput)
  } noraise {
    _ => fail("expected zero busy-poll budget to fail")
  }

  let bad_sqpoll : @trait.DriverCfg = { ..cfg, poll_mode: SqPoll(idle_us=0), }
  try bad_sqpoll.validate() catch {
    err => assert_eq(err.kind(), @trait.ErrorKind::InvalidInput)
  } noraise {
    _ => fail("expected zero sqpoll idle budget to fail")
  }
}

///|
test "Topology::select_cores PerfCoreFirst, Auto, and PinList" {
  let topo : TestTopo = {
    cpus: [
      { id: 0, kind: Perf, numa: NumaId(0), smt_group: 0, },
      { id: 1, kind: Perf, numa: NumaId(0), smt_group: 0, },
      { id: 2, kind: Eff, numa: NumaId(0), smt_group: 1, },
      { id: 3, kind: Eff, numa: NumaId(0), smt_group: 1, },
      { id: 4, kind: Perf, numa: NumaId(0), smt_group: 2, },
    ],
  }
  let p_first = (topo as &@trait.Topology).select_cores(
    4,
    @trait.Placement::PerfCoreFirst,
  )
  assert_eq(p_first.map(c => c.id), [0, 4, 2, 1])

  let auto_pick = (topo as &@trait.Topology).select_cores(
    4,
    @trait.Placement::Auto,
  )
  assert_eq(auto_pick.map(c => c.id), [0, 2, 4, 1])

  let pin_pick = (topo as &@trait.Topology).select_cores(
    3,
    @trait.Placement::PinList([99, 4, 2, 4, 0]),
  )
  assert_eq(pin_pick.map(c => c.id), [4, 2, 0])

  assert_eq((topo as &@trait.Topology).select_cores(0, Auto), [])
}

///|
test "ErrorKind, NetError, TlsConfig, and ReactorKind::Custom" {
  let io_err = @trait.IoError::IoError(
    kind=TimedOut,
    code=-110,
    msg="timed out",
  )
  assert_eq(io_err.kind(), TimedOut)
  assert_eq(io_err.code(), -110)
  assert_eq(io_err.message(), "timed out")

  let net_err = @trait.NetError::Closed
  assert_eq(net_err.message(), "connection closed")

  let tls = @trait.TlsConfig::default()
  assert_true(tls.verify)
  assert_true(tls.allow_ktls)
  assert_true(!tls.force_software_tls)

  let desc : @trait.PlatformDesc = {
    os_name: "harmony",
    arch: "aarch64",
    reactor: Custom("harmony-ffrt"),
    version: "5.0",
  }
  assert_eq(desc.reactor, Custom("harmony-ffrt"))
}
