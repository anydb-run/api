///|
test "SNI resolution is per connection and cancelled on peer close" {
  @exec.run_test(() => {
    let wake = @exec.Cond()
    let mut pending = true
    let mut requests = 0
    let mut cleaned = false
    async fn lookup(name : String) -> @tls13.ServerContext {
      requests += 1
      if name == "slow.test" {
        defer {
          cleaned = true
        }
        @exec.sleep(500)
        fail("lookup outlived its connection")
      }
      @tls13.ServerContext::new()
    }
    @exec.with_task_group() <| tg => {
      let slow = tg.spawn(() => {
        try {
          ignore(resolve_sni("slow.test", lookup, wake, () => pending))
          false
        } catch {
          _ => true
        }
      })
      @exec.sleep(1)
      assert_eq(requests, 1)
      wake.broadcast()
      ignore(resolve_sni("quick.test", lookup, @exec.Cond(), () => true))
      assert_false(cleaned)
      pending = false
      wake.broadcast()
      assert_true(@exec.with_timeout(5, () => slow.wait()))
      assert_true(cleaned)
      assert_eq(requests, 2)
    }
  })
}

///|
test "the handshake timeout cancels the SNI resolver" {
  @exec.run_test(() => {
    let mut cleaned = false
    let timed_out = try {
      @mux.with_read_timeout(5, () => {
        ignore(
          resolve_sni(
            "slow.test",
            _ => {
              defer {
                cleaned = true
              }
              @exec.sleep(500)
              @tls13.ServerContext::new()
            },
            @exec.Cond(),
            () => true,
          ),
        )
      })
      false
    } catch {
      @exec.TimeoutError => true
      err => raise err
    }
    assert_true(timed_out && cleaned)
  })
}
