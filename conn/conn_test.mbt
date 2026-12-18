///|
priv suberror MockPipeErr {
  PipeClosedErr
}

///|
fn make_line_codec() -> @conn.Codec[Unit, Bytes] {
  let buf = @buf.ReadBuf()
  {
    feed: chunk => buf.push(chunk),
    step: _req => {
      match buf.find_byte(0, b'\n') {
        Some(pos) => {
          let line = buf.slice_bytes(0, pos)
          buf.consume(pos + 1)
          Done(line)
        }
        None => NeedMore
      }
    },
    on_fatal: _err => (),
  }
}

///|
priv struct CountingTransport {
  inner : @mock.MockTransport
  mut write_calls : Int32
}

///|
impl @net.Transport for CountingTransport with fn read(self) {
  self.inner.read()
}

///|
impl @net.Transport for CountingTransport with fn write(self, data) {
  self.write_calls += 1
  self.inner.write(data)
}

///|
impl @net.Transport for CountingTransport with fn start_tls(
  self,
  host~,
  tls_config~,
) {
  self.inner.start_tls(host~, tls_config~)
}

///|
impl @net.Transport for CountingTransport with fn close(self) {
  self.inner.close()
}

///|
impl @net.Transport for CountingTransport with fn is_closed(self) {
  self.inner.is_closed()
}

///|
test "ReadBuf sliding window, compaction, grow, and idle shrink" {
  let rb = @buf.ReadBuf(warm_capacity=8, max_idle_capacity=16)
  rb.push(b"hello")
  rb.push(b"\r\nworld")
  assert_eq(rb.find_crlf(0), Some(5))
  assert_eq(rb.slice_bytes(0, 5), b"hello")
  rb.consume(7)
  assert_eq(rb.slice_bytes(0, 5), b"world")
  // Push large payload to trigger growth beyond max_idle_capacity
  rb.push(b"0123456789abcdefghijklmnopqrstuvwxyz")
  assert_true(rb.capacity() > 16)
  rb.consume(rb.length())
  assert_true(rb.is_empty())
  assert_eq(rb.capacity(), 8)
}

///|
async fn test_pipeline_coalescing_and_pool() -> Unit {
  let (c_raw, s_raw) = @mock.mock_pipe_pair()
  let c_tr : CountingTransport = { inner: c_raw, write_calls: 0, }
  let codec = make_line_codec()
  let pipe = @conn.Pipeline(c_tr, codec, closed_error=() => PipeClosedErr, map_net_error=_ => {
    PipeClosedErr
  })
  @exec.with_task_group() <| tg => {
    tg.spawn_bg() <| () => {
      defer s_raw.close()
      for ;; {
        match s_raw.read() {
          Some(chunk) => s_raw.write(chunk)
          None => break
        }
      }
    }
    let replies = @exec.all([
      () => pipe.execute(b"a\n", ()),
      () => pipe.execute(b"b\n", ()),
      () => pipe.execute(b"c\n", ()),
      () => pipe.execute(b"d\n", ()),
    ])
    assert_eq(replies, [b"a", b"b", b"c", b"d"])
    // Auto-pipeline defaults to on: all 4 concurrent requests coalesce into 1 write!
    assert_true(pipe.auto_pipeline_enabled())
    assert_eq(pipe.flush_count(), 1L)
    assert_eq(c_tr.write_calls, 1)
    pipe.fail_all(PipeClosedErr)
  }

  // Verify disabling auto-pipeline (`coalesce_limit=0`) flushes every request separately
  let (c2_raw, s2_raw) = @mock.mock_pipe_pair()
  let c2_tr : CountingTransport = { inner: c2_raw, write_calls: 0, }
  let pipe2 = @conn.Pipeline(
    c2_tr,
    make_line_codec(),
    closed_error=() => PipeClosedErr,
    map_net_error=_ => PipeClosedErr,
    coalesce_limit=0,
  )
  assert_false(pipe2.auto_pipeline_enabled())
  @exec.with_task_group() <| tg => {
    tg.spawn_bg() <| () => {
      defer s2_raw.close()
      for ;; {
        match s2_raw.read() {
          Some(chunk) => s2_raw.write(chunk)
          None => break
        }
      }
    }
    let replies = @exec.all([
      () => pipe2.execute(b"1\n", ()),
      () => pipe2.execute(b"2\n", ()),
      () => pipe2.execute(b"3\n", ()),
    ])
    assert_eq(replies, [b"1", b"2", b"3"])
    assert_eq(pipe2.flush_count(), 3L)
    assert_eq(c2_tr.write_calls, 3)
    pipe2.fail_all(PipeClosedErr)
  }

  // Test Pool SingleFlight coalescing & invalidation
  let dials : Ref[Int32] = { val: 0, }
  let closed_flag : Ref[Bool] = { val: false, }
  let pool : @conn.Pool[Ref[Bool]] = Pool(
    is_closed=c => c.val,
    close_conn=c => c.val = true,
    closed_error=() => PipeClosedErr,
  )
  let conns = @exec.all([
    () => {
      pool.acquire("shard-1", () => {
        @exec.sleep(15)
        dials.val += 1
        closed_flag
      })
    },
    () => {
      pool.acquire("shard-1", () => {
        dials.val += 1
        closed_flag
      })
    },
  ])
  assert_eq(dials.val, 1)
  assert_eq(pool.length(), 1)
  assert_true(physical_equal(conns[0], conns[1]))
  pool.invalidate("shard-1")
  assert_true(closed_flag.val)
  assert_eq(pool.length(), 0)
  pool.close_all()
  assert_true(pool.is_closed())

  // Test BoundedPool idle reuse, health check eviction, timeout, and close
  let opened : Ref[Int32] = { val: 0, }
  let closed_count : Ref[Int32] = { val: 0, }
  let bpool : @conn.BoundedPool[Ref[Bool]] = BoundedPool(
    max_size=1,
    acquire_timeout_ms=25,
    open=() => {
      opened.val += 1
      { val: true, }
    },
    is_healthy=c => c.val,
    close_conn=c => {
      c.val = false
      closed_count.val += 1
    },
    closed_error=() => PipeClosedErr,
  )
  let first = bpool.with_conn(c => c)
  assert_eq(opened.val, 1)
  assert_eq(bpool.total_count(), 1)
  assert_eq(bpool.idle_count(), 1)
  let second = bpool.with_conn(c => c)
  assert_eq(opened.val, 1)
  assert_true(physical_equal(first, second))
  // Return unhealthy conn -> closed and evicted instead of reused
  bpool.with_conn(c => c.val = false)
  assert_eq(bpool.total_count(), 0)
  assert_eq(bpool.idle_count(), 0)
  assert_eq(closed_count.val, 1)
  // Acquire timeout while single slot is held
  let timed_out : Ref[Bool] = { val: false, }
  bpool.with_conn(_c => {
    bpool.with_conn(_c2 => ()) catch {
      @exec.TimeoutError => timed_out.val = true
      err => raise err
    }
  })
  assert_true(timed_out.val)

  // Hung dial honors acquire_timeout_ms and releases the slot cleanly
  let slow_pool : @conn.BoundedPool[Ref[Bool]] = BoundedPool(
    max_size=1,
    acquire_timeout_ms=20,
    open=() => {
      @exec.sleep(80)
      { val: true, }
    },
    is_healthy=c => c.val,
    close_conn=c => c.val = false,
    closed_error=() => PipeClosedErr,
  )
  let dial_timed_out : Ref[Bool] = { val: false, }
  slow_pool.with_conn(_c => ()) catch {
    @exec.TimeoutError => dial_timed_out.val = true
    err => raise err
  }
  assert_true(dial_timed_out.val)
  assert_eq(slow_pool.total_count(), 0)
  slow_pool.close()

  bpool.close()
  assert_true(bpool.is_closed())
  assert_eq(closed_count.val, 2)
}
