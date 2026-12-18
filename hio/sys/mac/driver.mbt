///|
/// Thread-safe `EVFILT_USER` wakeup handle for `MacDriver`.
pub struct MacWake {
  priv raw : MbMacWake
}

///|
pub impl @trait.RemoteWake for MacWake with fn wake(self) {
  ffi_wake_trigger(self.raw)
}

///|
pub extend MacWake with @trait.RemoteWake::{wake}

///|
pub fn MacWake::spawn_test_thread(self : MacWake, delay_ms : Int32) -> Bool {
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
/// Single-threaded macOS `kqueue`/`kevent64` event loop driver.
pub struct MacDriver {
  priv raw : RawMacDrv
  priv clock_val : MacClock
  priv wake_val : MacWake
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
fn MacDriver::set_pending(
  self : MacDriver,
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
fn MacDriver::take_pending(self : MacDriver, op_id : Int64) -> PendingWaiter? {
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
fn MacDriver::has_pending(self : MacDriver, op_id : Int64) -> Bool {
  let slot = op_slot(op_id)
  let gen = op_gen(op_id)
  slot >= 0 &&
  slot < self.pending_slots.length() &&
  self.pending_gens[slot] == gen &&
  self.pending_slots[slot] is Some(_)
}

///|
pub fn MacDriver::new(cfg : @trait.DriverCfg) -> MacDriver raise @trait.IoError {
  cfg.validate()
  let err_out = FixedArray::make(1, 0)
  let raw = ffi_driver_new(err_out)
  if ffi_driver_is_null(raw) != 0 {
    raise io_error_from_errno(err_out[0], "MacDriver::new")
  }
  let cap_val : @trait.Cap = {
    reactor: Kqueue,
    ktls_tx: false,
    ktls_rx: false,
    cpu_pin: true,
    numa_aware: false,
    zero_copy_send: false,
    multishot_accept: false,
    multishot_recv: false,
    registered_fds: false,
  }
  let desc_val : @trait.PlatformDesc = {
    os_name: "macos",
    arch: @utf8.decode_lossy(ffi_arch_name()),
    reactor: Kqueue,
    version: @utf8.decode_lossy(ffi_os_version()),
  }
  let wake_val : MacWake = { raw: ffi_wake_get(raw), }
  let drv : MacDriver = {
    raw,
    clock_val: MacClock::new(),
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
  register_mac_driver(drv)
  drv
}

///|
pub fn MacDriver::spawn_wake_test_thread(
  self : MacDriver,
  delay_ms : Int32,
) -> Bool {
  self.wake_val.spawn_test_thread(delay_ms)
}

///|
pub fn MacDriver::in_flight_count(self : MacDriver) -> Int32 {
  if self.closed {
    0
  } else {
    ffi_driver_in_flight(self.raw)
  }
}

///|
fn MacDriver::drain_reaped(self : MacDriver) -> Int32 {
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
pub impl @trait.IoDriver for MacDriver with fn platform_desc(self) {
  self.desc_val
}

///|
pub impl @trait.IoDriver for MacDriver with fn cap(self) {
  self.cap_val
}

///|
pub impl @trait.IoDriver for MacDriver with fn flush_submit(self) {
  if self.closed {
    raise @trait.IoError(kind=InvalidInput, code=-9, msg="MacDriver closed")
  }
  0
}

///|
pub impl @trait.IoDriver for MacDriver with fn submit_wait(self, timeout_ms) {
  if self.closed {
    raise @trait.IoError(kind=InvalidInput, code=-9, msg="MacDriver closed")
  }
  let rc = ffi_driver_wait(self.raw, timeout_ms, self.err_out)
  if rc < 0 {
    raise io_error_from_errno(self.err_out[0], "submit_wait")
  }
  self.drain_reaped()
}

///|
pub impl @trait.IoDriver for MacDriver with fn wake_handle(self) {
  self.wake_val as &@trait.RemoteWake
}

///|
pub impl @trait.IoDriver for MacDriver with fn clock(self) {
  self.clock_val as &@trait.Clock
}

///|
pub impl @trait.IoDriver for MacDriver with fn reclaim_idle(self) {
  if !self.closed {
    ffi_driver_reclaim(self.raw)
  }
}

///|
pub impl @trait.IoDriver for MacDriver with fn close(self) {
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
pub extend MacDriver with @trait.IoDriver::{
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
async fn MacDriver::await_op(
  self : MacDriver,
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
/// Async fd readiness wait (`events`: bit 1 = EVFILT_READ, bit 2 = EVFILT_WRITE).
pub async fn MacDriver::poll_fd(
  self : MacDriver,
  fd : Int32,
  events : Int32,
) -> Int32 raise @trait.IoError {
  if self.closed {
    raise @trait.IoError(kind=InvalidInput, code=-9, msg="MacDriver closed")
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
