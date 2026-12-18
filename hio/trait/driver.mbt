///|
/// Monotonic and wall-clock time source for an `IoDriver`.
pub(open) trait Clock {
  fn mono_now_ns(Self) -> Int64
  fn wall_now_ms(Self) -> Int64
}

///|
/// Thread-safe wakeup handle for signalling a parked single-threaded `IoDriver`
/// from C helper threads or signal handlers without touching MoonBit GC/RC.
pub(open) trait RemoteWake {
  fn wake(Self) -> Unit
}

///|
/// Single-threaded event-loop driver abstraction.
pub(open) trait IoDriver {
  fn platform_desc(Self) -> PlatformDesc
  fn cap(Self) -> Cap
  fn flush_submit(Self) -> Int32 raise IoError
  fn submit_wait(Self, timeout_ms : Int32) -> Int32 raise IoError
  fn wake_handle(Self) -> &RemoteWake
  fn clock(Self) -> &Clock
  fn reclaim_idle(Self) -> Unit
  fn close(Self) -> Unit
}

///|
/// Top-level OS / runtime platform backend abstraction.
/// Future OS backends (e.g. HarmonyOS) implement this trait and plug in via
/// `@exec.run_with_driver` / `hio/sys` without changing upper packages.
pub(open) trait Platform {
  fn desc(Self) -> PlatformDesc
  fn probe_topo(Self) -> &Topology raise IoError
  fn new_driver(Self, cfg : DriverCfg) -> &IoDriver raise IoError
  fn new_dialer(Self, driver : &IoDriver) -> &Dialer raise IoError
  fn listen_tcp(
    Self,
    driver : &IoDriver,
    host : String,
    port : Int32,
    cfg : SockCfg,
  ) -> &Listener raise IoError
}
