///|
/// Unbounded FIFO async queue with synchronous non-blocking `put`
/// and cancellation-safe async `get`.

///|
#derive(Eq, Debug)
pub suberror QueueClosed

///|
pub fn QueueClosed::message(self : QueueClosed) -> String {
  ignore(self)
  "queue closed"
}

///|
pub struct Queue[X] {
  priv items : @deque.Deque[X]
  priv cond : Cond
  priv mut closed : Bool
}

///|
pub fn[X] Queue::Queue() -> Queue[X] {
  { items: @deque.Deque([]), cond: Cond(), closed: false, }
}

///|
pub fn[X] Queue::put(self : Queue[X], item : X) -> Unit {
  if self.closed {
    return
  }
  self.items.push_back(item)
  self.cond.signal()
}

///|
pub fn[X] Queue::try_get(self : Queue[X]) -> X? {
  self.items.pop_front()
}

///|
pub async fn[X] Queue::get(self : Queue[X]) -> X {
  errdefer (if !self.items.is_empty() { self.cond.signal() })
  while self.items.is_empty() {
    if self.closed {
      raise QueueClosed
    }
    self.cond.wait()
  }
  match self.items.pop_front() {
    Some(item) => item
    None => abort("unreachable empty queue")
  }
}

///|
pub fn[X] Queue::close(self : Queue[X]) -> Unit {
  if !self.closed {
    self.closed = true
    self.cond.broadcast()
  }
}

///|
pub fn[X] Queue::is_closed(self : Queue[X]) -> Bool {
  self.closed
}

///|
pub fn[X] Queue::is_empty(self : Queue[X]) -> Bool {
  self.items.is_empty()
}

///|
pub fn[X] Queue::length(self : Queue[X]) -> Int32 {
  self.items.length()
}

///|
priv enum WaiterState[X] {
  Pending
  Resolved(X)
  Rejected(Error)
}

///|
/// One-shot asynchronous promise/waiter bridging callbacks and coroutines.
pub struct Waiter[X] {
  priv mut state : WaiterState[X]
  priv cond : Cond
}

///|
pub fn[X] Waiter::Waiter() -> Waiter[X] {
  { state: Pending, cond: Cond(), }
}

///|
pub fn[X] Waiter::is_done(self : Waiter[X]) -> Bool {
  !(self.state is Pending)
}

///|
pub fn[X] Waiter::resolve(self : Waiter[X], value : X) -> Unit {
  if self.state is Pending {
    self.state = Resolved(value)
    self.cond.broadcast()
  }
}

///|
pub fn[X] Waiter::reject(self : Waiter[X], err : Error) -> Unit {
  if self.state is Pending {
    self.state = Rejected(err)
    self.cond.broadcast()
  }
}

///|
pub async fn[X] Waiter::wait(self : Waiter[X]) -> X {
  while self.state is Pending {
    self.cond.wait()
  }
  match self.state {
    Resolved(value) => value
    Rejected(err) => raise err
    Pending => abort("unreachable pending waiter")
  }
}
