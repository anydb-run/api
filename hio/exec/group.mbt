///|
/// Single-mode structured concurrency (`TaskGroup`, `Task`, `all`, `race`, `with_timeout`).

///|
#derive(Eq, Debug)
pub suberror TimeoutError

///|
pub fn TimeoutError::message(self : TimeoutError) -> String {
  ignore(self)
  "operation timed out"
}

///|
priv enum TaskGroupState {
  Done
  Fail(Error)
  Cancelled
  Running
}

///|
priv struct GroupDeferBlock(async () -> Unit nocancel)

///|
priv struct Cell[X] {
  mut val : X?
}

///|
pub struct Task[X] {
  priv coro : Coroutine
  priv cell : Cell[X]
}

///|
priv suberror WaitedTaskCancelled

///|
pub async fn[X] Task::wait(self : Task[X]) -> X {
  guard self.coro.wait_coro() is Continue else {
    if is_being_cancelled() {
      raise_cancellation_signal()
    }
    raise WaitedTaskCancelled
  }
  match self.cell.val {
    Some(v) => v
    None => abort("task completed without result")
  }
}

///|
pub fn[X] Task::try_wait(self : Task[X]) -> X? raise {
  self.coro.check_error()
  self.cell.val
}

///|
pub fn[X] Task::cancel(self : Task[X]) -> Unit {
  self.coro.cancel()
}

///|
pub struct TaskGroup {
  priv children : Array[Coroutine]
  priv parent : Coroutine
  priv mut waiting : Int32
  priv mut state : TaskGroupState
  priv group_defer : Array[GroupDeferBlock]
}

///|
fn TaskGroup::remove_child(self : TaskGroup, coro : Coroutine) -> Unit {
  let idx = coro.tg_idx
  if idx >= 0 &&
    idx < self.children.length() &&
    physical_equal(self.children[idx], coro) {
    coro.tg_idx = -1
    let last = self.children.pop().unwrap()
    if idx < self.children.length() {
      self.children[idx] = last
      last.tg_idx = idx
    }
  }
}

///|
fn TaskGroup::spawn_coroutine(
  self : TaskGroup,
  f : async () -> Unit,
  no_wait~ : Bool,
  allow_failure~ : Bool,
) -> Coroutine {
  guard self.state is Running || !self.children.is_empty() else {
    abort("trying to spawn from a terminated task group")
  }
  if !no_wait {
    self.waiting += 1
  }
  async fn worker() {
    let coro = current_coroutine()
    defer {
      self.remove_child(coro)
      if !no_wait {
        self.waiting -= 1
        if self.waiting == 0 && self.state is Running {
          for child in self.children {
            child.cancel()
          }
          self.state = Done
        }
      }
      if self.children.is_empty() {
        self.parent.wake()
      }
    }
    if is_being_cancelled() {
      raise_cancellation_signal()
    }
    f() catch {
      err if allow_failure => raise err
      err => {
        if self.state is Running {
          for child in self.children {
            child.cancel()
          }
          self.state = Fail(err)
        } else if !(self.state is Fail(_)) {
          self.state = Fail(err)
        }
        raise err
      }
    }
  }

  let coro = spawn_coro(worker)
  coro.tg_idx = self.children.length()
  self.children.push(coro)
  if !(self.state is Running) {
    coro.cancel()
  }
  coro
}

///|
pub fn TaskGroup::spawn_bg(
  self : TaskGroup,
  f : async () -> Unit,
  no_wait~ : Bool = false,
  allow_failure~ : Bool = false,
) -> Unit {
  ignore(self.spawn_coroutine(f, no_wait~, allow_failure~))
}

///|
pub fn[X] TaskGroup::spawn(
  self : TaskGroup,
  f : async () -> X,
  no_wait~ : Bool = false,
  allow_failure~ : Bool = false,
) -> Task[X] {
  let cell : Cell[X] = { val: None, }
  let coro = self.spawn_coroutine(
    () => cell.val = Some(f()),
    no_wait~,
    allow_failure~,
  )
  { coro, cell, }
}

///|
pub fn TaskGroup::add_defer(
  self : TaskGroup,
  block : async () -> Unit nocancel,
) -> Unit {
  guard self.state is Running else {
    abort("trying to attach defer to a terminated task group")
  }
  self.group_defer.push(block)
}

///|
pub async fn TaskGroup::return_immediately(self : TaskGroup) -> Unit noraise {
  if self.state is Running {
    self.state = Done
    for child in self.children {
      child.cancel()
    }
  }
  let coro = current_coroutine()
  if coro.cancelled && !coro.shielded {
    raise_cancellation_signal()
  }
}

///|
pub async fn with_task_group(f : async (TaskGroup) -> Unit) -> Unit {
  let tg : TaskGroup = {
    children: [],
    parent: current_coroutine(),
    waiting: 0,
    state: Running,
    group_defer: [],
  }
  tg.spawn_bg(() => f(tg), no_wait=false, allow_failure=false)
  match suspend_check_cancel() {
    Continue => ()
    Cancelled => {
      if tg.state is Running {
        tg.state = Cancelled
      }
      if !tg.children.is_empty() {
        for child in tg.children {
          child.cancel()
        }
        protect_from_cancel(() => suspend())
      }
    }
  }
  if !tg.group_defer.is_empty() {
    protect_from_cancel(() => {
      while tg.group_defer.pop() is Some(GroupDeferBlock(defer_block)) {
        defer_block() catch {
          err => tg.state = Fail(err)
        }
      }
    })
  }
  match tg.state {
    Done => ()
    Fail(err) => raise err
    Cancelled => raise_cancellation_signal()
    Running => abort("task group exited while running")
  }
}

///|
pub async fn[X] all(
  tasks : ArrayView[async () -> X],
  max_concurrency? : Int32,
) -> Array[X] {
  let semaphore = match max_concurrency {
    Some(p) => {
      if p <= 0 {
        abort("max_concurrency must be positive")
      }
      Some(Semaphore(p))
    }
    None => None
  }
  let results : Array[X?] = Array::make(tasks.length(), None)
  with_task_group() <| tg => {
    for i, task in tasks {
      if semaphore is Some(sem) {
        sem.acquire()
      }
      tg.spawn_bg(no_wait=false, allow_failure=false) <| () => {
        defer (if semaphore is Some(sem) { sem.release() })
        results[i] = Some(task())
      }
    }
  }
  results.map(r => r.unwrap())
}

///|
#warnings("-fragile_catch_all")
pub async fn[X] race(
  tasks : ArrayView[async () -> X],
  allow_failure~ : Bool = false,
) -> X {
  if tasks.is_empty() {
    fail("no tasks provided to race()")
  }
  let mut result : X? = None
  let mut last_err : Error? = None
  with_task_group() <| tg => {
    for task in tasks {
      tg.spawn_bg(no_wait=false, allow_failure~) <| () => {
        let v = task() catch {
          e => {
            last_err = Some(e)
            raise e
          }
        }
        if result is None {
          result = Some(v)
          tg.return_immediately()
        }
      }
    }
  }
  match result {
    Some(r) => r
    None =>
      match last_err {
        Some(err) => raise err
        None => fail("race() completed without result")
      }
  }
}

///|
pub async fn[X] with_timeout_opt(ms : Int32, f : async () -> X) -> X? {
  let mut result : X? = None
  let status = handle_cancellation() <| () => {
    with_task_group() <| group => {
      group.spawn_bg(no_wait=true, allow_failure=false) <| () => {
        sleep(ms)
        group.return_immediately()
      }
      result = Some(f())
    }
  }
  match result {
    Some(_) => result
    None if status is Some(_) => None
    None => raise_cancellation_signal()
  }
}

///|
pub async fn[X] with_timeout(ms : Int32, f : async () -> X) -> X {
  match with_timeout_opt(ms, f) {
    Some(result) => result
    None => raise TimeoutError
  }
}
