///|
/// Full-duplex micro-batched Leader-Follower pipeline shared across PG and Valkey.

///|
/// Maximum buffered outbound bytes before yielding to coalesce additional writes.
pub const WRITE_COALESCE_LIMIT : Int32 = 65536

///|
const MAX_IDLE_OUT_CAP : Int32 = 65536

///|
const WARM_OUT_CAP : Int32 = 4096

///|
/// Result of attempting to decode one response from buffered transport input.
pub(all) enum StepResult[Resp] {
  NeedMore
  Done(Resp)
  Failed(Error)
}

///|
/// Protocol adapter driving incremental decoding and request completion inside `Pipeline`.
pub(all) struct Codec[Req, Resp] {
  feed : (BytesView) -> Unit raise
  step : (Req) -> StepResult[Resp] raise
  on_fatal : (Error) -> Unit
}

///|
priv enum EntryState[Resp] {
  Pending
  Resolved(Resp)
  Rejected(Error)
}

///|
priv struct InflightEntry[Req, Resp] {
  req : Req
  cond : @exec.Cond
  mut state : EntryState[Resp]
  mut waiting : Bool
  mut discarded : Bool
}

///|
/// Full-duplex micro-batched Leader-Follower pipeline over a `@net.Transport`.
pub struct Pipeline[Req, Resp] {
  priv transport : &@net.Transport
  priv codec : Codec[Req, Resp]
  priv mut out_buf : @buf.ByteBuf
  priv mut flush_buf : @buf.ByteBuf
  priv mut enqueued_seq : Int64
  priv mut flushed_seq : Int64
  priv write_mutex : @exec.Mutex
  priv mut writing : Bool
  priv inflight : @deque.Deque[InflightEntry[Req, Resp]]
  priv mut leader_active : Bool
  priv leader_cond : @exec.Cond
  priv tx_mutex : @exec.Mutex
  priv mut tx_active : Bool
  priv tx_cond : @exec.Cond
  priv mut closed : Bool
  priv mut fatal_err : Error?
  priv coalesce_limit : Int32
  priv mut writes_flushed : Int64
  priv closed_error : () -> Error
  priv map_net_error : (@net.NetError) -> Error
}

///|
/// Create a new pipeline over `transport` using `codec`.
pub fn[Req, Resp] Pipeline::Pipeline(
  transport : &@net.Transport,
  codec : Codec[Req, Resp],
  closed_error~ : () -> Error,
  map_net_error~ : (@net.NetError) -> Error,
  coalesce_limit~ : Int32 = WRITE_COALESCE_LIMIT,
) -> Pipeline[Req, Resp] {
  {
    transport,
    codec,
    out_buf: ByteBuf(capacity=WARM_OUT_CAP),
    flush_buf: ByteBuf(capacity=WARM_OUT_CAP),
    enqueued_seq: 0L,
    flushed_seq: 0L,
    write_mutex: Mutex(),
    writing: false,
    inflight: Deque([]),
    leader_active: false,
    leader_cond: Cond(),
    tx_mutex: Mutex(),
    tx_active: false,
    tx_cond: Cond(),
    closed: false,
    fatal_err: None,
    coalesce_limit,
    writes_flushed: 0L,
    closed_error,
    map_net_error,
  }
}

///|
/// Return whether outbound write coalescing is enabled.
pub fn[Req, Resp] Pipeline::auto_pipeline_enabled(
  self : Pipeline[Req, Resp],
) -> Bool {
  self.coalesce_limit > 0
}

///|
/// Return the number of outbound write flushes performed by this pipeline.
pub fn[Req, Resp] Pipeline::flush_count(self : Pipeline[Req, Resp]) -> Int64 {
  self.writes_flushed
}

///|
/// Return the underlying network transport.
pub fn[Req, Resp] Pipeline::transport(
  self : Pipeline[Req, Resp],
) -> &@net.Transport {
  self.transport
}

///|
/// Return whether the pipeline or its underlying transport is closed.
pub fn[Req, Resp] Pipeline::is_closed(self : Pipeline[Req, Resp]) -> Bool {
  self.closed || self.transport.is_closed()
}

///|
/// Fail all in-flight requests with `err`, close the pipeline and transport, and wake all waiters.
pub fn[Req, Resp] Pipeline::fail_all(
  self : Pipeline[Req, Resp],
  err : Error,
) -> Unit {
  if self.fatal_err is None {
    self.fatal_err = Some(err)
  }
  self.closed = true
  self.out_buf.shrink_if_idle(MAX_IDLE_OUT_CAP, WARM_OUT_CAP)
  if !self.writing {
    self.flush_buf.shrink_if_idle(MAX_IDLE_OUT_CAP, WARM_OUT_CAP)
  }
  while self.inflight.pop_front() is Some(entry) {
    if entry.state is Pending {
      entry.state = Rejected(err)
    }
    entry.cond.broadcast()
  }
  self.transport.close()
  self.tx_cond.broadcast()
  self.leader_cond.broadcast()
}

///|
async fn[Req, Resp] Pipeline::flush_out(
  self : Pipeline[Req, Resp],
  target_seq : Int64,
) -> Unit {
  if self.flushed_seq >= target_seq {
    return
  }
  self.write_mutex.with_lock(() => {
    self.writing = true
    defer {
      self.writing = false
    }
    for ;; {
      if self.is_closed() {
        raise self.fatal_err.unwrap_or((self.closed_error)())
      }
      if self.flushed_seq >= target_seq || self.out_buf.is_empty() {
        return
      }
      let batch = self.out_buf
      self.out_buf = self.flush_buf
      self.out_buf.clear()
      self.flush_buf = batch
      let batch_seq = self.enqueued_seq
      self.writes_flushed += 1L
      @exec.protect_from_cancel(() => {
        self.transport.write(batch.view()) catch {
          err => {
            batch.shrink_if_idle(MAX_IDLE_OUT_CAP, WARM_OUT_CAP)
            let mapped = (self.map_net_error)(err)
            (self.codec.on_fatal)(mapped)
            self.fail_all(mapped)
            raise mapped
          }
        }
      })
      batch.shrink_if_idle(MAX_IDLE_OUT_CAP, WARM_OUT_CAP)
      self.flushed_seq = batch_seq
      if batch_seq >= target_seq {
        return
      }
    }
  })
}

///|
#warnings("-fragile_catch_all")
async fn[Req, Resp] Pipeline::read_and_feed(self : Pipeline[Req, Resp]) -> Unit {
  let chunk = self.transport.read() catch {
    err => {
      let mapped = (self.map_net_error)(err)
      (self.codec.on_fatal)(mapped)
      self.fail_all(mapped)
      raise mapped
    }
  }
  match chunk {
    Some(data) =>
      (self.codec.feed)(data) catch {
        err => {
          (self.codec.on_fatal)(err)
          self.fail_all(err)
          raise err
        }
      }
    None => {
      let eof = (self.closed_error)()
      (self.codec.on_fatal)(eof)
      self.fail_all(eof)
      raise eof
    }
  }
}

///|
fn[Req, Resp] Pipeline::step_head(
  self : Pipeline[Req, Resp],
  head : InflightEntry[Req, Resp],
) -> Bool {
  let step_res = (self.codec.step)(head.req) catch {
    err => {
      (self.codec.on_fatal)(err)
      self.fail_all(err)
      return false
    }
  }
  match step_res {
    Done(resp) => {
      ignore(self.inflight.pop_front())
      head.state = Resolved(resp)
      head.cond.broadcast()
      true
    }
    Failed(err) => {
      ignore(self.inflight.pop_front())
      head.state = Rejected(err)
      head.cond.broadcast()
      true
    }
    NeedMore => false
  }
}

///|
fn[Req, Resp] Pipeline::release_leadership(self : Pipeline[Req, Resp]) -> Unit {
  self.leader_active = false
  for entry in self.inflight {
    if !entry.discarded && entry.state is Pending && entry.waiting {
      entry.cond.signal()
      return
    }
  }
  self.leader_cond.signal()
}

///|
fn[Req, Resp] Pipeline::drain_inflight_steps(
  self : Pipeline[Req, Resp],
) -> Bool {
  let mut progressed = false
  while !self.is_closed() && self.inflight.front() is Some(head) {
    if self.step_head(head) {
      progressed = true
    } else {
      break
    }
  }
  progressed
}

///|
/// Drive a single read + codec feed (and step any ready in-flight waiters)
/// when idle to receive unsolicited server messages (e.g., PostgreSQL
/// `LISTEN`/`NOTIFY` or Valkey RESP3 Push) on an idle or shared connection.
pub async fn[Req, Resp] Pipeline::pump_once(self : Pipeline[Req, Resp]) -> Unit {
  while self.leader_active {
    if self.is_closed() {
      raise self.fatal_err.unwrap_or((self.closed_error)())
    }
    self.leader_cond.wait()
  }
  if self.is_closed() {
    raise self.fatal_err.unwrap_or((self.closed_error)())
  }
  self.leader_active = true
  defer self.release_leadership()
  if !self.drain_inflight_steps() && !self.is_closed() {
    self.read_and_feed()
    ignore(self.drain_inflight_steps())
  }
}

///|
async fn[Req, Resp] Pipeline::drive_until(
  self : Pipeline[Req, Resp],
  target : InflightEntry[Req, Resp],
) -> Unit {
  while target.state is Pending && !self.is_closed() {
    guard self.inflight.front() is Some(head) else { break }
    if !self.step_head(head) && !self.is_closed() {
      self.read_and_feed() catch {
        _ => break
      }
    }
  }
  ignore(self.drain_inflight_steps())
}

///|
/// Enqueue a request encoded directly into the pipeline's outgoing buffer,
/// coalescing concurrent writes and driving Leader-Follower response reading.
pub async fn[Req, Resp] Pipeline::execute_with(
  self : Pipeline[Req, Resp],
  encode : (@buf.ByteBuf) -> Unit,
  req : Req,
  timeout_ms~ : Int32 = 0,
  bypass_tx_gate~ : Bool = false,
  on_flushed~ : (() -> Unit)? = None,
) -> Resp {
  let run_wait = async fn() -> Resp {
    if !bypass_tx_gate {
      while self.tx_active {
        if self.is_closed() {
          raise self.fatal_err.unwrap_or((self.closed_error)())
        }
        self.tx_cond.wait()
      }
    }
    if self.is_closed() {
      raise self.fatal_err.unwrap_or((self.closed_error)())
    }
    let entry : InflightEntry[Req, Resp] = {
      req,
      cond: Cond(),
      state: Pending,
      waiting: false,
      discarded: false,
    }
    encode(self.out_buf)
    self.enqueued_seq += 1L
    let my_seq = self.enqueued_seq
    self.inflight.push_back(entry)
    errdefer {
      entry.discarded = true
      if !self.leader_active {
        self.release_leadership()
      }
    }
    if self.coalesce_limit > 0 &&
      self.out_buf.length() < self.coalesce_limit &&
      !self.writing {
      @exec.pause()
    }
    self.flush_out(my_seq)
    if on_flushed is Some(hook) {
      hook()
    }
    while entry.state is Pending {
      if self.is_closed() {
        raise self.fatal_err.unwrap_or((self.closed_error)())
      }
      if !self.leader_active {
        self.leader_active = true
        defer self.release_leadership()
        if entry.state is Pending && !self.is_closed() {
          self.drive_until(entry)
        }
      } else {
        entry.waiting = true
        defer {
          entry.waiting = false
        }
        entry.cond.wait()
      }
    }
    match entry.state {
      Resolved(resp) => resp
      Rejected(err) => raise err
      Pending => raise self.fatal_err.unwrap_or((self.closed_error)())
    }
  }
  if timeout_ms > 0 {
    @exec.with_timeout(timeout_ms, run_wait)
  } else {
    run_wait()
  }
}

///|
/// Return `true` when there are no pending or discarded in-flight requests.
pub fn[Req, Resp] Pipeline::is_idle(self : Pipeline[Req, Resp]) -> Bool {
  self.inflight.is_empty()
}

///|
/// Number of requests written or queued but not yet answered
/// (including discarded entries kept to preserve reply ordering).
pub fn[Req, Resp] Pipeline::inflight_length(
  self : Pipeline[Req, Resp],
) -> Int32 {
  self.inflight.length()
}

///|
/// Enqueue a pre-encoded byte slice onto the pipeline, coalescing concurrent
/// writes and driving Leader-Follower response reading until `req` completes.
pub async fn[Req, Resp] Pipeline::execute(
  self : Pipeline[Req, Resp],
  wire_bytes : BytesView,
  req : Req,
  timeout_ms~ : Int32 = 0,
  bypass_tx_gate~ : Bool = false,
) -> Resp {
  self.execute_with(
    buf => buf.write_bytesview(wire_bytes),
    req,
    timeout_ms~,
    bypass_tx_gate~,
  )
}

///|
/// Wait until any active exclusive (`with_exclusive`) transaction finishes.
pub async fn[Req, Resp] Pipeline::wait_tx_idle(
  self : Pipeline[Req, Resp],
  timeout_ms~ : Int32 = 0,
) -> Unit {
  if !self.tx_active {
    return
  }
  let wait_loop = async fn() -> Unit {
    while self.tx_active {
      if self.is_closed() {
        raise self.fatal_err.unwrap_or((self.closed_error)())
      }
      self.tx_cond.wait()
    }
  }
  if timeout_ms > 0 {
    @exec.with_timeout(timeout_ms, wait_loop)
  } else {
    wait_loop()
  }
}

///|
/// Run `f` under an exclusive gate so non-bypassed concurrent requests wait
/// until the exclusive block (e.g. `BEGIN..COMMIT` or `MULTI..EXEC`) completes.
pub async fn[Req, Resp, T] Pipeline::with_exclusive(
  self : Pipeline[Req, Resp],
  f : async () -> T,
) -> T {
  self.tx_mutex.with_lock(() => {
    self.tx_active = true
    defer {
      self.tx_active = false
      self.tx_cond.broadcast()
    }
    f()
  })
}
