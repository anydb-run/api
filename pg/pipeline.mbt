///|
/// PostgreSQL pipelining core built over `@conn.Pipeline`, with O(1) LRU
/// prepared statement cache and 1-RTT cache-miss prepare+execute.

///|
const MAX_NOTICES : Int32 = 128

///|
const MAX_NOTIFICATIONS : Int32 = 1024

///|
const CANCEL_TIMEOUT_MS : Int32 = 1000

///|
const CANCEL_EOF_WAIT_MS : Int32 = 200

///|
priv enum InflightMode {
  Extended
  SimpleMulti
  CopyInStart
  CopyOut
}

///|
#derive(Eq, Hash)
priv struct StmtKey {
  sql : String
  oids : Array[Int32]
}

///|
priv struct PgReq {
  mode : InflightMode
  mut columns : Array[@pg_proto.Column]
  mut col_index : Map[String, Int32]?
  mut rows : Array[Row]
  mut command_tag : String
  results : Array[QueryResult]
  mut server_err : @pg_proto.ServerError?
  mut parse_completed : Bool
  mut copy_out_started : Bool
  /// Set once the backend finished answering this request (the connection
  /// is back in sync, even when the request itself failed).
  mut completed : Bool
  on_copy_chunk : ((BytesView) -> Unit)?
}

///|
fn PgReq::new(
  mode : InflightMode,
  columns~ : Array[@pg_proto.Column] = [],
  col_index~ : Map[String, Int32]? = None,
  on_copy_chunk~ : ((BytesView) -> Unit)? = None,
) -> PgReq {
  {
    mode,
    columns,
    col_index,
    rows: [],
    command_tag: "",
    results: [],
    server_err: None,
    parse_completed: false,
    copy_out_started: false,
    completed: false,
    on_copy_chunk,
  }
}

///|
priv struct CachedStmt {
  name : String
  exec_columns : Array[@pg_proto.Column]
  result_formats : Array[Int32]
  col_index : Map[String, Int32]?
}

///|
priv struct PgPipeline {
  conf : Config
  backend_key : (Int32, Int32)?
  conn : @conn.Pipeline[PgReq, Array[QueryResult]]
  stmt_lru : @lru.Lru[StmtKey, CachedStmt]
  prepare_group : @singleflight.Group[StmtKey, CachedStmt?]
  deferred_closes : Array[String]
  mut next_stmt_id : Int32
  tx_status : Ref[Byte]
  server_params : Map[String, String]
  notices : @deque.Deque[@pg_proto.ServerError]
  notifications : @exec.Queue[Notification]
  notify_cond : @exec.Cond
  type_map : Map[Int32, (Bytes) -> @pg_proto.Value]
}

///|
fn push_bounded_notice(
  notices : @deque.Deque[@pg_proto.ServerError],
  n : @pg_proto.ServerError,
) -> Unit {
  if notices.length() >= MAX_NOTICES {
    ignore(notices.pop_front())
  }
  notices.push_back(n)
}

///|
fn push_bounded_notification(
  notifications : @exec.Queue[Notification],
  n : Notification,
) -> Unit {
  if notifications.length() >= MAX_NOTIFICATIONS {
    ignore(notifications.try_get())
  }
  notifications.put(n)
}

///|
/// Apply an asynchronous `NoticeResponse` (`N`) or `ParameterStatus` (`S`)
/// frame (shared by the handshake and the pipeline); returns `false` for
/// any other tag.
fn apply_status_frame(
  tag : Byte,
  payload : BytesView,
  notices : @deque.Deque[@pg_proto.ServerError],
  server_params : Map[String, String],
) -> Bool raise @pg_proto.ProtoError {
  match tag {
    b'N' => {
      push_bounded_notice(notices, @pg_proto.parse_error(payload))
      true
    }
    b'S' => {
      let (k, v) = @pg_proto.parse_parameter_status(payload)
      server_params[k] = v
      true
    }
    _ => false
  }
}

///|
/// Final result of a (possibly multi-statement) simple query.
fn last_result(res : Array[QueryResult]) -> QueryResult {
  match res.last() {
    Some(r) => r
    None => { columns: [], rows: [], command_tag: "", affected_rows: 0L, }
  }
}

///|
fn PgPipeline::from_parts(
  conf : Config,
  backend_key : (Int32, Int32)?,
  transport : &@net.Transport,
  decoder : @pg_proto.Decoder,
  tx_status : Byte,
  server_params : Map[String, String],
  notices : @deque.Deque[@pg_proto.ServerError],
) -> PgPipeline raise PgError {
  let notifications : @exec.Queue[Notification] = @exec.Queue()
  let notify_cond = @exec.Cond()
  let type_map : Map[Int32, (Bytes) -> @pg_proto.Value] = Map([])
  let state_tx_status : Ref[Byte] = { val: tx_status, }
  let handle_async_frame = fn(tag : Byte, payload : BytesView) -> Unit raise {
    if tag == b'A' {
      let (pid, channel, body) = @pg_proto.parse_notification(payload)
      push_bounded_notification(notifications, { pid, channel, payload: body, })
      notify_cond.broadcast()
    } else {
      ignore(apply_status_frame(tag, payload, notices, server_params))
    }
  }
  let drain_leading_async = fn() -> Unit raise PgError {
    try {
      while decoder.peek_tag() is Some(b'A' | b'N' | b'S') {
        ignore(decoder.next_frame_with(handle_async_frame))
      }
    } catch {
      err => raise as_pg_error(err)
    }
  }
  let codec : @conn.Codec[PgReq, Array[QueryResult]] = {
    feed: chunk => {
      decoder.push(chunk)
      drain_leading_async()
    },
    step: req => {
      let mut result : @conn.StepResult[Array[QueryResult]]? = None
      let tmap = if type_map.is_empty() { None } else { Some(type_map) }
      while result is None &&
            (decoder.next_frame_with((tag, payload) => {
              match tag {
                b'N' | b'A' | b'S' => handle_async_frame(tag, payload)
                b'T' => {
                  let cols = @pg_proto.parse_row_description(payload)
                  req.columns = cols
                  req.col_index = build_col_index(cols)
                }
                b'D' => {
                  let vals = @pg_proto.parse_data_row(
                    payload,
                    req.columns,
                    type_map=tmap,
                  )
                  req.rows.push({
                    columns: req.columns,
                    values: vals,
                    col_index: req.col_index,
                  })
                }
                b'C' => {
                  req.command_tag = @pg_proto.parse_command_complete(payload)
                  if req.mode is SimpleMulti {
                    req.results.push({
                      columns: req.columns,
                      rows: req.rows,
                      command_tag: req.command_tag,
                      affected_rows: @pg_proto.affected_rows_from_tag(
                        req.command_tag,
                      ),
                    })
                    req.columns = []
                    req.col_index = None
                    req.rows = []
                    req.command_tag = ""
                  }
                }
                b'I' =>
                  if req.mode is SimpleMulti {
                    req.results.push({
                      columns: [],
                      rows: [],
                      command_tag: "",
                      affected_rows: 0L,
                    })
                  }
                b'1' => req.parse_completed = true
                b'E' => {
                  let err = @pg_proto.parse_error(payload)
                  if req.server_err is None {
                    req.server_err = Some(err)
                  }
                  if err.severity == "FATAL" || err.severity == "PANIC" {
                    raise Server(err)
                  }
                }
                b'Z' => {
                  state_tx_status.val = @pg_proto.parse_ready_for_query(payload)
                  match req.server_err {
                    Some(err) => result = Some(Failed(Server(err)))
                    None =>
                      if req.mode is CopyInStart {
                        result = Some(
                          Failed(Protocol("SQL did not initiate COPY IN")),
                        )
                      } else if req.mode is CopyOut && !req.copy_out_started {
                        result = Some(
                          Failed(Protocol("SQL did not initiate COPY OUT")),
                        )
                      } else {
                        match req.mode {
                          SimpleMulti => ()
                          Extended | CopyOut =>
                            req.results.push({
                              columns: req.columns,
                              rows: req.rows,
                              command_tag: req.command_tag,
                              affected_rows: @pg_proto.affected_rows_from_tag(
                                req.command_tag,
                              ),
                            })
                          CopyInStart => ()
                        }
                        result = Some(Done(req.results))
                      }
                  }
                }
                b'G' => {
                  ignore(@pg_proto.parse_copy_response(payload))
                  if req.mode is CopyInStart {
                    result = Some(Done(req.results))
                  } else {
                    raise Protocol("use copy_in() for COPY FROM STDIN")
                  }
                }
                b'H' => {
                  ignore(@pg_proto.parse_copy_response(payload))
                  req.copy_out_started = true
                }
                b'd' =>
                  if req.mode is CopyOut && req.on_copy_chunk is Some(cb) {
                    cb(payload)
                  }
                b'c' | b'2' | b'3' | b'n' | b's' | b't' => ()
                _ =>
                  raise Protocol(
                    "unexpected PostgreSQL frame tag: \{tag.to_int()}",
                  )
              }
            }) catch {
              err => raise as_pg_error(err)
            }) {
        ()
      }
      match result {
        Some(step_res) => {
          req.completed = true
          drain_leading_async()
          step_res
        }
        None => NeedMore
      }
    },
    on_fatal: _err => {
      notifications.close()
      notify_cond.broadcast()
    },
  }
  let coalesce_limit = if conf.auto_pipeline {
    conf.auto_pipeline_limit
  } else {
    0
  }
  let conn = @conn.Pipeline(
    transport,
    codec,
    closed_error=() => Closed,
    map_net_error=e => as_pg_error(e),
    coalesce_limit~,
  )
  drain_leading_async()
  {
    conf,
    backend_key,
    conn,
    stmt_lru: Lru(conf.stmt_cache_capacity.to_int()),
    prepare_group: Group(),
    deferred_closes: [],
    next_stmt_id: 0,
    tx_status: state_tx_status,
    server_params,
    notices,
    notifications,
    notify_cond,
    type_map,
  }
}

///|
fn PgPipeline::is_closed(self : PgPipeline) -> Bool {
  self.conn.is_closed()
}

///|
fn PgPipeline::is_idle(self : PgPipeline) -> Bool {
  self.conn.is_idle()
}

///|
fn PgPipeline::close(self : PgPipeline) -> Unit {
  if !self.conn.is_closed() {
    self.stmt_lru.clear()
    self.deferred_closes.clear()
    self.prepare_group.clear()
    self.notifications.close()
    self.notify_cond.broadcast()
    self.conn.fail_all(Closed)
  }
}

///|
/// Best-effort `Terminate` (bounded by `GRACEFUL_CLOSE_MS`) when no request is
/// in flight, so the server logs a clean disconnect; then close.
async fn PgPipeline::close_graceful(self : PgPipeline) -> Unit noraise {
  if !self.conn.is_closed() && self.conn.is_idle() {
    @exec.with_timeout(GRACEFUL_CLOSE_MS, () => {
      self.conn.transport().write(@pg_proto.terminate_frame)
    }) catch {
      _ => ()
    }
  }
  self.close()
}

///|
const GRACEFUL_CLOSE_MS : Int32 = 1000

///|
async fn PgPipeline::cancel_backend(
  self : PgPipeline,
  timeout_ms? : Int32,
) -> Bool raise PgError {
  guard self.backend_key is Some((pid, secret)) else { return false }
  let total_timeout = timeout_ms.unwrap_or(self.conf.connect_timeout_ms)
  let tr = with_optional_timeout(total_timeout, () => {
    let t = @net.dial(
      self.conf.host,
      self.conf.port,
      tls=self.conf.tls,
      tls_config=self.conf.tls_config,
      timeout_ms=0,
      dialer=self.conf.dialer,
    )
    errdefer t.close()
    if self.conf.tls is StartTls {
      negotiate_start_tls(
        t,
        self.conf.host,
        self.conf.tls_config,
        optional=self.conf.tls_optional,
      )
    }
    t.write(@pg_proto.cancel_request(pid, secret))
    t
  }) catch {
    err => raise as_pg_error(err)
  }
  defer tr.close()
  // Wait briefly for backend EOF so immediate socket close does not emit TCP RST.
  ignore(
    @exec.with_timeout_opt(CANCEL_EOF_WAIT_MS, () => tr.read()) catch {
      _ => None
    },
  )
  true
}

///|
async fn PgPipeline::execute_encoded(
  self : PgPipeline,
  encode : (@buf.ByteBuf) -> Unit,
  req : PgReq,
  bypass_tx_gate~ : Bool = false,
) -> Array[QueryResult] raise PgError {
  let mut flushed = false
  self.conn.execute_with(
    encode,
    req,
    timeout_ms=self.conf.query_timeout_ms,
    bypass_tx_gate~,
    on_flushed=Some(() => flushed = true),
  ) catch {
    err => {
      let pg_err = as_pg_error(err)
      // Only cancel when our request reached the backend, is still running,
      // and is the only outstanding entry: a CancelRequest aborts whatever
      // the backend is executing, which could otherwise be another task's query.
      if pg_err is Timeout &&
        self.conf.cancel_on_timeout &&
        flushed &&
        !req.completed &&
        !self.is_closed() &&
        self.conn.inflight_length() == 1 {
        let cancel_t = if self.conf.connect_timeout_ms > 0 &&
          self.conf.connect_timeout_ms < CANCEL_TIMEOUT_MS {
          self.conf.connect_timeout_ms
        } else {
          CANCEL_TIMEOUT_MS
        }
        @exec.protect_from_cancel(() => {
          ignore(self.cancel_backend(timeout_ms=cancel_t) catch { _ => false })
        }) catch {
          _ => ()
        }
      }
      raise pg_err
    }
  }
}

///|
/// Emit `Close(S)` for statements evicted earlier, ahead of the next request.
fn PgPipeline::write_deferred_closes(
  self : PgPipeline,
  buf : @buf.ByteBuf,
) -> Unit {
  while self.deferred_closes.pop() is Some(old_name) {
    @pg_proto.write_close_stmt_into(buf, old_name)
  }
}

///|
async fn PgPipeline::execute_prepare_one(
  self : PgPipeline,
  key : StmtKey,
  sql : String,
  pg_params : Array[@pg_proto.Param],
  req : PgReq,
  bypass_tx_gate~ : Bool,
) -> (QueryResult, CachedStmt) raise PgError {
  self.next_stmt_id += 1
  let stmt_name = "s" + self.next_stmt_id.to_string()
  let mut encoded = false
  errdefer (if encoded && !self.is_closed() {
    self.deferred_closes.push(stmt_name)
  })
  let res = self.execute_encoded(
    buf => {
      self.write_deferred_closes(buf)
      if !self.stmt_lru.contains(key) &&
        self.stmt_lru.evict_if_full() is Some((_, old_stmt)) {
        @pg_proto.write_close_stmt_into(buf, old_stmt.name)
      }
      encoded = true
      @pg_proto.write_prepare_and_execute_into(buf, stmt_name, sql, pg_params)
    },
    req,
    bypass_tx_gate~,
  )
  if res.is_empty() {
    raise Protocol("missing query result from PostgreSQL backend")
  }
  let r0 = res[0]
  let col_index = if r0.rows.is_empty() {
    build_col_index(r0.columns)
  } else {
    r0.rows[0].col_index
  }
  let mut any_binary = false
  let result_formats : Array[Int32] = Array(capacity=r0.columns.length())
  let exec_columns : Array[@pg_proto.Column] = Array(
    capacity=r0.columns.length(),
  )
  for col in r0.columns {
    let fmt = if @pg_proto.supports_binary_result(col.type_oid) &&
      !self.type_map.contains(col.type_oid) {
      any_binary = true
      1
    } else {
      0
    }
    result_formats.push(fmt)
    exec_columns.push(col.with_format(fmt))
  }
  let cached : CachedStmt = if any_binary {
    { name: stmt_name, exec_columns, result_formats, col_index, }
  } else {
    {
      name: stmt_name,
      exec_columns: r0.columns,
      result_formats: [],
      col_index,
    }
  }
  if self.stmt_lru.peek(key) is Some(prev) &&
    prev.name != cached.name &&
    !self.is_closed() {
    self.deferred_closes.push(prev.name)
  }
  if self.stmt_lru.put(key, cached) is Some((_, extra_evict)) {
    self.deferred_closes.push(extra_evict.name)
  }
  (r0, cached)
}

///|
#warnings("-fragile_catch_all")
async fn PgPipeline::run_cached_prepared(
  self : PgPipeline,
  sql : String,
  pg_params : Array[@pg_proto.Param],
  bypass_tx_gate~ : Bool,
) -> QueryResult raise PgError {
  let oids = pg_params.map(p => p.oid())
  let key : StmtKey = { sql, oids, }
  let mut retried_stale = false
  for ;; {
    if self.stmt_lru.get(key) is Some(stmt) {
      let res = self.execute_encoded(
        buf => {
          self.write_deferred_closes(buf)
          if self.stmt_lru.peek(key) is Some(cur) && cur.name == stmt.name {
            @pg_proto.write_execute_prepared_into(
              buf,
              stmt.name,
              pg_params,
              result_formats=stmt.result_formats[:],
            )
          } else {
            @pg_proto.write_extended_unnamed_into(buf, sql, pg_params)
          }
        },
        PgReq::new(
          Extended,
          columns=stmt.exec_columns,
          col_index=stmt.col_index,
        ),
        bypass_tx_gate~,
      ) catch {
        Server(err) if err.code == "26000" || err.code == "0A000" => {
          if self.stmt_lru.peek(key) is Some(cur) && cur.name == stmt.name {
            ignore(self.stmt_lru.remove(key))
          }
          if err.code == "0A000" && !self.is_closed() {
            self.deferred_closes.push(stmt.name)
          }
          if !retried_stale && self.tx_status.val != b'E' {
            retried_stale = true
            continue
          }
          raise Server(err)
        }
        err => raise err
      }
      return res[0]
    }
    if bypass_tx_gate {
      let (r, _) = self.execute_prepare_one(
        key,
        sql,
        pg_params,
        PgReq::new(Extended),
        bypass_tx_gate=true,
      )
      return r
    }
    let mut led = false
    let mut leader_res : QueryResult? = None
    let mut leader_err : PgError? = None
    let maybe_cached = self.prepare_group.run(key, () => {
      led = true
      let req = PgReq::new(Extended)
      let (r, cached) = self.execute_prepare_one(
        key,
        sql,
        pg_params,
        req,
        bypass_tx_gate=false,
      ) catch {
        Server(err) if req.parse_completed => {
          // `Parse` succeeded on backend, only `Bind`/`Execute` failed;
          // keep statement lifecycle clean without failing concurrent followers.
          leader_err = Some(Server(err))
          return None
        }
        err => raise err
      }
      leader_res = Some(r)
      Some(cached)
    }) catch {
      @singleflight.FlightCancelled => {
        if self.is_closed() {
          raise Closed
        }
        continue
      }
      err => {
        // Deterministic server errors (e.g. a `Parse` failure) are shared with
        // followers; transient leader failures (timeout, transport) are
        // retried by followers under their own deadline.
        if led || err is Server(_) || self.is_closed() {
          raise as_pg_error(err)
        }
        continue
      }
    }
    if leader_err is Some(err) {
      raise err
    }
    if leader_res is Some(r) {
      return r
    }
    ignore(maybe_cached)
  }
}
