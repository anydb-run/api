///|
/// Single-mode `%async.run` / `%async.suspend` coroutine scheduler shared across
/// native (`io_uring` / `kqueue` / `IOCP`), Cloudflare `wasm-gc`, and `hio/mock`.

///|
priv enum SuspendResult {
  Continue
  Cancelled
}

///|
async fn[T] async_suspend(cb : ((T) -> Unit) -> Unit) -> T noraise + nocancel = "%async.suspend"

///|
fn run_async(f : async () -> Unit noraise + nocancel) = "%async.run"

///|
async fn[X] raise_cancellation_signal() -> X noraise = "%async.raise_cancellation_signal"

///|
async fn[X] capture_cancellation(
  f : async () -> X,
  handler~ : async () -> X nocancel,
) -> X nocancel = "%async.capture_cancellation"

///|
priv enum CoroState {
  Done
  Fail(Error)
  Cancelled
  Running
  Suspend((SuspendResult) -> Unit)
}

///|
priv struct Coroutine {
  mut state : CoroState
  mut shielded : Bool
  mut cancelled : Bool
  mut ready : Bool
  mut tg_idx : Int32
  downstream : Array[Coroutine]
}

///|
priv struct Scheduler {
  mut curr_coro : Coroutine?
  run_later : @deque.Deque[Coroutine]
  mut pumping : Bool
  mut loop_active : Bool
  mut active_driver : &@trait.IoDriver?
}

///|
let scheduler : Scheduler = {
  curr_coro: None,
  run_later: @deque.Deque([]),
  pumping: false,
  loop_active: false,
  active_driver: None,
}

///|
fn current_coroutine() -> Coroutine {
  match scheduler.curr_coro {
    Some(c) => c
    None =>
      abort(
        "hio/exec requires an active @sys.run / @exec.run_with_driver / @exec.run_test loop",
      )
  }
}

///|
#inline
fn Coroutine::wake(self : Coroutine) -> Unit {
  if !self.ready && self.state is Suspend(_) {
    self.ready = true
    scheduler.run_later.push_back(self)
  }
}

///|
fn Coroutine::cancel(self : Coroutine) -> Unit {
  self.cancelled = true
  if !self.shielded {
    self.wake()
  }
}

///|
/// Returns `true` if the current coroutine has been cancelled and is not shielded.
pub fn is_being_cancelled() -> Bool {
  match scheduler.curr_coro {
    Some(coro) => coro.cancelled && !coro.shielded
    None => false
  }
}

///|
/// Yields execution to the scheduler run queue until the next reschedule slice.
pub async fn pause() -> Unit noraise {
  let coro = current_coroutine()
  if coro.cancelled && !coro.shielded {
    raise_cancellation_signal()
  }
  let result : SuspendResult = async_suspend(cont => {
    coro.state = Suspend(cont)
    coro.ready = true
    scheduler.run_later.push_back(coro)
  })
  match result {
    Continue => ()
    Cancelled => raise_cancellation_signal()
  }
}

///|
async fn suspend_check_cancel() -> SuspendResult noraise + nocancel {
  let coro = current_coroutine()
  if coro.cancelled && !coro.shielded {
    return Cancelled
  }
  async_suspend(cont => coro.state = Suspend(cont))
}

///|
async fn suspend() -> Unit noraise {
  match suspend_check_cancel() {
    Continue => ()
    Cancelled => raise_cancellation_signal()
  }
}

///|
fn spawn_coro(f : async () -> Unit) -> Coroutine {
  let coro : Coroutine = {
    state: Running,
    ready: true,
    shielded: false,
    cancelled: false,
    tg_idx: -1,
    downstream: [],
  }
  fn run(_ : SuspendResult) {
    run_async(() => {
      try capture_cancellation(f, handler=() => coro.state = Cancelled) catch {
        err => coro.state = Fail(err)
      } noraise {
        _ if coro.state is Running => coro.state = Done
        _ => ()
      }
      for d in coro.downstream {
        d.wake()
      }
      coro.downstream.clear()
    })
  }

  coro.state = Suspend(run)
  scheduler.run_later.push_back(coro)
  coro
}

///|
fn Coroutine::unwrap_result(self : Coroutine) -> SuspendResult raise {
  match self.state {
    Done => Continue
    Cancelled => Cancelled
    Fail(err) => raise err
    Running | Suspend(_) => abort("coroutine not finished")
  }
}

///|
async fn Coroutine::wait_coro(self : Coroutine) -> SuspendResult {
  let curr = current_coroutine()
  match self.state {
    Done => return Continue
    Cancelled => return Cancelled
    Fail(err) => raise err
    Running | Suspend(_) => ()
  }
  self.downstream.push(curr)
  defer (for i, d in self.downstream {
    if physical_equal(d, curr) {
      let last = self.downstream.pop().unwrap()
      if i < self.downstream.length() {
        self.downstream[i] = last
      }
      break
    }
  })
  suspend()
  self.unwrap_result()
}

///|
fn Coroutine::check_error(self : Coroutine) -> Unit raise {
  match self.state {
    Fail(err) => raise err
    Done | Cancelled | Running | Suspend(_) => ()
  }
}

///|
/// Shields `f` from cancellation while executing.
pub async fn[X] protect_from_cancel(f : async () -> X) -> X nocancel {
  let coro = current_coroutine()
  capture_cancellation(handler=() => abort("shielded coroutine cancelled"), () => {
    if coro.shielded {
      f()
    } else {
      coro.shielded = true
      defer {
        coro.shielded = false
      }
      f()
    }
  })
}

///|
/// Executes `f`, returning `None` if cancelled instead of propagating cancellation.
pub async fn[X] handle_cancellation(f : async () -> X) -> X? {
  capture_cancellation(handler=() => None, () => Some(f()))
}

///|
fn reschedule_slice() -> Unit {
  let n = scheduler.run_later.length()
  for _ in 0..<n {
    guard scheduler.run_later.pop_front() is Some(coro) else { break }
    coro.ready = false
    guard coro.state is Suspend(cont) else { continue }
    coro.state = Running
    let prev = scheduler.curr_coro
    scheduler.curr_coro = Some(coro)
    if coro.cancelled && !coro.shielded {
      cont(Cancelled)
    } else {
      cont(Continue)
    }
    scheduler.curr_coro = prev
  }
}

///|
/// Pumps all ready coroutines currently queued on the scheduler.
pub fn pump() -> Unit {
  if scheduler.pumping {
    return
  }
  scheduler.pumping = true
  defer {
    scheduler.pumping = false
  }
  while !scheduler.run_later.is_empty() {
    reschedule_slice()
  }
}

///|
/// Spawns a top-level async task driven by the callback scheduler (Cloudflare Workers).
pub fn spawn_root(
  f : async () -> Unit,
  on_ok~ : () -> Unit,
  on_err~ : (Error) -> Unit,
) -> Unit {
  let prev_active = scheduler.loop_active
  scheduler.loop_active = true
  let _ = spawn_coro(() => {
    try f() catch {
      err => on_err(err)
    } noraise {
      _ => on_ok()
    }
  })
  pump()
  scheduler.loop_active = prev_active
}

///|
fn tick_now_ms(driver : &@trait.IoDriver, is_os_driver : Bool) -> Int64 {
  if is_os_driver {
    @time.update()
  } else {
    let clk = driver.clock()
    let ns = clk.mono_now_ns()
    @time.set_mock_clock(mono_ns=ns, wall_ms=clk.wall_now_ms())
    ns / 1_000_000L
  }
}

///|
/// Runs `f` on the single-threaded coroutine scheduler driven by `driver`,
/// pumping ready tasks, expiring monotonic timers, and calling `driver.submit_wait`.
pub fn run_with_driver(
  driver : &@trait.IoDriver,
  f : async () -> Unit,
) -> Unit raise {
  let is_os_driver = driver.platform_desc().reactor
    is (IoUring | Epoll | Kqueue | Iocp)
  let prev_active = scheduler.loop_active
  let prev_driver = scheduler.active_driver
  let prev_curr = scheduler.curr_coro
  let prev_pumping = scheduler.pumping
  scheduler.loop_active = true
  scheduler.active_driver = Some(driver)
  scheduler.curr_coro = None
  scheduler.pumping = false
  defer {
    if !prev_active {
      while scheduler.run_later.pop_front() is Some(coro) {
        coro.ready = false
      }
      clear_pending_timers()
    }
    if !is_os_driver {
      @time.clear_mock_clock()
    }
    scheduler.loop_active = prev_active
    scheduler.active_driver = prev_driver
    scheduler.curr_coro = prev_curr
    scheduler.pumping = prev_pumping
  }
  let mut done = false
  let mut failure : Error? = None
  let _ = spawn_coro(() => {
    try f() catch {
      err => failure = Some(err)
    } noraise {
      _ => ()
    }
    done = true
  })
  let mut last_reclaim_ms = tick_now_ms(driver, is_os_driver)
  while !done {
    pump()
    let now = tick_now_ms(driver, is_os_driver)
    if !timer_state.heap.is_empty() && fire_expired_timers(now) {
      pump()
    }
    if done {
      break
    }
    if now - last_reclaim_ms >= 1000L {
      driver.reclaim_idle()
      last_reclaim_ms = now
    }
    let timeout_ms : Int32 = if !scheduler.run_later.is_empty() {
      0
    } else if timer_state.heap.is_empty() {
      -1
    } else {
      match next_timer_deadline_ms() {
        Some(deadline) => {
          let diff = deadline - now
          if diff <= 0L {
            0
          } else if diff > 0x7FFF_FFFFL {
            0x7FFF_FFFF
          } else {
            diff.to_int()
          }
        }
        None => -1
      }
    }
    if is_os_driver && timeout_ms != 0 {
      @time.mark_wall_stale()
    }
    let _ = driver.submit_wait(timeout_ms)
    let after = tick_now_ms(driver, is_os_driver)
    if !timer_state.heap.is_empty() {
      ignore(fire_expired_timers(after))
    }
  }
  match failure {
    Some(err) => raise err
    None => ()
  }
}

///|
/// Runs an async test to completion using a deterministic virtual timer clock
/// across all targets (`native`, `wasm`, `wasm-gc`, `js`).
pub fn run_test(f : async () -> Unit) -> Unit raise {
  let prev_active = scheduler.loop_active
  let prev_driver = scheduler.active_driver
  let prev_curr = scheduler.curr_coro
  let prev_pumping = scheduler.pumping
  scheduler.loop_active = true
  scheduler.active_driver = None
  scheduler.curr_coro = None
  scheduler.pumping = false
  timer_state.virtual_now = 0L
  @time.set_mock_clock(mono_ns=0L, wall_ms=1_700_000_000_000L)
  defer {
    if !prev_active {
      while scheduler.run_later.pop_front() is Some(coro) {
        coro.ready = false
      }
      clear_pending_timers()
    }
    @time.clear_mock_clock()
    scheduler.loop_active = prev_active
    scheduler.active_driver = prev_driver
    scheduler.curr_coro = prev_curr
    scheduler.pumping = prev_pumping
  }
  let mut done = false
  let mut failure : Error? = None
  let _ = spawn_coro(() => {
    try f() catch {
      err => failure = Some(err)
    } noraise {
      _ => ()
    }
    done = true
  })
  while !done {
    pump()
    if done {
      break
    }
    if !advance_virtual_timer() {
      abort("@exec.run_test deadlocked: no ready tasks and no pending timers")
    }
  }
  match failure {
    Some(err) => raise err
    None => ()
  }
}
