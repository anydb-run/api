///|
/// Linux reactor selection preference.
#derive(Eq, Debug)
pub(all) enum LinuxBackend {
  Auto
  IoUring
  Epoll
}

///|
/// Thread-safe `eventfd` wakeup handle for `LinuxDriver`.
pub struct LinuxWake {
  priv raw : MbLinuxWake
}

///|
pub impl @trait.RemoteWake for LinuxWake with fn wake(self) {
  ffi_wake_trigger(self.raw)
}

///|
pub extend LinuxWake with @trait.RemoteWake::{wake}

///|
/// Spawns a C pthread that triggers `self` after `delay_ms` without touching
/// MoonBit GC/RC (primarily for verifying `RemoteWake` from foreign threads).
pub fn LinuxWake::spawn_test_thread(self : LinuxWake, delay_ms : Int32) -> Bool {
  ffi_wake_spawn_test_thread(self.raw, delay_ms) == 0
}

///|
priv struct OpOutcome {
  res : Int32
  peer : String
  bytes : Bytes
}

///|
priv struct PendingWaiter {
  want_peer : Bool
  want_bytes : Bool
  waiter : @exec.Waiter[OpOutcome]
  outcome_box : Ref[OpOutcome?]
}

///|
const REAP_BATCH_CAP : Int32 = 128

///|
/// Single-threaded Linux event loop driver (`io_uring` with `epoll` fallback).
pub struct LinuxDriver {
  priv raw : RawLinuxDrv
  priv clock_val : LinuxClock
  priv wake_val : LinuxWake
  priv desc_val : @trait.PlatformDesc
  priv cap_val : @trait.Cap
  priv pending_slots : Array[PendingWaiter?]
  priv pending_gens : Array[Int32]
  priv err_out : FixedArray[Int32]
  priv reap_ids : FixedArray[Int64]
  priv reap_res : FixedArray[Int32]
  priv mut closed : Bool
}

///|
fn op_slot(op_id : Int64) -> Int32 {
  (op_id & 0xFFFF_FFFFL).to_int()
}

///|
fn op_gen(op_id : Int64) -> Int32 {
  (op_id.reinterpret_as_uint64() >> 32).to_int()
}

///|
fn LinuxDriver::set_pending(
  self : LinuxDriver,
  op_id : Int64,
  pw : PendingWaiter,
) -> Unit {
  let slot = op_slot(op_id)
  let gen = op_gen(op_id)
  while self.pending_slots.length() <= slot {
    self.pending_slots.push(None)
    self.pending_gens.push(0)
  }
  self.pending_slots[slot] = Some(pw)
  self.pending_gens[slot] = gen
}

///|
fn LinuxDriver::take_pending(
  self : LinuxDriver,
  op_id : Int64,
) -> PendingWaiter? {
  let slot = op_slot(op_id)
  let gen = op_gen(op_id)
  if slot < 0 ||
    slot >= self.pending_slots.length() ||
    self.pending_gens[slot] != gen {
    return None
  }
  let pw = self.pending_slots[slot]
  if pw is Some(_) {
    self.pending_slots[slot] = None
    self.pending_gens[slot] = 0
  }
  pw
}

///|
fn LinuxDriver::has_pending(self : LinuxDriver, op_id : Int64) -> Bool {
  let slot = op_slot(op_id)
  let gen = op_gen(op_id)
  slot >= 0 &&
  slot < self.pending_slots.length() &&
  self.pending_gens[slot] == gen &&
  self.pending_slots[slot] is Some(_)
}

///|
fn setup_tier_to_int(tier : @trait.SetupTier) -> Int32 {
  match tier {
    Auto => 0
    SingleIssuer => 1
    Taskrun => 2
    TaskrunNoSqarray => 3
    Portable => 4
  }
}

///|
fn setup_tier_from_int(v : Int32) -> @trait.SetupTier {
  match v {
    1 => SingleIssuer
    2 => Taskrun
    3 => TaskrunNoSqarray
    _ => Portable
  }
}

///|
pub fn LinuxDriver::spawn_wake_test_thread(
  self : LinuxDriver,
  delay_ms : Int32,
) -> Bool {
  self.wake_val.spawn_test_thread(delay_ms)
}

///|
pub fn LinuxDriver::new(
  cfg : @trait.DriverCfg,
  backend~ : LinuxBackend = Auto,
) -> LinuxDriver raise @trait.IoError {
  cfg.validate()
  let pref : Int32 = match backend {
    Auto => 0
    IoUring => 1
    Epoll => 2
  }
  let (poll_mode, poll_arg) : (Int32, Int32) = match cfg.poll_mode {
    Interrupt => (0, 0)
    BusyPoll(us~) => (1, us)
    SqPoll(idle_us~) => (2, idle_us)
    IoPoll => (3, 0)
  }
  let err_out = FixedArray::make(1, 0)
  let raw = ffi_driver_new(
    pref,
    cfg.sq_cap,
    cfg.cq_mult,
    cfg.fixed_fd_cap,
    if cfg.submit_all {
      1
    } else {
      0
    },
    setup_tier_to_int(cfg.setup_tier),
    poll_mode,
    poll_arg,
    err_out,
  )
  if ffi_driver_is_null(raw) != 0 {
    raise io_error_from_errno(err_out[0], "LinuxDriver::new")
  }
  let reactor : @trait.ReactorKind = if ffi_driver_reactor_kind(raw) == 0 {
    IoUring
  } else {
    Epoll
  }
  let ktls = ffi_ktls_probe() != 0
  let caps_mask = ffi_driver_caps(raw)
  let cap_val : @trait.Cap = {
    reactor,
    ktls_tx: ktls,
    ktls_rx: ktls,
    cpu_pin: true,
    numa_aware: true,
    zero_copy_send: false,
    multishot_accept: (caps_mask & 2) != 0,
    multishot_recv: false,
    registered_fds: (caps_mask & 4) != 0,
  }
  let desc_val : @trait.PlatformDesc = {
    os_name: "linux",
    arch: @utf8.decode_lossy(ffi_arch_name()),
    reactor,
    version: @utf8.decode_lossy(ffi_os_version()),
  }
  let wake_val : LinuxWake = { raw: ffi_wake_get(raw), }
  let drv : LinuxDriver = {
    raw,
    clock_val: LinuxClock::new(),
    wake_val,
    desc_val,
    cap_val,
    pending_slots: [],
    pending_gens: [],
    err_out,
    reap_ids: FixedArray::make(REAP_BATCH_CAP, 0L),
    reap_res: FixedArray::make(REAP_BATCH_CAP, 0),
    closed: false,
  }
  register_linux_driver(drv)
  drv
}

///|
pub fn LinuxDriver::effective_setup_tier(
  self : LinuxDriver,
) -> @trait.SetupTier {
  setup_tier_from_int(ffi_driver_setup_tier(self.raw))
}

///|
pub fn LinuxDriver::sqpoll_active(self : LinuxDriver) -> Bool {
  ffi_driver_sqpoll_active(self.raw) != 0
}

///|
pub fn LinuxDriver::in_flight_count(self : LinuxDriver) -> Int32 {
  if self.closed {
    0
  } else {
    ffi_driver_in_flight(self.raw)
  }
}

///|
pub fn LinuxDriver::leaked_slot_count(self : LinuxDriver) -> Int32 {
  if self.closed {
    0
  } else {
    ffi_driver_leaked_slots(self.raw)
  }
}

///|
fn LinuxDriver::drain_reaped(self : LinuxDriver) -> Int32 {
  let mut total = 0
  for ;; {
    let n = ffi_driver_reap_batch(
      self.raw,
      total,
      self.reap_ids,
      self.reap_res,
      REAP_BATCH_CAP,
    )
    if n <= 0 {
      break
    }
    for i in 0..<n {
      let abs_idx = total + i
      let op_id = self.reap_ids[i]
      match self.take_pending(op_id) {
        Some(pw) => {
          let res = self.reap_res[i]
          let peer = if pw.want_peer && res >= 0 {
            @utf8.decode_lossy(ffi_driver_reap_peer(self.raw, abs_idx))
          } else {
            ""
          }
          let bytes = if pw.want_bytes && res > 0 {
            ffi_driver_reap_bytes(self.raw, abs_idx)
          } else {
            b""
          }
          let out : OpOutcome = { res, peer, bytes, }
          pw.outcome_box.val = Some(out)
          pw.waiter.resolve(out)
        }
        None => ffi_driver_reap_unconsume(self.raw, abs_idx)
      }
    }
    total += n
    if n < REAP_BATCH_CAP {
      break
    }
  }
  if total > 0 {
    ffi_driver_reap_release(self.raw)
  }
  total
}

///|
pub impl @trait.IoDriver for LinuxDriver with fn platform_desc(self) {
  self.desc_val
}

///|
pub impl @trait.IoDriver for LinuxDriver with fn cap(self) {
  self.cap_val
}

///|
pub impl @trait.IoDriver for LinuxDriver with fn flush_submit(self) {
  if self.closed {
    raise @trait.IoError(kind=InvalidInput, code=-9, msg="LinuxDriver closed")
  }
  let rc = ffi_driver_flush(self.raw, self.err_out)
  if rc < 0 {
    raise io_error_from_errno(self.err_out[0], "flush_submit")
  }
  rc
}

///|
pub impl @trait.IoDriver for LinuxDriver with fn submit_wait(self, timeout_ms) {
  if self.closed {
    raise @trait.IoError(kind=InvalidInput, code=-9, msg="LinuxDriver closed")
  }
  let rc = ffi_driver_wait(self.raw, timeout_ms, self.err_out)
  if rc < 0 {
    raise io_error_from_errno(self.err_out[0], "submit_wait")
  }
  self.drain_reaped()
}

///|
pub impl @trait.IoDriver for LinuxDriver with fn wake_handle(self) {
  self.wake_val as &@trait.RemoteWake
}

///|
pub impl @trait.IoDriver for LinuxDriver with fn clock(self) {
  self.clock_val as &@trait.Clock
}

///|
pub impl @trait.IoDriver for LinuxDriver with fn reclaim_idle(self) {
  if !self.closed {
    ffi_driver_reclaim(self.raw)
  }
}

///|
pub impl @trait.IoDriver for LinuxDriver with fn close(self) {
  if !self.closed {
    self.closed = true
    for i in 0..<self.pending_slots.length() {
      if self.pending_slots[i] is Some(pw) {
        self.pending_slots[i] = None
        self.pending_gens[i] = 0
        pw.waiter.reject(@trait.NetError::Closed)
      }
    }
    ffi_driver_close(self.raw)
  }
}

///|
pub extend LinuxDriver with @trait.IoDriver::{
  platform_desc,
  cap,
  flush_submit,
  submit_wait,
  wake_handle,
  clock,
  reclaim_idle,
  close,
}

///|
async fn LinuxDriver::await_op(
  self : LinuxDriver,
  op_id : Int64,
  want_peer~ : Bool = false,
  want_bytes~ : Bool = false,
  on_cancel~ : (Bool) -> Unit = _ => (),
  on_discard~ : (OpOutcome) -> Unit = _ => (),
) -> OpOutcome {
  let waiter : @exec.Waiter[OpOutcome] = @exec.Waiter()
  let outcome_box : Ref[OpOutcome?] = Ref(None)
  self.set_pending(op_id, { want_peer, want_bytes, waiter, outcome_box, })
  let mut returned = false
  errdefer (if !returned {
    if self.has_pending(op_id) {
      ignore(self.take_pending(op_id))
      let cancelled_in_kernel = if !self.closed {
        ffi_op_cancel(self.raw, op_id) != 0
      } else {
        false
      }
      on_cancel(cancelled_in_kernel)
    } else if outcome_box.val is Some(out) {
      on_discard(out)
    }
  })
  let out = waiter.wait()
  returned = true
  out
}

///|
/// Async fd readiness wait (`events`: bit 1 = POLLIN, bit 2 = POLLOUT).
/// TCP backpressure and kTLS use readiness without a queued payload.
pub async fn LinuxDriver::poll_fd(
  self : LinuxDriver,
  fd : Int32,
  events : Int32,
) -> Int32 raise @trait.IoError {
  if self.closed {
    raise @trait.IoError(kind=InvalidInput, code=-9, msg="LinuxDriver closed")
  }
  let op_id = ffi_op_poll_fd(self.raw, fd, events, self.err_out)
  if op_id <= 0L {
    raise io_error_from_errno(self.err_out[0], "poll_fd")
  }
  let out = self.await_op(op_id) catch {
    @trait.IoError::IoError(kind~, code~, msg~) =>
      raise @trait.IoError(kind~, code~, msg~)
    @trait.NetError::Closed =>
      raise @trait.IoError(kind=Interrupted, code=-9, msg="driver closed")
    err => raise @trait.IoError(kind=Other, code=-1, msg="poll_fd: \{err}")
  }
  if out.res < 0 {
    raise io_error_from_errno(-out.res, "poll_fd")
  }
  out.res
}
