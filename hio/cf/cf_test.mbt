///|
test "hio/cf on_event, on_timer, and latin1 helpers" {
  // Unknown timer id is a safe no-op
  @cf.on_timer(999999)
  @cf.on_event(@cf.EV_TIMER, 999999, 0, "")

  let aborted : Array[Int32] = []
  let sock_events : Array[(Int32, Int32, Int32, String)] = []
  @cf.register_http_abort_hook(id => aborted.push(id))
  @cf.register_socket_event_hook((kind, id, iv, sv) => {
    sock_events.push((kind, id, iv, sv))
  })
  defer @cf.register_http_abort_hook(_ => ())
  defer @cf.register_socket_event_hook((_, _, _, _) => ())

  @cf.on_event(@cf.EV_HTTP_ABORT, 42, 0, "")
  @cf.on_http_abort(84)
  assert_eq(aborted, [42, 84])

  let sock_tags : Array[(Int32, Int32, Int32, String)] = [
    (@cf.EV_SOCK_CONNECT_OK, 1, 100, ""),
    (@cf.EV_SOCK_CONNECT_ERR, 2, 0, "refused"),
    (@cf.EV_SOCK_READ_OK, 3, 0, "data"),
    (@cf.EV_SOCK_READ_ERR, 4, 0, "reset"),
    (@cf.EV_SOCK_UNIT_OK, 5, 0, ""),
    (@cf.EV_SOCK_UNIT_ERR, 6, 0, "broken"),
  ]
  for ev in sock_tags {
    @cf.on_event(ev.0, ev.1, ev.2, ev.3)
  }
  assert_eq(sock_events, sock_tags)

  let all_bytes = FixedArray::makei(256, i => i.to_byte())
  let raw = Bytes::from_array(all_bytes[:])
  assert_eq(@cf.latin1_to_bytes(@cf.bytes_to_latin1(raw)), raw)
}

///|
test "hio/cf timer hooks drive @exec.sleep and @exec.with_timeout_opt via on_timer and EV_TIMER" {
  let mut virtual_ms = 1000L
  @time.set_mock_clock(mono_ns=virtual_ms * 1_000_000L, wall_ms=virtual_ms)
  defer @time.clear_mock_clock()

  let active_timers : Map[Int32, Int64] = Map([])
  let cancelled_ids : Array[Int32] = []

  @exec.register_timer_host(
    set_timer=(id, ms) => active_timers[id] = virtual_ms + ms.to_int64(),
    cancel_timer=id => {
      active_timers.remove(id)
      cancelled_ids.push(id)
    },
  )
  defer @exec.clear_timer_host()

  let log : Array[String] = []
  let mut err_seen : Error? = None
  @exec.spawn_root(
    () => {
      @exec.sleep(25)
      log.push("slept-25")
      let timed = @exec.with_timeout_opt(10, () => {
        @exec.sleep(100)
        "never"
      })
      assert_eq(timed, None)
      log.push("timeout-none")
    },
    on_ok=() => log.push("done"),
    on_err=e => err_seen = Some(e),
  )

  // Step virtual clock through scheduled timers using both on_timer and EV_TIMER
  let mut step = 0
  while !active_timers.is_empty() && step < 16 {
    let mut next_id = -1
    let mut next_at = 0x7FFF_FFFF_FFFF_FFFFL
    for kv in active_timers {
      if kv.1 < next_at {
        next_at = kv.1
        next_id = kv.0
      }
    }
    if next_id < 0 {
      break
    }
    active_timers.remove(next_id)
    if next_at > virtual_ms {
      virtual_ms = next_at
      @time.set_mock_clock(mono_ns=virtual_ms * 1_000_000L, wall_ms=virtual_ms)
    }
    if step % 2 == 0 {
      @cf.on_timer(next_id)
    } else {
      @cf.on_event(@cf.EV_TIMER, next_id, 0, "")
    }
    step += 1
  }

  assert_true(err_seen is None)
  assert_eq(log, ["slept-25", "timeout-none", "done"])
  assert_true(cancelled_ids.length() >= 1)
}
