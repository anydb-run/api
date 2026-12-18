///|
priv struct Winner[C] {
  mut val : (Int32, C)?
  mut last_err : Error?
}

///|
/// Dial peers in `peer_set` order. When `hedge_ms > 0`, launches staggered
/// concurrent dials separated by `hedge_ms` and races for the fastest winner.
#warnings("-fragile_catch_all")
pub async fn[C] dial_peer_set(
  peer_set : PeerSet,
  connect_timeout_ms~ : Int32 = 5000,
  hedge_ms~ : Int32 = 0,
  close_conn~ : (C) -> Unit,
  dial_one : async (Peer) -> C,
) -> (Int32, C) {
  let order = peer_set.select()
  let dial_with_timeout = async fn(peer : Peer) -> C {
    if connect_timeout_ms > 0 {
      @exec.with_timeout(connect_timeout_ms, () => dial_one(peer))
    } else {
      dial_one(peer)
    }
  }
  if hedge_ms <= 0 || order.length() <= 1 {
    let mut last_err : Error? = None
    for idx in order {
      let peer = peer_set.at(idx)
      let conn = dial_with_timeout(peer) catch {
        err => {
          peer_set.mark_fail(idx)
          last_err = Some(err)
          continue
        }
      }
      peer_set.mark_ok(idx)
      return (idx, conn)
    }
    match last_err {
      Some(err) => raise NoAvailablePeer(err.to_string())
      None => raise NoAvailablePeer("no peers configured")
    }
  }
  let state : Winner[C] = { val: None, last_err: None, }
  errdefer (if state.val is Some((_, conn)) {
    state.val = None
    close_conn(conn)
  })
  let fail_cond = @exec.Cond()
  let failed_count : Ref[Int32] = { val: 0, }
  @exec.with_task_group() <| tg => {
    for step, idx in order {
      let delay = step * hedge_ms
      let peer = peer_set.at(idx)
      tg.spawn_bg(allow_failure=true) <| () => {
        if delay > 0 {
          let deadline = @time.recent_ms() + delay.to_int64()
          while failed_count.val < step && state.val is None {
            let rem = (deadline - @time.recent_ms()).to_int()
            if rem <= 0 {
              break
            }
            ignore(@exec.with_timeout_opt(rem, () => fail_cond.wait()))
          }
        }
        if state.val is Some(_) {
          return
        }
        let conn = dial_with_timeout(peer) catch {
          err => {
            peer_set.mark_fail(idx)
            state.last_err = Some(err)
            failed_count.val += 1
            fail_cond.broadcast()
            raise err
          }
        }
        if state.val is None {
          state.val = Some((idx, conn))
          peer_set.mark_ok(idx)
          tg.return_immediately()
        } else {
          close_conn(conn)
        }
      }
    }
  }
  match state.val {
    Some(winner) => {
      state.val = None
      winner
    }
    None =>
      match state.last_err {
        Some(err) => raise NoAvailablePeer(err.to_string())
        None => raise NoAvailablePeer("all peers failed")
      }
  }
}
