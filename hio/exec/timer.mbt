///|
/// Monotonic timer min-heap for native / mock / virtual-clock execution plus
/// optional JS host timer callbacks (Cloudflare Workers).

///|
priv struct TimerHost {
  mut set_fn : ((Int32, Int32) -> Unit)?
  mut cancel_fn : ((Int32) -> Unit)?
}

///|
let timer_host : TimerHost = { set_fn: None, cancel_fn: None, }

///|
priv struct PendingTimer {
  id : UInt64
  deadline_ms : Int64
  coro : Coroutine
  mut handle : @heap.Handle?
  mut cancelled : Bool
}

///|
fn timer_less(a : PendingTimer, b : PendingTimer) -> Bool {
  a.deadline_ms < b.deadline_ms ||
  (a.deadline_ms == b.deadline_ms && a.id < b.id)
}

///|
priv struct TimerState {
  mut next_id : UInt64
  mut next_host_id : Int32
  mut virtual_now : Int64
  host_pending : Map[Int32, PendingTimer]
  heap : @heap.IndexedHeap[PendingTimer]
}

///|
let timer_state : TimerState = {
  next_id: 0UL,
  next_host_id: 0,
  virtual_now: 0L,
  host_pending: Map([]),
  heap: @heap.IndexedHeap::by(timer_less),
}

///|
/// Registers JS host timer callbacks (used by Cloudflare Workers `hio/cf` bridge).
pub fn register_timer_host(
  set_timer~ : (Int32, Int32) -> Unit,
  cancel_timer~ : (Int32) -> Unit,
) -> Unit {
  timer_host.set_fn = Some(set_timer)
  timer_host.cancel_fn = Some(cancel_timer)
}

///|
/// Clears JS host timer callbacks (for tests).
pub fn clear_timer_host() -> Unit {
  timer_host.set_fn = None
  timer_host.cancel_fn = None
}

///|
/// Invoked by JS host when `setTimeout` fires for `timer_id`.
pub fn on_timer_fired(timer_id : Int32) -> Unit {
  match timer_state.host_pending.get(timer_id) {
    Some(timer) => {
      timer_state.host_pending.remove(timer_id)
      if !timer.cancelled {
        let prev = scheduler.loop_active
        scheduler.loop_active = true
        timer.coro.wake()
        pump()
        scheduler.loop_active = prev
      }
    }
    None => ()
  }
}

///|
fn clear_pending_timers() -> Unit {
  while timer_state.heap.pop() is Some((_, timer)) {
    timer.cancelled = true
    timer.handle = None
  }
  timer_state.host_pending.clear()
}

///|
fn next_timer_deadline_ms() -> Int64? {
  while timer_state.heap.peek() is Some((_, timer)) {
    if timer.cancelled {
      let _ = timer_state.heap.pop()
      timer.handle = None
      continue
    }
    return Some(timer.deadline_ms)
  }
  None
}

///|
fn fire_expired_timers(now : Int64) -> Bool {
  let mut fired = false
  while timer_state.heap.peek() is Some((_, timer)) {
    if timer.cancelled {
      let _ = timer_state.heap.pop()
      timer.handle = None
      continue
    }
    if timer.deadline_ms > now {
      break
    }
    let _ = timer_state.heap.pop()
    timer.handle = None
    timer.coro.wake()
    fired = true
  }
  fired
}

///|
fn advance_virtual_timer() -> Bool {
  if timer_host.set_fn is Some(_) {
    return false
  }
  while timer_state.heap.pop() is Some((_, timer)) {
    timer.handle = None
    if !timer.cancelled {
      if timer.deadline_ms > timer_state.virtual_now {
        timer_state.virtual_now = timer.deadline_ms
      }
      @time.set_mock_clock(
        mono_ns=timer_state.virtual_now * 1_000_000L,
        wall_ms=1_700_000_000_000L + timer_state.virtual_now,
      )
      timer.coro.wake()
      return true
    }
  }
  false
}

///|
/// Suspends the current coroutine for `ms` milliseconds.
pub async fn sleep(ms : Int32) -> Unit noraise {
  if ms <= 0 {
    pause()
    return
  }
  let coro = current_coroutine()
  if coro.cancelled && !coro.shielded {
    raise_cancellation_signal()
  }
  timer_state.next_id += 1UL
  let id = timer_state.next_id
  let use_host = scheduler.active_driver is None && timer_host.set_fn is Some(_)
  if use_host {
    for ;; {
      if timer_state.next_host_id == 0x7FFF_FFFF || timer_state.next_host_id < 0 {
        timer_state.next_host_id = 0
      }
      timer_state.next_host_id += 1
      if !timer_state.host_pending.contains(timer_state.next_host_id) {
        break
      }
    }
    let host_id = timer_state.next_host_id
    let timer : PendingTimer = {
      id,
      deadline_ms: 0L,
      coro,
      handle: None,
      cancelled: false,
    }
    timer_state.host_pending[host_id] = timer
    if timer_host.set_fn is Some(set_fn) {
      set_fn(host_id, ms)
    }
    match suspend_check_cancel() {
      Continue => ()
      Cancelled => {
        timer.cancelled = true
        timer_state.host_pending.remove(host_id)
        if timer_host.cancel_fn is Some(cancel_fn) {
          cancel_fn(host_id)
        }
        raise_cancellation_signal()
      }
    }
  } else {
    let timer : PendingTimer = {
      id,
      deadline_ms: @time.recent_ms() + ms.to_int64(),
      coro,
      handle: None,
      cancelled: false,
    }
    timer.handle = Some(timer_state.heap.push(timer))
    match suspend_check_cancel() {
      Continue => ()
      Cancelled => {
        timer.cancelled = true
        if timer.handle is Some(h) {
          ignore(timer_state.heap.remove(h))
          timer.handle = None
        }
        raise_cancellation_signal()
      }
    }
  }
}
