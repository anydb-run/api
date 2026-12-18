///|
priv struct ActiveRtState {
  mut driver : &@trait.IoDriver?
  mut platform : &@trait.Platform?
}

///|
let active_rt_state : ActiveRtState = { driver: None, platform: None, }

///|
pub fn active_driver() -> &@trait.IoDriver? {
  active_rt_state.driver
}

///|
pub fn active_platform() -> &@trait.Platform? {
  active_rt_state.platform
}

///|
/// Probes the hardware topology of the default OS platform.
pub fn probe_topology() -> &@trait.Topology raise {
  default_platform().probe_topo()
}

///|
/// Returns the logical CPU count available to the process.
pub fn cpu_count() -> Int32 {
  (os_ops.cpu_count)()
}

///|
/// Pins the current thread/process to `cpu_id`.
pub fn pin_current_cpu(cpu_id : Int32) -> Bool {
  (os_ops.pin_current_cpu)(cpu_id)
}

///|
/// Probes whether kernel TLS (`kTLS`) is available on this OS.
pub fn ktls_probe() -> Bool {
  (os_ops.ktls_probe)()
}

///|
/// Asynchronously waits for fd readiness (`events`: 1=read, 2=write, 3=both)
/// on the active `IoDriver`. Used by `hio/tls` for OpenSSL socket BIO / `kTLS`.
pub async fn poll_fd(fd : Int32, events : Int32) -> Int32 raise @trait.IoError {
  match active_rt_state.driver {
    Some(drv) => (os_ops.poll_fd)(drv, fd, events)
    None =>
      raise @trait.IoError(
        kind=InvalidInput,
        code=-9,
        msg="poll_fd requires an active @sys.run loop",
      )
  }
}

///|
fn run_driver_with_hooks(
  plat : &@trait.Platform,
  drv : &@trait.IoDriver,
  dialer : &@trait.Dialer,
  f : async () -> Unit,
) -> Unit raise {
  let prev_hooks = @exec.driver_hooks()
  let prev_drv = active_rt_state.driver
  let prev_plat = active_rt_state.platform
  active_rt_state.driver = Some(drv)
  active_rt_state.platform = Some(plat)
  @exec.register_driver_hooks({
    is_active: () => @exec.is_hio_loop_active(),
    dial: (host, port, tls, tls_config) => {
      dialer.dial(host, port, tls~, tls_config~)
    },
    listen: (host, port, cfg) => plat.listen_tcp(drv, host, port, cfg),
  })
  defer {
    active_rt_state.driver = prev_drv
    active_rt_state.platform = prev_plat
    match prev_hooks {
      Some(h) => @exec.register_driver_hooks(h)
      None => @exec.clear_driver_hooks()
    }
  }
  @exec.run_with_driver(drv, f)
}

///|
/// Builder for configuring a single-threaded or multi-process `Runtime`.
pub struct RuntimeBuilder {
  priv mut platform : &@trait.Platform?
  priv mut driver_cfg : @trait.DriverCfg
  priv mut placement : @trait.Placement
  priv mut pin_cpu : Bool
}

///|
pub fn RuntimeBuilder::new() -> RuntimeBuilder {
  {
    platform: None,
    driver_cfg: @trait.DriverCfg::default(),
    placement: PerfCoreFirst,
    pin_cpu: false,
  }
}

///|
pub fn RuntimeBuilder::with_platform(
  self : RuntimeBuilder,
  platform : &@trait.Platform,
) -> RuntimeBuilder {
  self.platform = Some(platform)
  self
}

///|
pub fn RuntimeBuilder::with_driver_cfg(
  self : RuntimeBuilder,
  cfg : @trait.DriverCfg,
) -> RuntimeBuilder {
  self.driver_cfg = cfg
  self
}

///|
pub fn RuntimeBuilder::with_placement(
  self : RuntimeBuilder,
  placement : @trait.Placement,
) -> RuntimeBuilder {
  self.placement = placement
  self
}

///|
pub fn RuntimeBuilder::with_workers(
  self : RuntimeBuilder,
  workers : Int32,
) -> RuntimeBuilder {
  ignore(workers)
  self
}

///|
pub fn RuntimeBuilder::with_pin_cpu(
  self : RuntimeBuilder,
  pin_cpu : Bool,
) -> RuntimeBuilder {
  self.pin_cpu = pin_cpu
  self
}

///|
/// Live single-threaded `hio/sys` runtime binding a `Platform`, `Topology`,
/// `IoDriver`, and `Dialer`.
pub struct Runtime {
  priv plat : &@trait.Platform
  priv topo : &@trait.Topology
  priv drv : &@trait.IoDriver
  priv dialer_val : &@trait.Dialer
  priv placement : @trait.Placement
  priv mut closed : Bool
}

///|
pub fn RuntimeBuilder::build(
  self : RuntimeBuilder,
) -> Runtime raise @trait.IoError {
  self.driver_cfg.validate()
  let plat = match self.platform {
    Some(p) => p
    None => default_platform()
  }
  let topo = plat.probe_topo()
  if self.pin_cpu {
    let cores = topo.select_cores(1, self.placement)
    if !cores.is_empty() {
      ignore(topo.pin_current(cores[0]))
    }
  }
  let drv = plat.new_driver(self.driver_cfg)
  let dialer_val = plat.new_dialer(drv)
  { plat, topo, drv, dialer_val, placement: self.placement, closed: false, }
}

///|
pub fn Runtime::platform(self : Runtime) -> &@trait.Platform {
  self.plat
}

///|
pub fn Runtime::topology(self : Runtime) -> &@trait.Topology {
  self.topo
}

///|
pub fn Runtime::driver(self : Runtime) -> &@trait.IoDriver {
  self.drv
}

///|
pub fn Runtime::dialer(self : Runtime) -> &@trait.Dialer {
  self.dialer_val
}

///|
pub fn Runtime::placement(self : Runtime) -> @trait.Placement {
  self.placement
}

///|
pub fn Runtime::listen_tcp(
  self : Runtime,
  host : String,
  port : Int32,
  cfg~ : @trait.SockCfg = @trait.SockCfg::default(),
) -> &@trait.Listener raise @trait.IoError {
  self.plat.listen_tcp(self.drv, host, port, cfg)
}

///|
pub fn Runtime::run(self : Runtime, f : async () -> Unit) -> Unit raise {
  if self.closed {
    raise @trait.IoError::IoError(
      kind=InvalidInput,
      code=-9,
      msg="Runtime closed",
    )
  }
  run_driver_with_hooks(self.plat, self.drv, self.dialer_val, f)
}

///|
pub fn Runtime::close(self : Runtime) -> Unit {
  if !self.closed {
    self.closed = true
    self.drv.close()
  }
}

///|
/// Convenience entrypoint running `f` on a fresh `Runtime` and closing it on exit.
pub fn run(
  cfg~ : @trait.DriverCfg = @trait.DriverCfg::default(),
  platform? : &@trait.Platform,
  pin_cpu~ : Bool = false,
  placement~ : @trait.Placement = PerfCoreFirst,
  f : async () -> Unit,
) -> Unit raise {
  let builder = RuntimeBuilder::new()
    .with_driver_cfg(cfg)
    .with_pin_cpu(pin_cpu)
    .with_placement(placement)
  let builder = match platform {
    Some(p) => builder.with_platform(p)
    None => builder
  }
  let rt = builder.build()
  defer rt.close()
  rt.run(f)
}

///|
/// Runs `workers` CPU-pinned worker processes (multi-process on Linux/macOS/Windows)
/// or in-process for `workers <= 1` or custom platforms (`MockPlatform`).
pub fn run_workers(
  host : String,
  port : Int32,
  workers~ : Int32 = 1,
  cfg~ : @trait.DriverCfg = @trait.DriverCfg::default(),
  sock_cfg~ : @trait.SockCfg = @trait.SockCfg::default(),
  placement~ : @trait.Placement = PerfCoreFirst,
  platform? : &@trait.Platform,
  worker_fn : async (&@trait.Listener, Int32, @trait.CpuInfo) -> Unit,
) -> Unit raise {
  cfg.validate()
  let plat = match platform {
    Some(p) => p
    None => default_platform()
  }
  let w = if workers < 1 { 1 } else { workers }
  let os_name = plat.desc().os_name
  let is_native_os = os_name == "linux" ||
    os_name == "macos" ||
    os_name == "windows"
  if w == 1 || !is_native_os {
    let rt = RuntimeBuilder::new()
      .with_platform(plat)
      .with_driver_cfg(cfg)
      .with_placement(placement)
      .with_pin_cpu(true)
      .build()
    defer rt.close()
    let cores = rt.topology().select_cores(1, placement)
    let cpu : @trait.CpuInfo = if cores.is_empty() {
      { id: 0, kind: Perf, numa: NumaId(0), smt_group: 0, }
    } else {
      cores[0]
    }
    let listener = rt.listen_tcp(host, port, cfg=sock_cfg)
    defer listener.close()
    rt.run(() => worker_fn(listener, 0, cpu))
    return
  }
  (os_ops.spawn_workers)(
    host, port, w, cfg, sock_cfg, placement, plat, worker_fn,
  )
}
