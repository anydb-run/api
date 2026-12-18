///|
priv suberror SampleFlightErr {
  Boom(String)
}

///|
async fn test_flight_coalescing_forget_and_cancel() -> Unit {
  let sf : @singleflight.Flight[Int32] = Flight()
  let mut calls = 0
  let res = @exec.all([
    () => {
      sf.run(() => {
        calls += 1
        @exec.sleep(15)
        42
      })
    },
    () => {
      sf.run(() => {
        calls += 1
        99
      })
    },
    () => {
      sf.run(() => {
        calls += 1
        100
      })
    },
  ])
  assert_eq(calls, 1)
  assert_eq(res, [42, 42, 42])
  assert_false(sf.is_active())

  // Error propagates to all callers
  let err_caught : Array[String] = []
  let errs = @exec.all([
    () => {
      try
        sf.run(() => {
          @exec.sleep(10)
          raise Boom("fail")
        })
      catch {
        Boom(msg) => {
          err_caught.push(msg)
          -1
        }
        err => raise err
      } noraise {
        v => v
      }
    },
    () => {
      try sf.run(() => 0) catch {
        Boom(msg) => {
          err_caught.push(msg)
          -2
        }
        err => raise err
      } noraise {
        v => v
      }
    },
  ])
  assert_eq(errs, [-1, -2])
  assert_eq(err_caught, ["fail", "fail"])

  // Follower cancellation does not abort leader, and forget starts a new execution
  let mut leader_done = false
  @exec.with_task_group() <| tg => {
    let t_leader = tg.spawn(() => {
      sf.run(() => {
        @exec.sleep(25)
        leader_done = true
        1
      })
    })
    @exec.pause()
    assert_true(sf.is_active())
    let follower_res = @exec.with_timeout_opt(5, () => sf.run(() => 2))
    assert_eq(follower_res, None)
    assert_true(sf.is_active())
    sf.forget()
    assert_false(sf.is_active())
    let t_fresh = tg.spawn(() => {
      sf.run(() => {
        @exec.sleep(5)
        3
      })
    })
    assert_eq(t_fresh.wait(), 3)
    assert_eq(t_leader.wait(), 1)
    assert_true(leader_done)
  }

  // Leader cancellation wakes followers with FlightCancelled
  let sf2 : @singleflight.Flight[Int32] = Flight()
  @exec.with_task_group() <| tg => {
    let t1 = tg.spawn(allow_failure=true, () => {
      sf2.run(() => {
        @exec.sleep(50)
        7
      })
    })
    @exec.pause()
    let t2 = tg.spawn(allow_failure=true, () => sf2.run(() => 8))
    @exec.sleep(5)
    t1.cancel()
    let mut got_cancelled = false
    ignore(
      try t2.wait() catch {
        @singleflight.FlightCancelled => {
          got_cancelled = true
          0
        }
        err => raise err
      } noraise {
        v => v
      },
    )
    assert_true(got_cancelled)
    assert_false(sf2.is_active())
  }
}

///|
async fn test_group_keyed_dedup_and_cleanup() -> Unit {
  let g : @singleflight.Group[String, String] = Group()
  let mut k1_calls = 0
  let mut k2_calls = 0
  let results = @exec.all([
    () => {
      g.run("k1", () => {
        k1_calls += 1
        @exec.sleep(15)
        "v1"
      })
    },
    () => {
      g.run("k1", () => {
        k1_calls += 1
        "v1-dup"
      })
    },
    () => {
      g.run("k2", () => {
        k2_calls += 1
        @exec.sleep(10)
        "v2"
      })
    },
  ])
  assert_eq(k1_calls, 1)
  assert_eq(k2_calls, 1)
  assert_eq(results, ["v1", "v1", "v2"])
  assert_eq(g.length(), 0)

  // forget detaches key without clobbering newer entry
  @exec.with_task_group() <| tg => {
    let old_task = tg.spawn(() => {
      g.run("k", () => {
        @exec.sleep(25)
        "old"
      })
    })
    @exec.pause()
    assert_true(g.is_active("k"))
    g.forget("k")
    assert_false(g.is_active("k"))
    let new_task = tg.spawn(() => {
      g.run("k", () => {
        @exec.sleep(5)
        "new"
      })
    })
    assert_eq(new_task.wait(), "new")
    assert_eq(old_task.wait(), "old")
  }
  assert_eq(g.length(), 0)
}
