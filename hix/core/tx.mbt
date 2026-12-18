///|
priv struct HeadBarrier {
  mut remaining : Int32
  mut released : Bool
  ready : @exec.Cond
}

///|
fn HeadBarrier::new(writes_head_cnt : Int32) -> HeadBarrier {
  { remaining: writes_head_cnt, released: writes_head_cnt <= 0, ready: Cond(), }
}

///|
fn HeadBarrier::release_one(self : HeadBarrier) -> Unit {
  if self.released {
    return
  }
  if self.remaining > 0 {
    self.remaining -= 1
  }
  if self.remaining <= 0 {
    self.released = true
    self.ready.broadcast()
  }
}

///|
fn HeadBarrier::force_release(self : HeadBarrier) -> Unit {
  if !self.released {
    self.released = true
    self.remaining = 0
    self.ready.broadcast()
  }
}

///|
priv struct DirectUnaryState {
  mut out : Bytes?
}

///|
priv struct DirectStreamState {
  sink : &@srv.RespSink
  ctx : Ctx
  encode_buf : @buf.ByteBuf
  mut head_sent : Bool
  mut failed : Bool
  mut terminal_frame : Bytes?
}

///|
priv enum FrameTxMode {
  Queued(@exec.Queue[Bytes], HeadBarrier?)
  DirectUnary(DirectUnaryState)
  DirectStream(DirectStreamState)
  DirectBatch(@buf.ByteBuf)
}

///|
/// Frame writer handle passed to one RPC call to emit unary results, status errors, or stream items.
pub struct FrameTx {
  priv call_id : UInt32
  priv mode : FrameTxMode
  priv is_closed_fn : () -> Bool
  priv writes_head : Bool
  priv is_stream : Bool
  priv wants_log : Bool
  priv mut head_released : Bool
  priv mut terminal_sent : Bool
  priv mut log_args : String
  priv mut log_err : String
  priv mut terminal_state : @wire.State?
}

///|
fn FrameTx::new(
  call_id : UInt32,
  queue : @exec.Queue[Bytes],
  barrier : HeadBarrier?,
  is_closed_fn : () -> Bool,
  writes_head : Bool,
  is_stream : Bool,
  wants_log~ : Bool = false,
) -> FrameTx {
  {
    call_id,
    mode: Queued(queue, barrier),
    is_closed_fn,
    writes_head,
    is_stream,
    wants_log,
    head_released: false,
    terminal_sent: false,
    log_args: "",
    log_err: "",
    terminal_state: None,
  }
}

///|
fn FrameTx::direct_unary(
  call_id : UInt32,
  st : DirectUnaryState,
  is_closed_fn : () -> Bool,
  wants_log~ : Bool = false,
) -> FrameTx {
  {
    call_id,
    mode: DirectUnary(st),
    is_closed_fn,
    writes_head: false,
    is_stream: false,
    wants_log,
    head_released: true,
    terminal_sent: false,
    log_args: "",
    log_err: "",
    terminal_state: None,
  }
}

///|
fn FrameTx::direct_stream(
  call_id : UInt32,
  st : DirectStreamState,
  is_closed_fn : () -> Bool,
  wants_log~ : Bool = false,
) -> FrameTx {
  {
    call_id,
    mode: DirectStream(st),
    is_closed_fn,
    writes_head: false,
    is_stream: true,
    wants_log,
    head_released: true,
    terminal_sent: false,
    log_args: "",
    log_err: "",
    terminal_state: None,
  }
}

///|
fn FrameTx::direct_batch(
  call_id : UInt32,
  out : @buf.ByteBuf,
  is_closed_fn : () -> Bool,
  wants_log~ : Bool = false,
) -> FrameTx {
  {
    call_id,
    mode: DirectBatch(out),
    is_closed_fn,
    writes_head: false,
    is_stream: false,
    wants_log,
    head_released: true,
    terminal_sent: false,
    log_args: "",
    log_err: "",
    terminal_state: None,
  }
}

///|
/// Return whether RPC call logging is active for this invocation.
pub fn FrameTx::wants_log(self : FrameTx) -> Bool {
  self.wants_log
}

///|
/// Record a human-readable summary of decoded call arguments for RPC logging.
pub fn FrameTx::set_log_args(self : FrameTx, args : String) -> Unit {
  if self.wants_log {
    self.log_args = args
  }
}

///|
/// Record a human-readable business error summary for RPC logging.
pub fn FrameTx::set_log_err(self : FrameTx, err : String) -> Unit {
  if self.wants_log {
    self.log_err = err
  }
}

///|
/// Explicitly release this call's hold on the HTTP response write-head barrier.
pub fn FrameTx::release_head(self : FrameTx) -> Unit {
  if self.writes_head && !self.head_released {
    self.head_released = true
    if self.mode is Queued(_, Some(barrier)) {
      barrier.release_one()
    }
  }
}

///|
/// Return whether the underlying HTTP response stream or connection has been closed by the client.
pub fn FrameTx::is_closed(self : FrameTx) -> Bool {
  (self.is_closed_fn)()
}

///|
/// Emit one raw wire frame for this call. Returns `false` if the client is already closed.
pub fn FrameTx::send_raw_frame(
  self : FrameTx,
  state : @wire.State,
  payload : Bytes,
) -> Bool {
  if self.terminal_sent {
    return false
  }
  if !state.is_terminal() {
    return false
  }
  if (self.is_closed_fn)() {
    return false
  }
  match self.mode {
    Queued(queue, _) => {
      let raw = @wire.Frame(self.call_id, state, payload).encode()
      queue.put(raw)
    }
    DirectUnary(st) =>
      st.out = Some(@wire.Frame(self.call_id, state, payload).encode())
    DirectStream(st) => {
      if st.failed {
        return false
      }
      st.terminal_frame = Some(
        @wire.Frame(self.call_id, state, payload).encode(),
      )
    }
    DirectBatch(out) =>
      @wire.Frame(self.call_id, state, payload).encode_into(out)
  }
  self.terminal_sent = true
  self.terminal_state = Some(state)
  self.release_head()
  true
}

///|
/// Send an `Ok` frame carrying an `icode`-encoded return value.
pub fn[T : @icode.Encode] FrameTx::send_ok(self : FrameTx, val : T) -> Unit {
  let _ = self.send_raw_frame(Ok, @icode.encode(val))
}

///|
/// Send an `Ok` frame with an empty payload (for `Unit` RPCs).
pub fn FrameTx::send_unit_ok(self : FrameTx) -> Unit {
  let _ = self.send_raw_frame(Ok, b"")
}

///|
/// Send a business `Err` frame carrying an `icode`-encoded error value.
pub fn[E : @icode.Encode] FrameTx::send_err(self : FrameTx, err : E) -> Unit {
  let _ = self.send_raw_frame(Err, @icode.encode(err))
}

///|
/// Send a status frame (`NeedSignin`, `Captcha`, `MissFunc`, `Internal`, etc.).
pub fn FrameTx::send_status(
  self : FrameTx,
  state : @wire.State,
  payload~ : Bytes = b"",
) -> Unit {
  let _ = self.send_raw_frame(state, payload)
}

///|
fn FrameTx::finish_if_needed(self : FrameTx) -> Unit {
  if !self.terminal_sent {
    if self.is_stream {
      self.send_status(StreamEnd)
    } else {
      self.send_status(Internal)
    }
  }
  self.release_head()
}

///|
/// Server-streaming typed item sender wrapping `FrameTx`.
pub struct StreamTx[T] {
  priv tx : FrameTx
  priv encode : (T) -> Bytes
}

///|
/// Create a `StreamTx` over `tx`.
pub fn[T : @icode.Encode] StreamTx::StreamTx(tx : FrameTx) -> StreamTx[T] {
  { tx, encode: v => @icode.encode(v), }
}

///|
/// Send a pre-encoded `StreamItem` payload to the client.
/// Yields once in concurrent batch mode so the writer flushes immediately; writes directly in single-stream mode.
/// Returns `false` if client disconnected or stream already ended.
pub async fn[T] StreamTx::send_raw(self : StreamTx[T], payload : Bytes) -> Bool {
  if !self.tx.is_stream || self.tx.terminal_sent || self.tx.is_closed() {
    return false
  }
  match self.tx.mode {
    DirectStream(st) => {
      if st.failed {
        return false
      }
      if !st.head_sent {
        st.sink.send_head(@base.STATUS_OK, st.ctx.finalize_resp_headers()) catch {
          _ => {
            st.failed = true
            return false
          }
        }
        st.head_sent = true
      }
      st.encode_buf.clear()
      @wire.Frame(self.tx.call_id, StreamItem, payload).encode_into(
        st.encode_buf,
      )
      let ok = st.sink.write_chunk(st.encode_buf.view()) catch {
        _ => {
          st.failed = true
          false
        }
      }
      if !ok {
        st.failed = true
      }
      ok
    }
    Queued(queue, _) => {
      queue.put(@wire.Frame(self.tx.call_id, StreamItem, payload).encode())
      @exec.pause()
      true
    }
    DirectUnary(_) | DirectBatch(_) => false
  }
}

///|
/// Encode `item` with `icode` and push a `StreamItem` frame to the client.
/// Yields once in concurrent batch mode so the writer flushes immediately; writes directly in single-stream mode.
/// Returns `false` if client disconnected.
pub async fn[T] StreamTx::send(self : StreamTx[T], item : T) -> Bool {
  self.send_raw((self.encode)(item))
}

///|
/// Return whether the client has disconnected or aborted this stream.
pub fn[T] StreamTx::is_closed(self : StreamTx[T]) -> Bool {
  self.tx.is_closed()
}
