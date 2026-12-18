///|
/// Default timeout in milliseconds waiting for head-writing calls before releasing the head barrier.
pub const DEFAULT_HEAD_BARRIER_TIMEOUT_MS : Int32 = 5000

///|
/// Static dispatch metadata for one RPC function.
#derive(Eq, Debug)
pub(all) struct FuncMeta {
  is_stream : Bool
  writes_head : Bool
  needs_captcha : Bool
}

///|
/// Return default metadata (unary call, does not write HTTP response headers or require captcha).
pub fn FuncMeta::default() -> FuncMeta {
  { is_stream: false, writes_head: false, needs_captcha: false, }
}

///|
pub impl Default for FuncMeta with fn default() {
  FuncMeta::default()
}

///|
/// Structured execution summary emitted for each `hix` RPC call.
#derive(Eq, Debug)
pub(all) struct RpcLogRecord {
  meth : String
  path : String
  uri : String
  call_id : UInt32
  args : String
  state : @wire.State
  ok : Bool
  err : String
  peer_ip : String
  duration_ms : Double
}

///|
/// Batch limits, timeout tuning, and logging options for `RpcService`.
#derive(Eq, Debug)
pub(all) struct RpcConfig {
  batch_limit : Int32
  max_arg_len : Int32
  max_body_len : Int32
  call_timeout_ms : Int32
  stream_timeout_ms : Int32
  head_barrier_timeout_ms : Int32
  log_calls : Bool
}

///|
/// Return default `RpcConfig` (`log_calls: false`).
pub fn RpcConfig::default() -> RpcConfig {
  {
    batch_limit: @wire.DEFAULT_BATCH_LIMIT,
    max_arg_len: @wire.DEFAULT_MAX_ARG_LEN,
    max_body_len: @wire.DEFAULT_MAX_BODY_LEN,
    call_timeout_ms: 0,
    stream_timeout_ms: 0,
    head_barrier_timeout_ms: DEFAULT_HEAD_BARRIER_TIMEOUT_MS,
    log_calls: false,
  }
}

///|
/// Enable or disable structured `@log.log_rpc` emission for this `RpcConfig`.
pub fn RpcConfig::with_log(
  self : RpcConfig,
  enabled~ : Bool = true,
) -> RpcConfig {
  { ..self, log_calls: enabled, }
}

///|
pub impl Default for RpcConfig with fn default() {
  RpcConfig::default()
}

///|
/// Compute the upper bound on raw encoded batch body bytes including metadata overhead.
pub fn RpcConfig::max_raw_len(self : RpcConfig) -> Int32 {
  let max_body = if self.max_body_len > 0 {
    self.max_body_len.to_int64()
  } else {
    0L
  }
  let batch_lim = if self.batch_limit > 0 {
    self.batch_limit.to_int64()
  } else {
    0L
  }
  let total = max_body + batch_lim * 16L + 64L + 2550L
  if total >= 0x7FFF_FFFFL {
    0x7FFF_FFFF
  } else {
    total.to_int()
  }
}

///|
/// Grouped RPC dispatcher implemented by generated or handwritten service handlers.
pub(open) trait RpcHandler {
  fn func_meta(Self, String) -> FuncMeta
  async fn call(Self, Ctx, String, UInt32, Bytes, FrameTx) -> Unit
}

///|
/// `@srv.Service` endpoint executing batched `PUT` RPC requests concurrently
/// and streaming response frames in completion order.
pub struct RpcService {
  priv handler : &RpcHandler
  priv cfg : RpcConfig
  priv on_call : ((RpcLogRecord) -> Unit)?
}

///|
/// Wrap an `RpcHandler` as an `RpcService` with optional `cfg` and `on_call` log hook.
pub fn RpcService::RpcService(
  handler : &RpcHandler,
  cfg~ : RpcConfig = RpcConfig::default(),
  on_call? : (RpcLogRecord) -> Unit,
) -> RpcService {
  { handler, cfg, on_call, }
}

///|
/// Mount this `RpcService` on `router` for both `PUT /` (batched) and `PUT /<uri>` (single call).
pub fn RpcService::mount(
  self : RpcService,
  router : @srv.Router,
) -> @srv.Router {
  let put_only = @srv.FnService((req, sink) => {
    if req.meth is Put {
      self.handle(req, sink)
    } else {
      @srv.send_empty(sink, @base.STATUS_NOT_FOUND) catch {
        _ => ()
      }
    }
  })
  router.route(@base.Put, "/", self).prefix("/", put_only)
}

///|
fn RpcService::should_log_call(self : RpcService) -> Bool {
  self.on_call is Some(_) ||
  (self.cfg.log_calls && @log.is_scope_enabled("rpc", Error))
}

///|
fn RpcService::emit_call_log(self : RpcService, rec : RpcLogRecord) -> Unit {
  match self.on_call {
    Some(f) => f(rec)
    None =>
      if self.cfg.log_calls {
        @log.log_rpc(
          meth=rec.meth,
          path=rec.path,
          func_name=rec.uri,
          func_id=0U,
          call_id=rec.call_id,
          args=rec.args,
          state=Show::to_string(rec.state),
          state_code=rec.state.to_byte().to_int(),
          ok=rec.ok,
          err=rec.err,
          peer_ip=rec.peer_ip,
          duration_ms=rec.duration_ms,
        )
      }
  }
}

///|
async fn send_batch_error(
  svc : RpcService,
  req : @srv.Request,
  sink : &@srv.RespSink,
  state : @wire.State,
  t0_us : Int64,
) -> Unit {
  if svc.should_log_call() {
    svc.emit_call_log({
      meth: req.meth.to_string(),
      path: req.path,
      uri: "<batch>",
      call_id: 0U,
      args: "",
      state,
      ok: false,
      err: "",
      peer_ip: @mw.real_ip_of(req),
      duration_ms: @log.us_to_ms(@time.mono_us() - t0_us),
    })
  }
  let headers = @base.Headers()
  headers.set("Content-Type", "application/octet-stream")
  let frame = @wire.Frame(0U, state, b"").encode()
  sink.send_full(@base.STATUS_OK, headers, frame) catch {
    _ => ()
  }
}

///|
async fn invoke_call(
  svc : RpcService,
  meta : FuncMeta,
  ctx : Ctx,
  uri : String,
  call_id : UInt32,
  arg : Bytes,
  tx : FrameTx,
  timeout_ms : Int32,
) -> Unit {
  if !tx.wants_log {
    try {
      if timeout_ms > 0 {
        @exec.with_timeout(timeout_ms, () => {
          svc.handler.call(ctx, uri, call_id, arg, tx)
        })
      } else {
        svc.handler.call(ctx, uri, call_id, arg, tx)
      }
    } catch {
      Status(code, payload) => tx.send_status(code, payload~)
      @exec.TimeoutError => tx.send_status(Timeout)
      _ => tx.send_status(Internal)
    }
    return
  }
  let t0_us = @time.mono_us()
  defer {
    let elapsed_ms = @log.us_to_ms(@time.mono_us() - t0_us)
    let state = tx.terminal_state.unwrap_or(
      if meta.is_stream {
        StreamEnd
      } else {
        Internal
      },
    )
    let ok = state is (Ok | StreamEnd)
    let args_str = if !tx.log_args.is_empty() {
      tx.log_args
    } else if arg.is_empty() {
      ""
    } else {
      "<\{arg.length()} bytes>"
    }
    let req = ctx.request()
    svc.emit_call_log({
      meth: req.meth.to_string(),
      path: req.path,
      uri,
      call_id,
      args: args_str,
      state,
      ok,
      err: tx.log_err,
      peer_ip: ctx.real_ip(),
      duration_ms: elapsed_ms,
    })
  }
  try {
    if timeout_ms > 0 {
      @exec.with_timeout(timeout_ms, () => {
        svc.handler.call(ctx, uri, call_id, arg, tx)
      })
    } else {
      svc.handler.call(ctx, uri, call_id, arg, tx)
    }
  } catch {
    Status(code, payload) => tx.send_status(code, payload~)
    @exec.TimeoutError => tx.send_status(Timeout)
    _ => tx.send_status(Internal)
  }
}

///|
async fn RpcService::handle_single_unary(
  self : RpcService,
  ctx : Ctx,
  sink : &@srv.RespSink,
  meta : FuncMeta,
  call_id : UInt32,
  uri : String,
  arg : Bytes,
) -> Unit {
  let st : DirectUnaryState = { out: None, }
  let tx = FrameTx::direct_unary(
    call_id,
    st,
    () => sink.is_closed(),
    wants_log=self.should_log_call(),
  )
  invoke_call(self, meta, ctx, uri, call_id, arg, tx, self.cfg.call_timeout_ms)
  let frame_bytes = match st.out {
    Some(b) => b
    None => @wire.Frame(call_id, Internal, b"").encode()
  }
  sink.send_full(@base.STATUS_OK, ctx.finalize_resp_headers(), frame_bytes) catch {
    _ => ()
  }
}

///|
async fn RpcService::handle_single_stream(
  self : RpcService,
  ctx : Ctx,
  sink : &@srv.RespSink,
  meta : FuncMeta,
  call_id : UInt32,
  uri : String,
  arg : Bytes,
) -> Unit {
  let st : DirectStreamState = {
    sink,
    ctx,
    encode_buf: ByteBuf(capacity=128),
    head_sent: false,
    failed: false,
    terminal_frame: None,
  }
  let tx = FrameTx::direct_stream(
    call_id,
    st,
    () => st.failed || sink.is_closed(),
    wants_log=self.should_log_call(),
  )
  invoke_call(
    self,
    meta,
    ctx,
    uri,
    call_id,
    arg,
    tx,
    self.cfg.stream_timeout_ms,
  )
  tx.finish_if_needed()
  if st.failed || sink.is_closed() {
    return
  }
  let term_bytes = match st.terminal_frame {
    Some(b) => b
    None => @wire.Frame(call_id, StreamEnd, b"").encode()
  }
  if !st.head_sent {
    sink.send_full(@base.STATUS_OK, ctx.finalize_resp_headers(), term_bytes) catch {
      _ => ()
    }
  } else {
    let _ = sink.write_chunk(term_bytes) catch { _ => false }
    sink.finish() catch {
      _ => ()
    }
  }
}

///|
async fn RpcService::handle_unary_batch(
  self : RpcService,
  ctx : Ctx,
  sink : &@srv.RespSink,
  call_li : @wire.CallLi,
  cnt : Int32,
) -> Unit {
  let out = @buf.ByteBuf(capacity=cnt * 24)
  let wants_log = self.should_log_call()
  @exec.with_task_group(tg => {
    for i in 0..<cnt {
      let call_id = call_li.id_li.unsafe_get(i)
      let uri = call_li.uri_li.unsafe_get(i)
      let arg = call_li.arg_li.unsafe_get(i)
      let meta = if wants_log {
        self.handler.func_meta(uri)
      } else {
        FuncMeta::default()
      }
      let tx = FrameTx::direct_batch(
        call_id,
        out,
        () => sink.is_closed(),
        wants_log~,
      )
      tg.spawn_bg(
        () => {
          defer tx.finish_if_needed()
          invoke_call(
            self,
            meta,
            ctx,
            uri,
            call_id,
            arg,
            tx,
            self.cfg.call_timeout_ms,
          )
        },
        allow_failure=true,
      )
    }
  })
  sink.send_full(@base.STATUS_OK, ctx.finalize_resp_headers(), out.view()) catch {
    _ => ()
  }
}

///|
async fn RpcService::handle_stream_batch(
  self : RpcService,
  ctx : Ctx,
  sink : &@srv.RespSink,
  call_li : @wire.CallLi,
  cnt : Int32,
) -> Unit {
  let mut writes_head_cnt = 0
  for i in 0..<cnt {
    if self.handler.func_meta(call_li.uri_li.unsafe_get(i)).writes_head {
      writes_head_cnt += 1
    }
  }
  let barrier : HeadBarrier? = if writes_head_cnt > 0 {
    Some(HeadBarrier::new(writes_head_cnt))
  } else {
    None
  }
  let queue : @exec.Queue[Bytes] = @exec.Queue()

  let wants_log = self.should_log_call()
  @exec.with_task_group(tg => {
    let call_tasks : Array[@exec.Task[Unit]] = Array(capacity=cnt)
    for i in 0..<cnt {
      let call_id = call_li.id_li.unsafe_get(i)
      let uri = call_li.uri_li.unsafe_get(i)
      let arg = call_li.arg_li.unsafe_get(i)
      let meta = self.handler.func_meta(uri)
      let tx = FrameTx::new(
        call_id,
        queue,
        barrier,
        () => sink.is_closed(),
        meta.writes_head,
        meta.is_stream,
        wants_log~,
      )
      let timeout_ms = if meta.is_stream {
        self.cfg.stream_timeout_ms
      } else {
        self.cfg.call_timeout_ms
      }
      let t = tg.spawn(
        () => {
          defer tx.finish_if_needed()
          invoke_call(self, meta, ctx, uri, call_id, arg, tx, timeout_ms)
        },
        allow_failure=true,
      )
      call_tasks.push(t)
    }

    let mut batch_done = false
    let writer_task = tg.spawn(
      () => {
        defer (if !batch_done {
          for t in call_tasks {
            t.cancel()
          }
        })
        if barrier is Some(b) && !b.released {
          if self.cfg.head_barrier_timeout_ms > 0 {
            let _ = @exec.with_timeout_opt(self.cfg.head_barrier_timeout_ms, () => {
              while !b.released {
                b.ready.wait()
              }
              true
            })
            b.force_release()
          } else {
            while !b.released {
              b.ready.wait()
            }
          }
        }
        sink.send_head(@base.STATUS_OK, ctx.finalize_resp_headers()) catch {
          _ => return
        }
        let batch_buf = @buf.ByteBuf(capacity=256)
        for ;; {
          let first = queue.get() catch { _ => break }
          match queue.try_get() {
            None => {
              let ok = sink.write_chunk(first) catch { _ => false }
              if !ok {
                break
              }
            }
            Some(second) => {
              batch_buf.clear()
              batch_buf.write_bytesview(first)
              batch_buf.write_bytesview(second)
              for ;; {
                match queue.try_get() {
                  Some(more) => batch_buf.write_bytesview(more)
                  None => break
                }
              }
              let ok = sink.write_chunk(batch_buf.view()) catch { _ => false }
              if !ok {
                break
              }
            }
          }
        }
        sink.finish() catch {
          _ => ()
        }
      },
      allow_failure=true,
    )

    for t in call_tasks {
      t.wait() catch {
        _ => ()
      }
    }
    batch_done = true
    if barrier is Some(b) {
      b.force_release()
    }
    queue.close()
    writer_task.wait() catch {
      _ => ()
    }
  })
}

///|
pub impl @srv.Service for RpcService with fn handle(self, req, sink) {
  let t0_us = if self.should_log_call() { @time.mono_us() } else { 0L }
  let max_raw = self.cfg.max_raw_len()
  let raw_body = req.body.read_all(max_len=max_raw) catch {
    BodyTooLarge(_) => {
      send_batch_error(self, req, sink, BatchLimit, t0_us)
      return
    }
    _ => {
      send_batch_error(self, req, sink, ArgsInvalid, t0_us)
      return
    }
  }
  let call_li : @wire.CallLi = @icode.decode_with_limit(raw_body, max_raw) catch {
    _ => {
      send_batch_error(self, req, sink, ArgsInvalid, t0_us)
      return
    }
  }
  if call_li.check(
      batch_limit=self.cfg.batch_limit,
      max_arg_len=self.cfg.max_arg_len,
      max_body_len=self.cfg.max_body_len,
    )
    is Some(err_state) {
    send_batch_error(self, req, sink, err_state, t0_us)
    return
  }

  let ctx = Ctx(req, extra_li=call_li.extra_li)
  let cnt = call_li.id_li.length()
  if cnt == 1 {
    let call_id = call_li.id_li.unsafe_get(0)
    let uri = call_li.uri_li.unsafe_get(0)
    let arg = call_li.arg_li.unsafe_get(0)
    let meta = self.handler.func_meta(uri)
    if !meta.is_stream {
      self.handle_single_unary(ctx, sink, meta, call_id, uri, arg)
      return
    }
    if !meta.writes_head {
      self.handle_single_stream(ctx, sink, meta, call_id, uri, arg)
      return
    }
  }
  let mut has_stream = false
  for i in 0..<cnt {
    let meta = self.handler.func_meta(call_li.uri_li.unsafe_get(i))
    if cnt > 1 && meta.needs_captcha {
      send_batch_error(self, req, sink, ArgsInvalid, t0_us)
      return
    }
    if meta.is_stream {
      has_stream = true
    }
  }

  if !has_stream {
    self.handle_unary_batch(ctx, sink, call_li, cnt)
  } else {
    self.handle_stream_batch(ctx, sink, call_li, cnt)
  }
}

///|
pub extend RpcService with @srv.Service::{handle}
