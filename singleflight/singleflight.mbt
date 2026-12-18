///|
/// Errors raised by `singleflight` when an in-flight leader is cancelled.
#derive(Eq, Debug)
pub suberror FlightError {
  FlightCancelled
}

///|
/// Format the error as a human-readable message.
pub fn FlightError::message(self : FlightError) -> String {
  ignore(self)
  "singleflight leader cancelled"
}

///|
/// Single-slot concurrent call deduplication (`SingleFlight` without key map overhead).
pub struct Flight[T] {
  priv mut inflight : @exec.Waiter[T]?
}

///|
/// Create a new single-slot `Flight`.
pub fn[T] Flight::Flight() -> Flight[T] {
  { inflight: None, }
}

///|
/// Returns `true` while a leader call is currently executing.
pub fn[T] Flight::is_active(self : Flight[T]) -> Bool {
  self.inflight is Some(_)
}

///|
/// Detach the currently active waiter (if any) so subsequent callers start a fresh execution
/// without cancelling waiters already attached to the previous run.
pub fn[T] Flight::forget(self : Flight[T]) -> Unit {
  self.inflight = None
}

///|
/// Execute `f` or join the currently active execution if one is already running.
/// Normal errors propagate to all waiters; leader cancellation rejects waiters with
/// `FlightCancelled`, while follower cancellation affects only that follower.
#warnings("-fragile_catch_all")
pub async fn[T] Flight::run(self : Flight[T], f : async () -> T) -> T {
  match self.inflight {
    Some(waiter) => waiter.wait()
    None => {
      let waiter : @exec.Waiter[T] = @exec.Waiter()
      self.inflight = Some(waiter)
      errdefer {
        if self.inflight is Some(cur) && physical_equal(cur, waiter) {
          self.inflight = None
        }
        waiter.reject(FlightCancelled)
      }
      let res = try f() catch {
        err => {
          if self.inflight is Some(cur) && physical_equal(cur, waiter) {
            self.inflight = None
          }
          waiter.reject(err)
          raise err
        }
      } noraise {
        v => v
      }
      if self.inflight is Some(cur) && physical_equal(cur, waiter) {
        self.inflight = None
      }
      waiter.resolve(res)
      res
    }
  }
}

///|
/// Keyed concurrent call deduplication (`Group[K, V]`).
/// Automatically removes completed keys and avoids cleaning up entries replaced via `forget`.
pub struct Group[K, V] {
  priv entries : Map[K, Flight[V]]
}

///|
/// Create a new keyed `Group`.
pub fn[K : Eq + Hash, V] Group::Group() -> Group[K, V] {
  { entries: Map([]), }
}

///|
/// Return the number of currently tracked keys in the group.
pub fn[K, V] Group::length(self : Group[K, V]) -> Int32 {
  self.entries.length()
}

///|
/// Detach all active keys and clear the group map.
pub fn[K, V] Group::clear(self : Group[K, V]) -> Unit {
  for _, fl in self.entries {
    fl.forget()
  }
  self.entries.clear()
}

///|
/// Return whether `key` has an active leader call currently executing.
pub fn[K : Eq + Hash, V] Group::is_active(self : Group[K, V], key : K) -> Bool {
  match self.entries.get(key) {
    Some(fl) => fl.is_active()
    None => false
  }
}

///|
/// Detach any in-flight execution for `key` so new callers start a fresh execution immediately.
pub fn[K : Eq + Hash, V] Group::forget(self : Group[K, V], key : K) -> Unit {
  if self.entries.get(key) is Some(fl) {
    fl.forget()
    self.entries.remove(key)
  }
}

///|
/// Execute `f` once for concurrent callers sharing `key`.
pub async fn[K : Eq + Hash, V] Group::run(
  self : Group[K, V],
  key : K,
  f : async () -> V,
) -> V {
  let fl = match self.entries.get(key) {
    Some(existing) => existing
    None => {
      let created : Flight[V] = Flight()
      self.entries[key] = created
      created
    }
  }
  defer (if !fl.is_active() &&
    self.entries.get(key) is Some(cur) &&
    physical_equal(cur, fl) {
    self.entries.remove(key)
  })
  fl.run(f)
}
