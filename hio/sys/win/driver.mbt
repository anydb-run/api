///|
/// Thread-safe `PostQueuedCompletionStatus` wakeup handle for `WinDriver`.
pub struct WinWake {
  priv raw : MbWinWake
}

///|
pub impl @trait.RemoteWake for WinWake with fn wake(self) {
  ffi_wake_trigger(self.raw)
}

///|
pub extend WinWake with @trait.RemoteWake::{wake}

///|
pub fn WinWake::spawn_test_thread(self : WinWake, delay_ms : Int32) -> Bool {
  ffi_wake_spawn_test_thread(self.raw, delay_ms) == 0
}

///|
priv struct OpOutcome {
  res : Int32
  err : Int32
  sock : Int64
  peer : String
  bytes : Bytes
}

///|
priv struct PendingWaiter {
  want_socket : Bool
  want_peer : Bool
  want_bytes : Bool
  waiter : @exec.Waiter[OpOutcome]
  outcome_box : Ref[OpOutcome?]
}

///|
const REAP_BATCH_CAP : Int32 = 64

///|
/// Single-threaded Windows IOCP event loop driver.
pub struct WinDriver {
  priv raw : RawWinDrv
  priv clock_val : WinClock
  priv wake_val : WinWake
  priv desc_val : @trait.PlatformDesc
  priv cap_val : @trait.Cap
  priv pending_slots : Array[PendingWaiter?]
  priv pending_gens : Array[Int32]
  priv err_out : FixedArray[Int32]
  priv status_out : FixedArray[Int32]
  priv reap_ids : FixedArray[Int64]
  priv reap_res : FixedArray[Int32]
  priv reap_err : FixedArray[Int32]
  priv mut closed : Bool
}

///|
pub fn WinDriver::new(cfg : @trait.DriverCfg) -> WinDriver raise @trait.IoError {
  cfg.validate()
  let err_out = FixedArray::make(1, 0)
  let raw = ffi_driver_new(err_out)
  if ffi_driver_is_null(raw) != 0 {
    raise io_error_from_wsa(err_out[0], "WinDriver::new")
  }
  let cap_val : @trait.Cap = {
    reactor: Iocp,
    ktls_tx: false,
    ktls_rx: false,
    cpu_pin: true,
    numa_aware: true,
    zero_copy_send: false,
    multishot_accept: false,
    multishot_recv: false,
    registered_fds: false,
  }
  let desc_val : @trait.PlatformDesc = {
    os_name: "windows",
    arch: @utf8.decode_lossy(ffi_arch_name()),
    reactor: Iocp,
    version: @utf8.decode_lossy(ffi_os_version()),
  }
  let wake_val : WinWake = { raw: ffi_wake_get(raw), }
  let drv : WinDriver = {
    raw,
    clock_val: WinClock::new(),
    wake_val,
    desc_val,
    cap_val,
    pending_slots: Array::make(64, None),
    pending_gens: Array::make(64, 0),
    err_out,
    status_out: FixedArray::make(1, 0),
    reap_ids: FixedArray::make(REAP_BATCH_CAP, 0L),
    reap_res: FixedArray::make(REAP_BATCH_CAP, 0),
    reap_err: FixedArray::make(REAP_BATCH_CAP, 0),
    closed: false,
  }
  register_win_driver(drv)
  drv
}

///|
pub fn WinDriver::spawn_wake_test_thread(
  self : WinDriver,
  delay_ms : Int32,
) -> Bool {
  self.wake_val.spawn_test_thread(delay_ms)
}

///|
pub fn WinDriver::in_flight_count(self : WinDriver) -> Int32 {
  if self.closed {
    0
  } else {
    ffi_driver_in_flight(self.raw)
  }
}

///|
pub fn WinDriver::leaked_slot_count(self : WinDriver) -> Int32 {
  if self.closed {
    0
  } else {
    ffi_driver_leaked_slots(self.raw)
  }
}

///|
fn WinDriver::drain_reaped(self : WinDriver) -> Int32 {
  let mut total : Int32 = 0
  for ;; {
    let n = ffi_driver_reap_batch(
      self.raw,
      total,
      self.reap_ids,
      self.reap_res,
      self.reap_err,
      REAP_BATCH_CAP,
    )
    if n <= 0 {
      break
    }
    for k in 0..<n {
      let idx = total + k
      let op_id = self.reap_ids[k]
      let slot = (op_id & 0xFFFF_FFFFL).to_int()
      let gen = (op_id.reinterpret_as_uint64() >> 32).to_int()
      if slot >= 0 &&
        slot < self.pending_slots.length() &&
        self.pending_gens[slot] == gen {
        match self.pending_slots[slot] {
          Some(pw) => {
            self.pending_slots[slot] = None
            let res = self.reap_res[k]
            let err = self.reap_err[k]
            let sock = if pw.want_socket && res >= 0 {
              ffi_driver_reap_socket(self.raw, idx)
            } else {
              -1L
            }
            let peer = if pw.want_peer && res >= 0 {
              @utf8.decode_lossy(ffi_driver_reap_peer(self.raw, idx))
            } else {
              ""
            }
            let bytes = if pw.want_bytes && res > 0 {
              ffi_driver_reap_bytes(self.raw, idx)
            } else {
              b""
            }
            let out : OpOutcome = { res, err, sock, peer, bytes, }
            pw.outcome_box.val = Some(out)
            pw.waiter.resolve(out)
          }
          None => ffi_driver_reap_unconsume(self.raw, idx)
        }
      } else {
        ffi_driver_reap_unconsume(self.raw, idx)
      }
    }
    total += n
    if n < REAP_BATCH_CAP {
      break
    }
  }
  ffi_driver_reap_release(self.raw)
  total
}

///|
pub impl @trait.IoDriver for WinDriver with fn platform_desc(self) {
  self.desc_val
}

///|
pub impl @trait.IoDriver for WinDriver with fn cap(self) {
  self.cap_val
}

///|
pub impl @trait.IoDriver for WinDriver with fn flush_submit(self) {
  if self.closed {
    raise @trait.IoError(kind=InvalidInput, code=-9, msg="WinDriver closed")
  }
  0
}

///|
pub impl @trait.IoDriver for WinDriver with fn submit_wait(self, timeout_ms) {
  if self.closed {
    raise @trait.IoError(kind=InvalidInput, code=-9, msg="WinDriver closed")
  }
  let rc = ffi_driver_wait(self.raw, timeout_ms, self.err_out)
  if rc < 0 {
    raise io_error_from_wsa(self.err_out[0], "submit_wait")
  }
  self.drain_reaped()
}

///|
pub impl @trait.IoDriver for WinDriver with fn wake_handle(self) {
  self.wake_val as &@trait.RemoteWake
}

///|
pub impl @trait.IoDriver for WinDriver with fn clock(self) {
  self.clock_val as &@trait.Clock
}

///|
pub impl @trait.IoDriver for WinDriver with fn reclaim_idle(self) {
  if !self.closed {
    ffi_driver_reclaim(self.raw)
  }
}

///|
pub impl @trait.IoDriver for WinDriver with fn close(self) {
  if !self.closed {
    self.closed = true
    for slot in 0..<self.pending_slots.length() {
      match self.pending_slots[slot] {
        Some(pw) => {
          self.pending_slots[slot] = None
          pw.waiter.reject(@trait.NetError::Closed)
        }
        None => ()
      }
    }
    ffi_driver_close(self.raw)
  }
}

///|
pub extend WinDriver with @trait.IoDriver::{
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
async fn WinDriver::await_op(
  self : WinDriver,
  op_id : Int64,
  want_socket~ : Bool = false,
  want_peer~ : Bool = false,
  want_bytes~ : Bool = false,
  on_cancel~ : (Bool) -> Unit = _ => (),
  on_discard~ : (OpOutcome) -> Unit = _ => (),
) -> OpOutcome {
  let waiter : @exec.Waiter[OpOutcome] = @exec.Waiter()
  let outcome_box : Ref[OpOutcome?] = Ref(None)
  let slot = (op_id & 0xFFFF_FFFFL).to_int()
  let gen = (op_id.reinterpret_as_uint64() >> 32).to_int()
  while self.pending_slots.length() <= slot {
    self.pending_slots.push(None)
    self.pending_gens.push(0)
  }
  self.pending_gens[slot] = gen
  self.pending_slots[slot] = Some({
    want_socket,
    want_peer,
    want_bytes,
    waiter,
    outcome_box,
  })
  let mut returned = false
  errdefer (if !returned {
    if slot < self.pending_slots.length() &&
      self.pending_gens[slot] == gen &&
      self.pending_slots[slot] is Some(_) {
      self.pending_slots[slot] = None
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
