///|
/// Event loop reactor family, extensible via `Custom(String)` for future OSes
/// such as HarmonyOS (`OpenHarmony`) without altering enum exhaustiveness.
#derive(Eq, Debug)
pub(all) enum ReactorKind {
  IoUring
  Epoll
  Kqueue
  Iocp
  WasmCallback
  Mock
  Custom(String)
}

///|
/// Ordered setup capability tier for completion-based event loops.
#derive(Eq, Debug)
pub(all) enum SetupTier {
  Auto
  SingleIssuer
  Taskrun
  TaskrunNoSqarray
  Portable
}

///|
pub impl Default for SetupTier with fn default() -> SetupTier {
  Auto
}

///|
/// How an event loop spends CPU while waiting for completions.
#derive(Eq, Debug)
pub(all) enum PollMode {
  Interrupt
  BusyPoll(us~ : Int32)
  SqPoll(idle_us~ : Int32)
  IoPoll
}

///|
pub impl Default for PollMode with fn default() -> PollMode {
  Interrupt
}

///|
/// Ring geometry and wait policy for constructing an `IoDriver`.
#derive(Eq, Debug)
pub(all) struct DriverCfg {
  sq_cap : Int32
  cq_mult : Int32
  fixed_fd_cap : Int32
  submit_all : Bool
  setup_tier : SetupTier
  poll_mode : PollMode
}

///|
/// Default `DriverCfg`: 256 submission slots, 2x CQ multiplier, no fixed fds,
/// `submit_all = true`, `Auto` setup tier, and `Interrupt` polling.
pub fn DriverCfg::default() -> DriverCfg {
  {
    sq_cap: 256,
    cq_mult: 2,
    fixed_fd_cap: 0,
    submit_all: true,
    setup_tier: Auto,
    poll_mode: Interrupt,
  }
}

///|
pub impl Default for DriverCfg with fn default() -> DriverCfg {
  DriverCfg::default()
}

///|
/// Validates `DriverCfg` before backend initialization.
pub fn DriverCfg::validate(self : DriverCfg) -> Unit raise IoError {
  if self.sq_cap <= 0 {
    raise IoError(
      kind=InvalidInput,
      code=-22,
      msg="submission queue capacity must be positive",
    )
  }
  if self.cq_mult <= 0 {
    raise IoError(
      kind=InvalidInput,
      code=-22,
      msg="completion queue multiplier must be positive",
    )
  }
  if self.fixed_fd_cap < 0 {
    raise IoError(
      kind=InvalidInput,
      code=-22,
      msg="fixed descriptor capacity must be non-negative",
    )
  }
  match self.poll_mode {
    BusyPoll(us~) if us <= 0 =>
      raise IoError(
        kind=InvalidInput,
        code=-22,
        msg="busy-poll budget must be positive",
      )
    SqPoll(idle_us~) if idle_us <= 0 =>
      raise IoError(
        kind=InvalidInput,
        code=-22,
        msg="sqpoll idle budget must be positive",
      )
    _ => ()
  }
}

///|
/// Runtime capability flags advertised by an `IoDriver`.
#derive(Eq, Debug)
pub(all) struct Cap {
  reactor : ReactorKind
  ktls_tx : Bool
  ktls_rx : Bool
  cpu_pin : Bool
  numa_aware : Bool
  zero_copy_send : Bool
  multishot_accept : Bool
  multishot_recv : Bool
  registered_fds : Bool
}

///|
/// Constructs a `Cap` with all optional capabilities disabled.
pub fn Cap::new(reactor : ReactorKind) -> Cap {
  {
    reactor,
    ktls_tx: false,
    ktls_rx: false,
    cpu_pin: false,
    numa_aware: false,
    zero_copy_send: false,
    multishot_accept: false,
    multishot_recv: false,
    registered_fds: false,
  }
}

///|
/// Runtime description of the active platform and reactor.
#derive(Eq, Debug)
pub(all) struct PlatformDesc {
  os_name : String
  arch : String
  reactor : ReactorKind
  version : String
}
