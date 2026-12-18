///|
priv struct AcceptanceTopo {
  cpus : Array[@trait.CpuInfo]
}

///|
impl @trait.Topology for AcceptanceTopo with fn allowed_cpus(self) {
  self.cpus[:]
}

///|
impl @trait.Topology for AcceptanceTopo with fn pin_current(_self, _cpu) {
  true
}

///|
impl @trait.Topology for AcceptanceTopo with fn pin_verify(_self, _cpu_id) {
  true
}

///|
fn assert_invalid_cfg(cfg : @trait.DriverCfg, label : String) -> Unit raise {
  try cfg.validate() catch {
    err => assert_eq(err.kind(), @trait.ErrorKind::InvalidInput)
  } noraise {
    _ => fail("expected InvalidInput for \{label}")
  }
}

///|
test "Topology::select_cores handles NUMA ordering, SMT deprioritization, and PerfCoreFirst" {
  // Intentionally scrambled input order across two NUMA nodes, mixed Perf/Eff, and SMT siblings.
  let topo : AcceptanceTopo = {
    cpus: [
      { id: 13, kind: Eff, numa: NumaId(1), smt_group: 1, },
      { id: 3, kind: Perf, numa: NumaId(0), smt_group: 0, },
      { id: 10, kind: Perf, numa: NumaId(1), smt_group: 0, },
      { id: 2, kind: Eff, numa: NumaId(0), smt_group: 1, },
      { id: 1, kind: Perf, numa: NumaId(0), smt_group: 0, },
      { id: 11, kind: Perf, numa: NumaId(1), smt_group: 0, },
      { id: 12, kind: Eff, numa: NumaId(1), smt_group: 1, },
      { id: 4, kind: Eff, numa: NumaId(0), smt_group: 1, },
    ],
  }
  let t = topo as &@trait.Topology

  // PerfCoreFirst stage order:
  // 1) Perf primaries sorted by (numa, smt_group, id): 1 (numa0,smt0), 10 (numa1,smt0)
  // 2) Eff primaries sorted by (numa, smt_group, id): 2 (numa0,smt1), 12 (numa1,smt1)
  // 3) Perf SMT siblings: 3 (numa0,smt0), 11 (numa1,smt0)
  // 4) Eff SMT siblings: 4 (numa0,smt1), 13 (numa1,smt1)
  assert_eq(t.select_cores(8, PerfCoreFirst).map(c => c.id), [
    1, 10, 2, 12, 3, 11, 4, 13,
  ])
  // Truncating to 3 stops after first Eff primary.
  assert_eq(t.select_cores(3, PerfCoreFirst).map(c => c.id), [1, 10, 2])
  // Requesting more than available returns all unique CPUs.
  assert_eq(t.select_cores(32, PerfCoreFirst).map(c => c.id), [
    1, 10, 2, 12, 3, 11, 4, 13,
  ])

  // Auto stage order:
  // 1) All primaries sorted by (numa, smt_group, id): 1, 2, 10, 12
  // 2) All SMT siblings sorted by (numa, smt_group, id): 3, 4, 11, 13
  assert_eq(t.select_cores(8, Auto).map(c => c.id), [1, 2, 10, 12, 3, 4, 11, 13])

  // Boundary counts and empty topology.
  assert_eq(t.select_cores(0, PerfCoreFirst), [])
  assert_eq(t.select_cores(-5, Auto), [])
  let empty_topo : AcceptanceTopo = { cpus: [], }
  assert_eq((empty_topo as &@trait.Topology).select_cores(4, PerfCoreFirst), [])
}

///|
test "Topology::select_cores PinList handles duplicates, out-of-bounds IDs, and count cap" {
  let topo : AcceptanceTopo = {
    cpus: [
      { id: 0, kind: Perf, numa: NumaId(0), smt_group: 0, },
      { id: 2, kind: Eff, numa: NumaId(0), smt_group: 1, },
      { id: 5, kind: Perf, numa: NumaId(1), smt_group: 0, },
    ],
  }
  let t = topo as &@trait.Topology

  assert_eq(
    t.select_cores(5, PinList([-1, 999, 5, 0, 5, 2, 0, 42])).map(c => c.id),
    [5, 0, 2],
  )
  assert_eq(t.select_cores(2, PinList([5, 0, 2])).map(c => c.id), [5, 0])
  assert_eq(t.select_cores(4, PinList([100, 200])), [])
  assert_eq(t.select_cores(4, PinList([])), [])
}

///|
test "DriverCfg::validate accepts valid bounds and rejects all invalid boundaries" {
  let base = @trait.DriverCfg::default()
  assert_eq(base, Default::default())
  base.validate()

  // Valid minimum/non-default boundaries
  let valid_cases : Array[@trait.DriverCfg] = [
    { ..base, sq_cap: 1, cq_mult: 1, fixed_fd_cap: 0, },
    { ..base, fixed_fd_cap: 128, submit_all: false, setup_tier: SingleIssuer, },
    { ..base, setup_tier: Taskrun, poll_mode: BusyPoll(us=1), },
    { ..base, setup_tier: TaskrunNoSqarray, poll_mode: SqPoll(idle_us=1), },
    { ..base, setup_tier: Portable, poll_mode: IoPoll, },
  ]
  for cfg in valid_cases {
    cfg.validate()
  }

  // Invalid boundary cases
  assert_invalid_cfg({ ..base, sq_cap: 0, }, "sq_cap == 0")
  assert_invalid_cfg({ ..base, sq_cap: -1, }, "sq_cap < 0")
  assert_invalid_cfg({ ..base, cq_mult: 0, }, "cq_mult == 0")
  assert_invalid_cfg({ ..base, cq_mult: -2, }, "cq_mult < 0")
  assert_invalid_cfg({ ..base, fixed_fd_cap: -1, }, "fixed_fd_cap < 0")
  assert_invalid_cfg({ ..base, poll_mode: BusyPoll(us=0), }, "BusyPoll(us=0)")
  assert_invalid_cfg({ ..base, poll_mode: BusyPoll(us=-10), }, "BusyPoll(us<0)")
  assert_invalid_cfg(
    { ..base, poll_mode: SqPoll(idle_us=0), },
    "SqPoll(idle_us=0)",
  )
  assert_invalid_cfg(
    { ..base, poll_mode: SqPoll(idle_us=-5), },
    "SqPoll(idle_us<0)",
  )
}

///|
test "ReactorKind::Custom, PlatformDesc, Cap, SockCfg, and TLS config defaults" {
  let reactor = @trait.ReactorKind::Custom("harmony-mock")
  let desc : @trait.PlatformDesc = {
    os_name: "openharmony",
    arch: "aarch64",
    reactor,
    version: "5.0.0",
  }
  assert_eq(desc.os_name, "openharmony")
  assert_eq(desc.arch, "aarch64")
  assert_eq(desc.reactor, @trait.ReactorKind::Custom("harmony-mock"))
  assert_true(desc.reactor != @trait.ReactorKind::Custom("other"))
  assert_true(desc.reactor != @trait.ReactorKind::Mock)

  let cap = @trait.Cap::new(reactor)
  assert_eq(cap.reactor, reactor)
  assert_true(!cap.ktls_tx)
  assert_true(!cap.ktls_rx)
  assert_true(!cap.cpu_pin)
  assert_true(!cap.numa_aware)
  assert_true(!cap.zero_copy_send)
  assert_true(!cap.multishot_accept)
  assert_true(!cap.multishot_recv)
  assert_true(!cap.registered_fds)

  let sock = @trait.SockCfg::default()
  assert_eq(sock, Default::default())
  assert_true(sock.reuse_addr)
  assert_true(!sock.reuse_port)
  assert_true(sock.nodelay)
  assert_eq(sock.snd_buf, None)
  assert_eq(sock.rcv_buf, None)
  assert_eq(sock.v6_only, None)
  assert_eq(sock.tcp_defer_accept, None)

  let tls = @trait.TlsConfig::default()
  assert_eq(tls, Default::default())
  assert_eq(tls.server_name, None)
  assert_true(tls.verify)
  assert_eq(tls.ca_pem_path, None)
  assert_true(tls.allow_ktls)
  assert_true(!tls.force_software_tls)

  assert_eq(@trait.TlsMode::from_int(@trait.TlsMode::Off.to_int()), Off)
  assert_eq(@trait.TlsMode::from_int(@trait.TlsMode::On.to_int()), On)
  assert_eq(
    @trait.TlsMode::from_int(@trait.TlsMode::StartTls.to_int()),
    StartTls,
  )
  assert_eq(@trait.TlsMode::from_int(99), Off)
}
