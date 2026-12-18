///|
/// Capacity-bounded async connection pool with idle reuse, acquire timeout,
/// return-time health validation, and immediate waiter wakeup on close.
pub struct BoundedPool[C] {
  priv max_size : Int32
  priv acquire_timeout_ms : Int32
  priv mut in_use : Int32
  priv cond : @exec.Cond
  priv idle : Array[C]
  priv mut total : Int32
  priv mut closed : Bool
  priv open : async () -> C
  priv is_healthy : (C) -> Bool
  priv close_conn : (C) -> Unit
  priv closed_error : () -> Error
  priv timeout_error : (() -> Error)?
}

///|
/// Create a new bounded connection pool.
pub fn[C] BoundedPool::BoundedPool(
  max_size~ : Int32 = 8,
  acquire_timeout_ms~ : Int32 = 5000,
  open~ : async () -> C,
  is_healthy~ : (C) -> Bool,
  close_conn~ : (C) -> Unit,
  closed_error~ : () -> Error,
  timeout_error~ : (() -> Error)? = None,
) -> BoundedPool[C] {
  let limit = if max_size <= 0 { 1 } else { max_size }
  {
    max_size: limit,
    acquire_timeout_ms,
    in_use: 0,
    cond: Cond(),
    idle: [],
    total: 0,
    closed: false,
    open,
    is_healthy,
    close_conn,
    closed_error,
    timeout_error,
  }
}

///|
/// Return whether the pool has been closed.
pub fn[C] BoundedPool::is_closed(self : BoundedPool[C]) -> Bool {
  self.closed
}

///|
/// Return the number of idle connections currently stored in the pool.
pub fn[C] BoundedPool::idle_count(self : BoundedPool[C]) -> Int32 {
  self.idle.length()
}

///|
/// Return the total number of live connections tracked by the pool.
pub fn[C] BoundedPool::total_count(self : BoundedPool[C]) -> Int32 {
  self.total
}

///|
/// Close the pool, dispose of all idle connections, and wake all waiting callers.
pub fn[C] BoundedPool::close(self : BoundedPool[C]) -> Unit {
  if !self.closed {
    self.closed = true
    while self.idle.pop() is Some(c) {
      (self.close_conn)(c)
      if self.total > 0 {
        self.total -= 1
      }
    }
    self.cond.broadcast()
  }
}

///|
fn[C] BoundedPool::release_slot(self : BoundedPool[C]) -> Unit {
  if self.in_use > 0 {
    self.in_use -= 1
  }
  self.cond.signal()
}

///|
async fn[C] BoundedPool::acquire_slot(
  self : BoundedPool[C],
  on_acquired : () -> Unit,
) -> Unit {
  while self.in_use >= self.max_size {
    if self.closed {
      raise (self.closed_error)()
    }
    self.cond.wait()
  }
  if self.closed {
    raise (self.closed_error)()
  }
  self.in_use += 1
  on_acquired()
}

///|
fn[C] BoundedPool::pop_healthy_idle(self : BoundedPool[C]) -> C? {
  while self.idle.pop() is Some(c) {
    if (self.is_healthy)(c) {
      return Some(c)
    }
    (self.close_conn)(c)
    if self.total > 0 {
      self.total -= 1
    }
  }
  None
}

///|
fn[C] BoundedPool::timeout_err(
  self : BoundedPool[C],
  fallback : @exec.TimeoutError,
) -> Error {
  match self.timeout_error {
    Some(mk) => mk()
    None => fallback
  }
}

///|
async fn[C] BoundedPool::checkout(self : BoundedPool[C]) -> C {
  if self.closed {
    raise (self.closed_error)()
  }
  let mut acquired = false
  errdefer (if acquired { self.release_slot() })
  let deadline = if self.acquire_timeout_ms > 0 {
    @time.recent_ms() + self.acquire_timeout_ms.to_int64()
  } else {
    0L
  }
  if self.acquire_timeout_ms > 0 {
    @exec.with_timeout(self.acquire_timeout_ms, () => {
      self.acquire_slot(() => acquired = true)
    }) catch {
      @exec.TimeoutError as e => raise self.timeout_err(e)
      err => raise err
    }
  } else {
    self.acquire_slot(() => acquired = true)
  }
  if self.closed {
    raise (self.closed_error)()
  }
  match self.pop_healthy_idle() {
    Some(c) => c
    None => {
      let c = if self.acquire_timeout_ms > 0 {
        let left = (deadline - @time.recent_ms()).to_int()
        if left <= 0 && self.timeout_error is Some(mk) {
          raise mk()
        }
        let rem = if left > 0 { left } else { 1 }
        @exec.with_timeout(rem, () => (self.open)()) catch {
          @exec.TimeoutError as e => raise self.timeout_err(e)
          err => raise err
        }
      } else {
        (self.open)()
      }
      if self.closed {
        (self.close_conn)(c)
        raise (self.closed_error)()
      }
      self.total += 1
      c
    }
  }
}

///|
fn[C] BoundedPool::checkin(self : BoundedPool[C], c : C) -> Unit {
  if !self.closed && (self.is_healthy)(c) && self.idle.length() < self.max_size {
    self.idle.push(c)
  } else {
    (self.close_conn)(c)
    if self.total > 0 {
      self.total -= 1
    }
  }
  self.release_slot()
}

///|
/// Borrow a checked-out connection, run `f(conn)`, and return it cleanly
/// (closing and discarding it if unhealthy or the pool is closed).
pub async fn[C, T] BoundedPool::with_conn(
  self : BoundedPool[C],
  f : async (C) -> T,
) -> T {
  let c = self.checkout()
  defer self.checkin(c)
  f(c)
}
