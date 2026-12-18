///|
/// Single-mode synchronization primitives (`Cond`, `Semaphore`, `Mutex`).

///|
priv struct CondWaiter {
  coro : Coroutine
  mut active : Bool
}

///|
pub struct Cond {
  priv mut waiters : @deque.Deque[CondWaiter]
  priv mut dead_waiters : Int32
}

///|
pub fn Cond::Cond() -> Cond {
  { waiters: @deque.Deque([]), dead_waiters: 0, }
}

///|
fn Cond::compact_if_needed(self : Cond) -> Unit {
  if self.dead_waiters >= 16 && self.dead_waiters * 2 >= self.waiters.length() {
    let kept = @deque.Deque([])
    while self.waiters.pop_front() is Some(w) {
      if w.active {
        kept.push_back(w)
      }
    }
    self.waiters = kept
    self.dead_waiters = 0
  }
}

///|
pub async fn Cond::wait(self : Cond) -> Unit noraise {
  let coro = current_coroutine()
  let waiter : CondWaiter = { coro, active: true, }
  self.waiters.push_back(waiter)
  match suspend_check_cancel() {
    Continue => ()
    Cancelled if !waiter.active => {
      self.signal()
      raise_cancellation_signal()
    }
    Cancelled => {
      waiter.active = false
      self.dead_waiters += 1
      self.compact_if_needed()
      raise_cancellation_signal()
    }
  }
}

///|
pub fn Cond::signal(self : Cond) -> Unit {
  while self.waiters.pop_front() is Some(w) {
    if w.active {
      w.active = false
      w.coro.wake()
      return
    }
    if self.dead_waiters > 0 {
      self.dead_waiters -= 1
    }
  }
}

///|
pub fn Cond::broadcast(self : Cond) -> Unit {
  while self.waiters.pop_front() is Some(w) {
    if w.active {
      w.active = false
      w.coro.wake()
    }
  }
  self.dead_waiters = 0
}

///|
pub struct Semaphore {
  priv max_value : Int32
  priv mut count : Int32
  priv cond : Cond
}

///|
pub fn Semaphore::Semaphore(
  max_value : Int32,
  initial_value? : Int32,
) -> Semaphore {
  let init = match initial_value {
    Some(v) => v
    None => max_value
  }
  { max_value, count: init, cond: Cond(), }
}

///|
pub fn Semaphore::try_acquire(self : Semaphore) -> Bool {
  if self.count > 0 {
    self.count -= 1
    true
  } else {
    false
  }
}

///|
pub async fn Semaphore::acquire(self : Semaphore) -> Unit noraise {
  while self.count <= 0 {
    self.cond.wait()
  }
  self.count -= 1
}

///|
pub fn Semaphore::release(self : Semaphore) -> Unit {
  if self.count < self.max_value {
    self.count += 1
    self.cond.signal()
  }
}

///|
pub struct Mutex {
  priv mut locked : Bool
  priv cond : Cond
}

///|
pub fn Mutex::Mutex() -> Mutex {
  { locked: false, cond: Cond(), }
}

///|
pub fn Mutex::try_acquire(self : Mutex) -> Bool {
  if !self.locked {
    self.locked = true
    true
  } else {
    false
  }
}

///|
pub async fn Mutex::acquire(self : Mutex) -> Unit noraise {
  while self.locked {
    self.cond.wait()
  }
  self.locked = true
}

///|
pub fn Mutex::release(self : Mutex) -> Unit {
  if self.locked {
    self.locked = false
    self.cond.signal()
  }
}

///|
/// Execute `f` while holding `Mutex`, always releasing on return, error, or cancellation.
pub async fn[X] Mutex::with_lock(self : Mutex, f : async () -> X) -> X {
  self.acquire()
  defer self.release()
  f()
}
