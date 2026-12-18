///|
priv struct Box[T] {
  mut val : T
}

///|
priv suberror Boom {
  Boom(String)
}

///|
async fn test_all_and_concurrency() -> Unit {
  let log : Array[String] = []
  let res = @exec.all([
    () => {
      @exec.sleep(30)
      log.push("slow")
      1
    },
    () => {
      @exec.sleep(5)
      log.push("fast")
      2
    },
    () => {
      @exec.sleep(15)
      log.push("mid")
      3
    },
  ])
  assert_eq(res, [1, 2, 3])
  assert_eq(log, ["fast", "mid", "slow"])
}

///|
async fn test_race_cancels_loser() -> Unit {
  let cleaned : Box[Bool] = { val: false, }
  let winner = @exec.race([
    () => {
      defer {
        cleaned.val = true
      }
      @exec.sleep(200)
      "slow"
    },
    () => {
      @exec.sleep(10)
      "fast"
    },
  ])
  assert_eq(winner, "fast")
  assert_true(cleaned.val)
}

///|
async fn test_race_allow_failure() -> Unit {
  let winner = @exec.race(allow_failure=true, [
    () => {
      @exec.sleep(5)
      raise Boom("first failed")
    },
    () => {
      @exec.sleep(20)
      "recovered"
    },
  ])
  assert_eq(winner, "recovered")
}

///|
async fn test_with_timeout_and_defer() -> Unit {
  let cleaned : Box[Bool] = { val: false, }
  let opt = @exec.with_timeout_opt(15, () => {
    defer {
      cleaned.val = true
    }
    @exec.sleep(200)
    42
  })
  assert_eq(opt, None)
  assert_true(cleaned.val)

  let fast = @exec.with_timeout(100, () => {
    @exec.sleep(5)
    99
  })
  assert_eq(fast, 99)

  let mut timed_out = false
  try {
    let _ = @exec.with_timeout(10, () => {
      @exec.sleep(100)
      1
    })
  } catch {
    @exec.TimeoutError => timed_out = true
    err => raise err
  }
  assert_true(timed_out)
}

///|
async fn test_sync_primitives_and_waiter() -> Unit {
  let mutex = @exec.Mutex()
  let sem = @exec.Semaphore(2, initial_value=1)
  let q : @exec.Queue[Int32] = @exec.Queue()
  let waiter : @exec.Waiter[String] = @exec.Waiter()
  let counter : Box[Int32] = { val: 0, }
  @exec.with_task_group() <| tg => {
    tg.spawn_bg() <| () => {
      mutex.with_lock(() => {
        @exec.sleep(10)
        counter.val += 1
      })
    }
    tg.spawn_bg() <| () => { mutex.with_lock(() => counter.val += 10) }
    tg.spawn_bg() <| () => {
      sem.acquire()
      defer sem.release()
      @exec.sleep(15)
      q.put(7)
      waiter.resolve("done")
    }
    assert_eq(q.get(), 7)
    assert_eq(waiter.wait(), "done")
  }
  assert_eq(counter.val, 11)
}

///|
async fn test_protect_from_cancel() -> Unit {
  let protected_ran : Box[Bool] = { val: false, }
  let res = @exec.with_timeout_opt(10, () => {
    @exec.protect_from_cancel(() => {
      @exec.sleep(25)
      protected_ran.val = true
      123
    })
  })
  assert_true(protected_ran.val)
  assert_eq(res, Some(123))
}

///|
async fn test_ergonomics_join_race_retry() -> Unit {
  let (a, b) = @exec.join2(
    () => {
      @exec.sleep(10)
      42
    },
    () => "hello",
  )
  assert_eq(a, 42)
  assert_eq(b, "hello")
  let (x, y, z) = @exec.join3(() => 1, () => true, () => "z")
  assert_eq(x, 1)
  assert_eq(y, true)
  assert_eq(z, "z")
  let winner = @exec.race2(
    () => {
      @exec.sleep(100)
      10
    },
    () => {
      @exec.sleep(5)
      "fast"
    },
  )
  assert_eq(winner, @exec.Either::Right("fast"))
  let mapped = @exec.map_concurrent([1, 2, 3, 4], max_concurrency=2, item => {
    @exec.sleep(5)
    item * 10
  })
  assert_eq(mapped, [10, 20, 30, 40])
  let attempts : Box[Int32] = { val: 0, }
  let retried = @exec.retry(max_attempts=4, base_ms=5, max_ms=20, () => {
    attempts.val += 1
    if attempts.val < 3 {
      raise Boom("transient")
    }
    "recovered"
  })
  assert_eq(retried, "recovered")
  assert_eq(attempts.val, 3)
}

///|
priv struct StubClock {
  mut now_ms : Int64
}

///|
impl @trait.Clock for StubClock with fn mono_now_ns(self) {
  self.now_ms * 1_000_000L
}

///|
impl @trait.Clock for StubClock with fn wall_now_ms(self) {
  self.now_ms
}

///|
priv struct StubWake {
  mut wakes : Int32
}

///|
impl @trait.RemoteWake for StubWake with fn wake(self) {
  self.wakes += 1
}

///|
priv struct StubDriver {
  clock : StubClock
  wake : StubWake
  mut waits : Int32
}

///|
impl @trait.IoDriver for StubDriver with fn platform_desc(_self) {
  { os_name: "stub", arch: "test", reactor: Mock, version: "1.0", }
}

///|
impl @trait.IoDriver for StubDriver with fn cap(_self) {
  @trait.Cap::new(Mock)
}

///|
impl @trait.IoDriver for StubDriver with fn flush_submit(_self) {
  0
}

///|
impl @trait.IoDriver for StubDriver with fn submit_wait(self, timeout_ms) {
  self.waits += 1
  if timeout_ms > 0 {
    self.clock.now_ms += timeout_ms.to_int64()
  }
  0
}

///|
impl @trait.IoDriver for StubDriver with fn wake_handle(self) {
  self.wake as &@trait.RemoteWake
}

///|
impl @trait.IoDriver for StubDriver with fn clock(self) {
  self.clock as &@trait.Clock
}

///|
impl @trait.IoDriver for StubDriver with fn reclaim_idle(_self) {
  ()
}

///|
impl @trait.IoDriver for StubDriver with fn close(_self) {
  ()
}

///|
test "run_with_driver executes full coroutine suite and restores loop flag" {
  assert_true(!@exec.is_hio_loop_active())
  let driver : StubDriver = {
    clock: { now_ms: 1000L, },
    wake: { wakes: 0, },
    waits: 0,
  }
  let pre_mutex = @exec.Mutex()
  let pre_queue : @exec.Queue[Int32] = @exec.Queue()
  pre_queue.put(99)

  @exec.run_with_driver(driver as &@trait.IoDriver, () => {
    assert_true(@exec.is_hio_loop_active())
    assert_eq(@time.recent_ms(), 1000L)
    pre_mutex.with_lock(() => assert_eq(pre_queue.get(), 99))
    test_all_and_concurrency()
    test_race_cancels_loser()
    test_race_allow_failure()
    test_with_timeout_and_defer()
    test_sync_primitives_and_waiter()
    test_protect_from_cancel()
    test_ergonomics_join_race_retry()
  })
  assert_true(!@exec.is_hio_loop_active())
  assert_true(driver.waits > 0)
  (driver as &@trait.IoDriver).wake_handle().wake()
  assert_eq(driver.wake.wakes, 1)
}

///|
priv struct FailWaitDriver {
  clock : StubClock
  wake : StubWake
}

///|
impl @trait.IoDriver for FailWaitDriver with fn platform_desc(_self) {
  { os_name: "stub", arch: "test", reactor: Mock, version: "1.0", }
}

///|
impl @trait.IoDriver for FailWaitDriver with fn cap(_self) {
  @trait.Cap::new(Mock)
}

///|
impl @trait.IoDriver for FailWaitDriver with fn flush_submit(_self) {
  0
}

///|
impl @trait.IoDriver for FailWaitDriver with fn submit_wait(_self, _timeout_ms) {
  raise @trait.IoError(kind=WouldBlock, code=-11, msg="mock deadlock")
}

///|
impl @trait.IoDriver for FailWaitDriver with fn wake_handle(self) {
  self.wake as &@trait.RemoteWake
}

///|
impl @trait.IoDriver for FailWaitDriver with fn clock(self) {
  self.clock as &@trait.Clock
}

///|
impl @trait.IoDriver for FailWaitDriver with fn reclaim_idle(_self) {
  ()
}

///|
impl @trait.IoDriver for FailWaitDriver with fn close(_self) {
  ()
}

///|
test "register_driver_hooks reentrancy guard and clear_driver_hooks" {
  defer @exec.clear_driver_hooks()
  @exec.clear_driver_hooks()
  assert_true(@exec.driver_hooks() is None)
  assert_true(!@exec.is_hio_loop_active())

  // Re-entrant hook calling @exec.is_hio_loop_active() must not infinite-recurse
  @exec.register_driver_hooks({
    is_active: () => @exec.is_hio_loop_active(),
    dial: (_h, _p, _tls, _tls_config) => raise @trait.NetError::Closed,
    listen: (_h, _p, _cfg) => {
      raise @trait.IoError(kind=Unsupported, code=-1, msg="stub")
    },
  })
  assert_true(@exec.driver_hooks() is Some(_))
  assert_true(!@exec.is_hio_loop_active())

  // Non-reentrant active hook reports true, then clear_driver_hooks resets it
  @exec.register_driver_hooks({
    is_active: () => true,
    dial: (_h, _p, _tls, _tls_config) => raise @trait.NetError::Closed,
    listen: (_h, _p, _cfg) => {
      raise @trait.IoError(kind=Unsupported, code=-1, msg="stub")
    },
  })
  assert_true(@exec.is_hio_loop_active())

  @exec.clear_driver_hooks()
  assert_true(@exec.driver_hooks() is None)
  assert_true(!@exec.is_hio_loop_active())
}

///|
test "run_with_driver cleans stale timers and ready tasks on abnormal exit" {
  let failing : FailWaitDriver = {
    clock: { now_ms: 5000L, },
    wake: { wakes: 0, },
  }
  let mut caught = false
  @exec.run_with_driver(failing as &@trait.IoDriver, () => @exec.sleep(50)) catch {
    @trait.IoError::IoError(kind=WouldBlock, ..) => caught = true
    err => raise err
  }
  assert_true(caught)
  assert_true(!@exec.is_hio_loop_active())

  // Subsequent run_with_driver starts with clean timer & run_later state
  let ok_driver : StubDriver = {
    clock: { now_ms: 100L, },
    wake: { wakes: 0, },
    waits: 0,
  }
  let mut ran = false
  @exec.run_with_driver(ok_driver as &@trait.IoDriver, () => {
    assert_eq(@time.recent_ms(), 100L)
    @exec.sleep(10)
    assert_eq(@time.recent_ms(), 110L)
    ran = true
  })
  assert_true(ran)
  assert_true(!@exec.is_hio_loop_active())
  ignore(failing.wake.wakes)
}

///|
test "exec run_test virtual clock cross-target suite" {
  assert_true(!@exec.is_hio_loop_active())
  @exec.run_test(() => {
    assert_true(@exec.is_hio_loop_active())
    test_all_and_concurrency()
    test_race_cancels_loser()
    test_race_allow_failure()
    test_with_timeout_and_defer()
    test_sync_primitives_and_waiter()
    test_protect_from_cancel()
    test_ergonomics_join_race_retry()
    // Queue close error message check
    let q : @exec.Queue[Int32] = @exec.Queue()
    q.close()
    let mut closed_msg = ""
    try {
      let _ = q.get()
    } catch {
      @exec.QueueClosed as qc => closed_msg = qc.message()
      err => raise err
    }
    assert_eq(closed_msg, "queue closed")
  })
  assert_true(!@exec.is_hio_loop_active())
}
