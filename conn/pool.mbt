///|
/// Generic keyed connection pool with per-key SingleFlight dial coalescing.
pub struct Pool[C] {
  priv clients : Map[String, C]
  priv in_flight : Map[String, Ref[Bool]]
  priv flights : @singleflight.Group[String, C?]
  priv is_closed_fn : (C) -> Bool
  priv close_conn : (C) -> Unit
  priv closed_error : () -> Error
  priv mut disposed : Bool
}

///|
/// Create a new keyed connection pool.
pub fn[C] Pool::Pool(
  is_closed~ : (C) -> Bool,
  close_conn~ : (C) -> Unit,
  closed_error~ : () -> Error,
) -> Pool[C] {
  {
    clients: Map([]),
    in_flight: Map([]),
    flights: Group(),
    is_closed_fn: is_closed,
    close_conn,
    closed_error,
    disposed: false,
  }
}

///|
/// Return whether the pool has been closed.
pub fn[C] Pool::is_closed(self : Pool[C]) -> Bool {
  self.disposed
}

///|
/// Return the number of cached connections currently in the pool.
pub fn[C] Pool::length(self : Pool[C]) -> Int32 {
  self.clients.length()
}

///|
/// Acquire a live connection for `key`, coalescing concurrent dials via `@singleflight.Group`.
pub async fn[C] Pool::acquire(
  self : Pool[C],
  key : String,
  open : async () -> C,
) -> C {
  for ;; {
    if self.disposed {
      raise (self.closed_error)()
    }
    if self.clients.get(key) is Some(existing) {
      if !(self.is_closed_fn)(existing) {
        return existing
      }
      self.clients.remove(key)
    }
    let res : C? = self.flights.run(key, () => {
      if self.disposed {
        raise (self.closed_error)()
      }
      if self.clients.get(key) is Some(existing) &&
        !(self.is_closed_fn)(existing) {
        return Some(existing)
      }
      let invalidated : Ref[Bool] = { val: false, }
      self.in_flight[key] = invalidated
      defer (if self.in_flight.get(key) is Some(cur) &&
        physical_equal(cur, invalidated) {
        self.in_flight.remove(key)
      })
      let conn = open()
      if self.disposed {
        (self.close_conn)(conn)
        raise (self.closed_error)()
      }
      if invalidated.val {
        (self.close_conn)(conn)
        return None
      }
      if self.clients.get(key) is Some(prev) && !physical_equal(prev, conn) {
        (self.close_conn)(prev)
      }
      self.clients[key] = conn
      Some(conn)
    }) catch {
      @singleflight.FlightCancelled => None
      err => raise err
    }
    if res is Some(conn) {
      if self.disposed || (self.is_closed_fn)(conn) {
        self.flights.forget(key)
        if self.disposed {
          raise (self.closed_error)()
        }
        continue
      }
      return conn
    }
  }
}

///|
/// Return the currently cached connection for `key` if present and still open,
/// evicting stale closed entries without dialing a new connection.
pub fn[C] Pool::get_if_live(self : Pool[C], key : String) -> C? {
  if self.disposed {
    return None
  }
  if self.clients.get(key) is Some(existing) {
    if !(self.is_closed_fn)(existing) {
      return Some(existing)
    }
    self.clients.remove(key)
  }
  None
}

///|
/// Close and evict the cached connection for `key`, invalidating any in-flight dial.
pub fn[C] Pool::invalidate(self : Pool[C], key : String) -> Unit {
  if self.in_flight.get(key) is Some(flag) {
    flag.val = true
    self.in_flight.remove(key)
  }
  self.flights.forget(key)
  if self.clients.get(key) is Some(c) {
    self.clients.remove(key)
    (self.close_conn)(c)
  }
}

///|
/// Close all pooled connections and mark the pool disposed.
pub fn[C] Pool::close_all(self : Pool[C]) -> Unit {
  if !self.disposed {
    self.disposed = true
    for _, c in self.clients {
      (self.close_conn)(c)
    }
    self.clients.clear()
    for _, flag in self.in_flight {
      flag.val = true
    }
    self.in_flight.clear()
    self.flights.clear()
  }
}
