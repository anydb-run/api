///|
priv struct ActiveConn[C] {
  idx : Int32
  conn : C
}

///|
/// Generic high-availability peer connection manager with SingleFlight failover
/// and conservative read-only retry semantics.
pub struct PeerManager[C] {
  priv peer_set : PeerSet
  priv connect_timeout_ms : Int32
  priv hedge_ms : Int32
  priv dial_one : async (Peer) -> C
  priv is_closed_fn : (C) -> Bool
  priv close_conn : (C) -> Unit
  priv mut active : ActiveConn[C]?
  priv flight : @singleflight.Flight[ActiveConn[C]]
  priv on_failover : ((Peer, Peer?) -> Unit)?
  priv mut disposed : Bool
}

///|
/// Connect to the initial healthy peer from `conf` and return a `PeerManager`.
pub async fn[C] PeerManager::connect(
  conf : PeerConfig,
  is_closed~ : (C) -> Bool,
  close_conn~ : (C) -> Unit,
  on_failover~ : ((Peer, Peer?) -> Unit)? = None,
  dial_one : async (Peer) -> C,
) -> PeerManager[C] {
  let peer_set = PeerSet(
    conf.peers,
    balance=conf.balance,
    base_cooldown_ms=conf.base_cooldown_ms,
    max_cooldown_ms=conf.max_cooldown_ms,
  )
  let (idx, conn) = dial_peer_set(
    peer_set,
    connect_timeout_ms=conf.connect_timeout_ms,
    hedge_ms=conf.hedge_ms,
    close_conn~,
    dial_one,
  )
  {
    peer_set,
    connect_timeout_ms: conf.connect_timeout_ms,
    hedge_ms: conf.hedge_ms,
    dial_one,
    is_closed_fn: is_closed,
    close_conn,
    active: Some({ idx, conn, }),
    flight: Flight(),
    on_failover,
    disposed: false,
  }
}

///|
/// Return whether the peer manager has been closed.
pub fn[C] PeerManager::is_closed(self : PeerManager[C]) -> Bool {
  self.disposed
}

///|
/// Return the currently active peer, if connected and not closed.
pub fn[C] PeerManager::active_peer(self : PeerManager[C]) -> Peer? {
  if self.disposed {
    return None
  }
  match self.active {
    Some(a) => Some(self.peer_set.at(a.idx))
    None => None
  }
}

///|
async fn[C] PeerManager::failover(
  self : PeerManager[C],
  stale : ActiveConn[C]?,
) -> ActiveConn[C] {
  for ;; {
    if self.disposed {
      raise PeerClosed
    }
    if self.active is Some(cur) && !(self.is_closed_fn)(cur.conn) {
      match stale {
        Some(s) if physical_equal(cur.conn, s.conn) => ()
        _ => return cur
      }
    }
    let next = self.flight.run(() => {
      if self.disposed {
        raise PeerClosed
      }
      let old_peer = match self.active {
        Some(s) => {
          let prev = self.peer_set.at(s.idx)
          self.peer_set.mark_fail(s.idx)
          (self.close_conn)(s.conn)
          self.active = None
          Some(prev)
        }
        None => None
      }
      let (idx, conn) = dial_peer_set(
        self.peer_set,
        connect_timeout_ms=self.connect_timeout_ms,
        hedge_ms=self.hedge_ms,
        close_conn=self.close_conn,
        self.dial_one,
      )
      if self.disposed {
        (self.close_conn)(conn)
        raise PeerClosed
      }
      let fresh : ActiveConn[C] = { idx, conn, }
      self.active = Some(fresh)
      if self.on_failover is Some(cb) {
        cb(self.peer_set.at(idx), old_peer)
      }
      fresh
    }) catch {
      @singleflight.FlightCancelled => continue
      err => raise err
    }
    if self.disposed {
      raise PeerClosed
    }
    if !(self.is_closed_fn)(next.conn) {
      return next
    }
  }
}

///|
/// Return a live connection to a healthy peer, failing over if needed.
pub async fn[C] PeerManager::acquire(self : PeerManager[C]) -> C {
  if self.disposed {
    raise PeerClosed
  }
  if self.active is Some(cur) && !(self.is_closed_fn)(cur.conn) {
    return cur.conn
  }
  self.failover(self.active).conn
}

///|
/// Force switching to the next healthy peer.
pub async fn[C] PeerManager::reconnect(self : PeerManager[C]) -> Unit {
  if self.disposed {
    raise PeerClosed
  }
  let _ = self.failover(self.active)
}

///|
/// Close the manager and its active peer connection.
pub fn[C] PeerManager::close(self : PeerManager[C]) -> Unit {
  if !self.disposed {
    self.disposed = true
    if self.active is Some(a) {
      (self.close_conn)(a.conn)
      self.active = None
    }
  }
}

///|
/// Execute `op` against the active connection. If `op` raises a transport error
/// (per `is_transport_err`), the stale connection is retired and the failed peer
/// enters exponential cooldown; when `retry` is `true` (safe read-only / idempotent
/// operations), fails over to another peer and retries `op` once.
#warnings("-fragile_catch_all")
pub async fn[C, R] PeerManager::run_with_retry(
  self : PeerManager[C],
  retry~ : Bool,
  is_transport_err : (Error) -> Bool,
  op : async (C) -> R,
) -> R {
  if self.disposed {
    raise PeerClosed
  }
  let cur = match self.active {
    Some(a) if !(self.is_closed_fn)(a.conn) => a
    _ => self.failover(self.active)
  }
  op(cur.conn) catch {
    err => {
      if self.disposed || !is_transport_err(err) {
        raise err
      }
      if retry {
        let fresh = self.failover(Some(cur))
        op(fresh.conn) catch {
          err2 => {
            if !self.disposed && is_transport_err(err2) {
              if self.active is Some(now_cur) &&
                physical_equal(now_cur.conn, fresh.conn) {
                self.peer_set.mark_fail(fresh.idx)
                (self.close_conn)(fresh.conn)
                self.active = None
              }
            }
            raise err2
          }
        }
      } else {
        if self.active is Some(now_cur) &&
          physical_equal(now_cur.conn, cur.conn) {
          self.peer_set.mark_fail(cur.idx)
          (self.close_conn)(cur.conn)
          self.active = None
        }
        raise err
      }
    }
  }
}
