///|
test "dispatch streams before EOF and shares retained bytes across requests" {
  @exec.run_test(() => {
    for h3 in [false, true] {
      let budget = BodyBudget::new(6)
      let req = @srv.Request(@base.Method::parse("POST"), "/")
      let mut pulls = 0
      let mut seen = false
      let service = @srv.FnService((r, _) => {
        assert_eq(pulls, 0)
        assert_eq(r.body.read_chunk(), Some(b"\xff"))
        assert_eq(budget.used, 0)
        assert_eq(r.body.read_all(max_len=5), b"a\x00bcd")
        assert_eq(budget.used, 5)
        let mut refused = false
        dispatch(
          @srv.FnService((other, _) => ignore(other.body.read_all(max_len=6))),
          req,
          budget,
          h3~,
          pull=() => Some(b"ab"),
          send=(header, data, _) => {
            if header {
              refused = data.has_prefix(encode(413, @base.Headers(), h3))
            }
          },
        )
        assert_true(refused)
        assert_eq(budget.used, 5)
        seen = true
      })
      dispatch(
        service,
        req,
        budget,
        h3~,
        pull=() => {
          pulls += 1
          match pulls {
            1 => Some(b"\xff")
            2 => Some(b"a\x00")
            3 => Some(b"b")
            4 => Some(b"cd")
            _ => None
          }
        },
        send=(_, _, _) => (),
      )
      assert_true(seen)
      assert_eq(pulls, 5)
      assert_eq(budget.used, 0)
    }
  })
}

///|
test "request lengths validated on admission and during consumption" {
  @exec.run_test(() => {
    for
      (length, empty, status, reads) in [
        (4, false, 413, 0),
        (1, true, 400, 0),
        (2, false, 400, 2),
        (0, false, 400, 1),
      ] {
      let budget = BodyBudget::new(3)
      let headers = @base.Headers()
      headers.set("content-length", length.to_string())
      let req = @srv.Request(@base.Method::parse("POST"), "/", headers~)
      let mut pulls = 0
      let mut head = b""
      dispatch(
        @srv.FnService((r, _) => ignore(r.body.read_all(max_len=3))),
        req,
        budget,
        empty~,
        h3=false,
        pull=() => {
          pulls += 1
          if pulls == 1 {
            Some(b"a")
          } else {
            None
          }
        },
        send=(header, data, _) => if header { head = data.to_owned() },
      )
      assert_true(head[:].has_prefix(encode(status, @base.Headers(), false)))
      assert_eq(pulls, reads)
      assert_eq(budget.used, 0)
    }
  })
}

///|
test "a retained reader cannot consume another chunk after the handler exits" {
  @exec.run_test(() => {
    let budget = BodyBudget::new(32)
    let req = @srv.Request(@base.Method::parse("POST"), "/")
    let mut saved = req.body
    let mut reads = 0
    dispatch(
      @srv.FnService((r, _) => saved = r.body),
      req,
      budget,
      h3=true,
      pull=() => {
        reads += 1
        Some(b"still pending")
      },
      send=(_, _, _) => (),
    )
    assert_eq(saved.read_all(max_len=32), b"")
    assert_eq(reads, 0)
    assert_eq(budget.used, 0)
  })
}

///|
test "zero disables the multiplexed read timeout" {
  @exec.run_test(() => {
    let read = async fn() {
      @exec.sleep(20)
      42
    }
    assert_eq(with_read_timeout(0, read), 42)
    let timed_out = try {
      ignore(with_read_timeout(5, read))
      false
    } catch {
      @exec.TimeoutError => true
      other => raise other
    }
    assert_true(timed_out)
  })
}
