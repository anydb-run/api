///|
/// High-level async PostgreSQL client, transaction handle, and `Executor` trait.

///|
/// Common query interface over `Client`, `Tx`, `Pool`, `PeerClient` and
/// `ReadOnly`. Implementors provide `query` and `simple_query`; `query_one`
/// and `exec` default to deriving their result from `query`.
pub(open) trait Executor {
  async fn query(Self, String, params? : Array[&@pg_proto.ToParam]) -> QueryResult raise PgError
  async fn query_one(Self, String, params? : Array[&@pg_proto.ToParam]) -> Row? raise PgError = _
  async fn exec(Self, String, params? : Array[&@pg_proto.ToParam]) -> Int64 raise PgError = _
  async fn simple_query(Self, String) -> Array[QueryResult] raise PgError
}

///|
impl Executor with fn query_one(self, sql, params?) {
  Executor::query(self, sql, params?).first()
}

///|
impl Executor with fn exec(self, sql, params?) {
  Executor::query(self, sql, params?).affected_rows
}

///|
/// Async pipelined PostgreSQL client handle.
pub struct Client {
  priv pipe : PgPipeline
}

///|
/// Exclusive PostgreSQL transaction handle scoped to `Client::with_tx`.
pub struct Tx {
  priv pipe : PgPipeline
  priv mut active : Bool
}

///|
fn format_pg_host(conf : Config) -> String {
  if conf.host.is_empty() {
    ""
  } else {
    "\{conf.host}:\{conf.port}"
  }
}

///|
fn format_pg_param_into(sb : StringBuilder, param : @pg_proto.Param) -> Unit {
  match param {
    Null => sb.write_string("NULL")
    Bool(b) => sb.write_string(if b { "true" } else { "false" })
    Int2(v) => sb.write_string(v.to_string())
    Int4(v) => sb.write_string(v.to_string())
    Int8(v) => sb.write_string(v.to_string())
    Float4(v) => sb.write_string(v.to_string())
    Float8(v) => sb.write_string(v.to_string())
    Text(s) | Json(s) | Uuid(s) | Timestamp(s) =>
      sb.write_string(repr(@log.truncate(s, max_len=64)))
    Bytes(b) => sb.write_string("<\{b.length()} bytes>")
    Array(items) => {
      sb.write_char('[')
      for i, item in items {
        if i > 0 {
          sb.write_string(", ")
        }
        format_pg_param_into(sb, item)
      }
      sb.write_char(']')
    }
  }
}

///|
fn format_pg_params(params : ArrayView[@pg_proto.Param]) -> String {
  if params.is_empty() {
    return ""
  }
  let sb = StringBuilder()
  sb.write_char('[')
  for i, p in params {
    if i > 0 {
      sb.write_string(", ")
    }
    sb.write_char('$')
    sb.write_string((i + 1).to_string())
    sb.write_char('=')
    format_pg_param_into(sb, p)
  }
  sb.write_char(']')
  sb.to_string()
}

///|
async fn[T] PgPipeline::with_on_query(
  self : PgPipeline,
  sql : String,
  params~ : ArrayView[@pg_proto.Param] = [],
  run_inner : async () -> T raise PgError,
) -> T raise PgError {
  let log_on = @log.is_scope_enabled("pg", Error)
  if self.conf.on_query is None && !log_on {
    return run_inner()
  }
  let t0_us = @time.mono_us()
  let host = format_pg_host(self.conf)
  let params_str = if log_on { format_pg_params(params) } else { "" }
  let settled : Ref[Bool] = { val: false, }
  defer (if !settled.val {
    let elapsed_us = @time.mono_us() - t0_us
    if self.conf.on_query is Some(hook) {
      hook(sql, elapsed_us / 1000L, false)
    }
    @log.log_pg(
      host~,
      db=self.conf.database,
      sql~,
      params=params_str,
      ok=false,
      err="cancelled",
      duration_ms=@log.us_to_ms(elapsed_us),
    )
  })
  let outcome : Result[T, PgError] = Ok(run_inner()) catch { err => Err(err) }
  settled.val = true
  let elapsed_us = @time.mono_us() - t0_us
  match outcome {
    Ok(res) => {
      if self.conf.on_query is Some(hook) {
        hook(sql, elapsed_us / 1000L, true)
      }
      @log.log_pg(
        host~,
        db=self.conf.database,
        sql~,
        params=params_str,
        ok=true,
        duration_ms=@log.us_to_ms(elapsed_us),
      )
      res
    }
    Err(err) => {
      if self.conf.on_query is Some(hook) {
        hook(sql, elapsed_us / 1000L, false)
      }
      @log.log_pg(
        host~,
        db=self.conf.database,
        sql~,
        params=params_str,
        ok=false,
        err=err.message(),
        duration_ms=@log.us_to_ms(elapsed_us),
      )
      raise err
    }
  }
}

///|
fn check_not_tx_control(sql : String) -> Unit raise PgError {
  if @pg_proto.is_tx_control_sql(sql) {
    raise Protocol("use with_tx() for transaction control")
  }
}

///|
async fn PgPipeline::run_query(
  self : PgPipeline,
  sql : String,
  params : Array[&@pg_proto.ToParam],
  bypass_tx_gate~ : Bool,
  allow_tx_control~ : Bool = false,
) -> QueryResult raise PgError {
  if params.is_empty() {
    return last_result(
      self.run_simple_query(sql, bypass_tx_gate~, allow_tx_control~),
    )
  }
  if !allow_tx_control {
    check_not_tx_control(sql)
  }
  let pg_params = params.map(p => p.to_param())
  @pg_proto.check_param_count(pg_params) catch {
    err => raise as_pg_error(err)
  }
  self.with_on_query(sql, params=pg_params, () => {
    if self.stmt_lru.capacity() > 0 {
      self.run_cached_prepared(sql, pg_params, bypass_tx_gate~)
    } else {
      let res = self.execute_encoded(
        buf => @pg_proto.write_extended_unnamed_into(buf, sql, pg_params),
        PgReq::new(Extended),
        bypass_tx_gate~,
      )
      res[0]
    }
  })
}

///|
async fn PgPipeline::run_simple_query(
  self : PgPipeline,
  sql : String,
  bypass_tx_gate~ : Bool,
  allow_tx_control~ : Bool = false,
) -> Array[QueryResult] raise PgError {
  if !allow_tx_control {
    check_not_tx_control(sql)
  }
  self.with_on_query(sql, () => {
    self.execute_encoded(
      buf => @pg_proto.write_simple_query_into(buf, sql),
      PgReq::new(SimpleMulti),
      bypass_tx_gate~,
    )
  })
}

///|
/// Mutable state of one startup/authentication exchange.
priv struct Handshake {
  transport : &@net.Transport
  decoder : @pg_proto.Decoder
  user : String
  password : String?
  scram_cache : @scram.SaltedCache?
  server_params : Map[String, String]
  notices : @deque.Deque[@pg_proto.ServerError]
  mut authenticated : Bool
  mut scram : @pg_proto.ScramClient?
  mut tx_status : Byte
  mut backend_key : (Int32, Int32)?
}

///|
async fn Handshake::next_frame(self : Handshake) -> @pg_proto.Frame {
  for ;; {
    if self.decoder.next_frame() is Some(frame) {
      return frame
    }
    match self.transport.read() {
      Some(data) => self.decoder.push(data)
      None => raise Closed
    }
  }
}

///|
/// Handle one handshake frame; returns `true` on the final `ReadyForQuery`.
/// Raw `ProtoError`/`NetError`s are mapped by the caller via `as_pg_error`.
async fn Handshake::handle_frame(
  self : Handshake,
  frame : @pg_proto.Frame,
) -> Bool {
  match frame.tag {
    b'R' => {
      if self.authenticated {
        raise Protocol(
          "unexpected PostgreSQL authentication message after AuthOk",
        )
      }
      match @pg_proto.parse_auth(frame.payload) {
        AuthOk => {
          if self.scram is Some(_) {
            raise Auth("missing SCRAM SaslFinal verification")
          }
          self.authenticated = true
        }
        CleartextPassword =>
          match self.password {
            Some(pass) => self.transport.write(@pg_proto.password_message(pass))
            None =>
              raise Auth("PostgreSQL password required for cleartext auth")
          }
        Md5Password(salt) =>
          match self.password {
            Some(pass) =>
              self.transport.write(
                @pg_proto.md5_password_message(pass, self.user, salt),
              )
            None => raise Auth("PostgreSQL password required for MD5 auth")
          }
        Sasl(mechanisms) => {
          if !mechanisms.contains("SCRAM-SHA-256") {
            raise Auth("PostgreSQL server does not offer SCRAM-SHA-256")
          }
          match self.password {
            Some(pass) => {
              let (scram, first) = @pg_proto.ScramClient::start(pass)
              self.scram = Some(scram)
              self.transport.write(first)
            }
            None => raise Auth("PostgreSQL password required for SCRAM-SHA-256")
          }
        }
        SaslContinue(server_first) =>
          match self.scram {
            Some(scram) => {
              let reply = scram.reply(server_first, cache?=self.scram_cache) catch {
                ProtoError(m) => raise Auth(m)
              }
              self.transport.write(reply)
            }
            None => raise Auth("unexpected SASLContinue without SCRAM state")
          }
        SaslFinal(server_final) =>
          match self.scram {
            Some(scram) => {
              let ok = scram.verify(server_final) catch {
                ProtoError(m) => raise Auth(m)
              }
              if !ok {
                raise Auth("invalid PostgreSQL SCRAM server signature")
              }
              self.scram = None
            }
            None => raise Auth("unexpected SASLFinal without SCRAM state")
          }
        OtherAuth(code) =>
          raise Auth("unsupported PostgreSQL authentication mode: \{code}")
      }
      false
    }
    b'E' => raise Server(@pg_proto.parse_error(frame.payload))
    b'N' | b'S' => {
      ignore(
        apply_status_frame(
          frame.tag,
          frame.payload,
          self.notices,
          self.server_params,
        ),
      )
      false
    }
    b'K' => {
      self.backend_key = Some(@pg_proto.parse_backend_key(frame.payload))
      false
    }
    b'v' => false
    b'Z' => {
      self.tx_status = @pg_proto.parse_ready_for_query(frame.payload)
      if !self.authenticated {
        raise Protocol("PostgreSQL became ready without authentication")
      }
      true
    }
    _ => raise Protocol("unexpected PostgreSQL handshake frame: \{frame.tag}")
  }
}

///|
async fn Handshake::run(self : Handshake, conf : Config) -> Unit {
  if conf.tls is StartTls {
    negotiate_start_tls(
      self.transport,
      conf.host,
      conf.tls_config,
      optional=conf.tls_optional,
    )
  }
  let extra_params : Array[(String, String)] = []
  if conf.application_name is Some(app) {
    extra_params.push(("application_name", app))
  }
  self.transport.write(
    @pg_proto.startup(conf.database, self.user, extra=extra_params),
  )
  while !self.handle_frame(self.next_frame()) {
    ()
  }
}

///|
/// Send `SSLRequest` and upgrade to TLS on `'S'`. On `'N'` continue in
/// plaintext when `optional` (`sslmode=prefer|allow`), otherwise fail.
async fn negotiate_start_tls(
  transport : &@net.Transport,
  host : String,
  tls_config : @net.TlsConfig,
  optional~ : Bool,
) -> Unit {
  transport.write(@pg_proto.SSL_REQUEST_BYTES)
  let mut response = b""
  while response.length() == 0 {
    match transport.read() {
      Some(data) => response = data
      None => raise Transport("PostgreSQL closed during TLS negotiation")
    }
  }
  match response[0] {
    b'S' | b'N' if response.length() > 1 =>
      raise Protocol(
        "unexpected plaintext bytes after PostgreSQL StartTLS response",
      )
    b'S' => transport.start_tls(host~, tls_config~)
    b'N' if optional => ()
    _ => raise Transport("PostgreSQL TLS upgrade refused")
  }
}

///|
async fn Client::connect_with_cache(
  transport : &@net.Transport,
  conf : Config,
  scram_cache~ : @scram.SaltedCache? = None,
  handshake_timeout_ms~ : Int32 = conf.connect_timeout_ms,
) -> Client raise PgError {
  errdefer transport.close()
  let hs : Handshake = {
    transport,
    decoder: Decoder(),
    user: conf.username.unwrap_or(conf.database),
    password: conf.password,
    scram_cache,
    server_params: Map([]),
    notices: Deque([]),
    authenticated: false,
    scram: None,
    tx_status: b'I',
    backend_key: None,
  }
  with_optional_timeout(handshake_timeout_ms, () => hs.run(conf)) catch {
    err => raise as_pg_error(err)
  }
  let pipe = PgPipeline::from_parts(
    conf,
    hs.backend_key,
    transport,
    hs.decoder,
    hs.tx_status,
    hs.server_params,
    hs.notices,
  )
  { pipe, }
}

///|
/// Complete PostgreSQL v3 handshake (optional StartTLS + Startup + Auth) on `transport`.
pub async fn Client::connect_with(
  transport : &@net.Transport,
  conf : Config,
) -> Client raise PgError {
  Client::connect_with_cache(transport, conf)
}

///|
async fn Client::connect_cached(
  conf : Config,
  scram_cache~ : @scram.SaltedCache? = None,
) -> Client raise PgError {
  let (transport, handshake_timeout_ms) = @net.dial_budget(
    conf.host,
    conf.port,
    tls=conf.tls,
    tls_config=conf.tls_config,
    timeout_ms=conf.connect_timeout_ms,
    dialer=conf.dialer,
  ) catch {
    err => raise as_pg_error(err)
  }
  Client::connect_with_cache(
    transport,
    conf,
    scram_cache~,
    handshake_timeout_ms~,
  )
}

///|
/// Dial TCP/TLS via `conf.dialer` (or platform default) and connect to PostgreSQL.
pub async fn Client::connect(conf : Config) -> Client raise PgError {
  Client::connect_cached(conf)
}

///|
/// Scoped helper that connects, executes `f(client)`, and guarantees `client.close()`.
pub async fn[T] with_client(conf : Config, f : async (Client) -> T) -> T {
  let client = Client::connect(conf)
  defer @exec.protect_from_cancel(() => client.close_graceful())
  f(client)
}

///|
/// Return `true` when request write coalescing (auto-pipelining) is enabled.
pub fn Client::auto_pipeline_enabled(self : Client) -> Bool {
  self.pipe.conn.auto_pipeline_enabled()
}

///|
/// Return the total number of wire flushes performed by the underlying pipeline.
pub fn Client::flush_count(self : Client) -> Int64 {
  self.pipe.conn.flush_count()
}

///|
/// Return the PostgreSQL `(backend_pid, secret_key)` received during startup, if any.
pub fn Client::backend_key(self : Client) -> (Int32, Int32)? {
  self.pipe.backend_key
}

///|
/// Send an out-of-band PostgreSQL `CancelRequest` on a short-lived socket
/// to abort the currently running query on this backend session.
pub async fn Client::cancel_query(self : Client) -> Bool raise PgError {
  self.pipe.cancel_backend()
}

///|
/// Return `true` when the client has been closed or its transport failed.
pub fn Client::is_closed(self : Client) -> Bool {
  self.pipe.is_closed()
}

///|
/// Return `true` when there are no pending or discarded in-flight requests.
pub fn Client::is_idle(self : Client) -> Bool {
  self.pipe.is_idle()
}

///|
/// Close the client connection and fail all pending in-flight requests.
pub fn Client::close(self : Client) -> Unit {
  self.pipe.close()
}

///|
/// Send `Terminate` when idle (best effort, bounded to 1s) and then close,
/// avoiding "unexpected EOF on client connection" in server logs.
pub async fn Client::close_graceful(self : Client) -> Unit noraise {
  self.pipe.close_graceful()
}

///|
/// Return the last observed PostgreSQL `ReadyForQuery` transaction status byte (`'I'`, `'T'`, or `'E'`).
pub fn Client::transaction_status(self : Client) -> Byte {
  self.pipe.tx_status.val
}

///|
/// Return `true` when the connection is currently inside a transaction block or failed transaction.
pub fn Client::in_transaction(self : Client) -> Bool {
  self.pipe.tx_status.val != b'I'
}

///|
/// Look up a startup/runtime `ParameterStatus` value reported by the server.
pub fn Client::server_parameter(self : Client, name : String) -> String? {
  self.pipe.server_params.get(name)
}

///|
/// Drain and return all buffered asynchronous `NoticeResponse` messages.
pub fn Client::take_notices(self : Client) -> Array[@pg_proto.ServerError] {
  let out : Array[@pg_proto.ServerError] = Array(
    capacity=self.pipe.notices.length(),
  )
  while self.pipe.notices.pop_front() is Some(n) {
    out.push(n)
  }
  out
}

///|
/// Pop the next buffered `LISTEN`/`NOTIFY` notification without blocking, if any.
pub fn Client::try_next_notification(self : Client) -> Notification? {
  self.pipe.notifications.try_get()
}

///|
/// Wait for and return the next asynchronous `LISTEN`/`NOTIFY` notification.
pub async fn Client::next_notification(
  self : Client,
) -> Notification raise PgError {
  for ;; {
    if self.pipe.notifications.try_get() is Some(n) {
      return n
    }
    if self.is_closed() {
      raise Closed
    }
    @exec.race([
      () => self.pipe.notify_cond.wait(),
      () => self.pipe.conn.pump_once(),
    ]) catch {
      @exec.QueueClosed => raise Closed
      err => raise as_pg_error(err)
    }
  }
}

///|
/// Register a custom column decoder callback for PostgreSQL `oid`.
pub fn Client::set_type_decoder(
  self : Client,
  oid : Int32,
  decoder : (Bytes) -> @pg_proto.Value,
) -> Unit {
  self.pipe.type_map[oid] = decoder
}

///|
/// Send a `Sync` frame and wait for `ReadyForQuery` to verify connection liveness.
pub async fn Client::ping(self : Client) -> Unit raise PgError {
  let _ = self.pipe.execute_encoded(
    buf => @pg_proto.write_sync_into(buf),
    PgReq::new(Extended),
  )
}

///|
pub impl Executor for Client with fn query(self, sql, params?) {
  self.pipe.run_query(sql, params.unwrap_or([]), bypass_tx_gate=false)
}

///|
pub impl Executor for Client with fn simple_query(self, sql) {
  self.pipe.run_simple_query(sql, bypass_tx_gate=false)
}

///|
/// Execute a query and decode the first column of the first row.
pub async fn[T : @pg_proto.FromSql] Client::query_scalar(
  self : Client,
  sql : String,
  params~ : Array[&@pg_proto.ToParam] = [],
) -> T? raise PgError {
  Executor::query(self, sql, params~).scalar()
}

///|
pub impl Executor for Tx with fn query(self, sql, params?) {
  if !self.active {
    raise Closed
  }
  self.pipe.run_query(sql, params.unwrap_or([]), bypass_tx_gate=true)
}

///|
pub impl Executor for Tx with fn simple_query(self, sql) {
  if !self.active {
    raise Closed
  }
  self.pipe.run_simple_query(sql, bypass_tx_gate=true)
}

///|
/// Execute a query inside the transaction and decode the first column of the first row.
pub async fn[T : @pg_proto.FromSql] Tx::query_scalar(
  self : Tx,
  sql : String,
  params~ : Array[&@pg_proto.ToParam] = [],
) -> T? raise PgError {
  Executor::query(self, sql, params~).scalar()
}

///|
/// Run `f` inside an exclusive PostgreSQL transaction (`BEGIN` ... `COMMIT`),
/// automatically rolling back (`protect_from_cancel`) on error or cancellation.
pub async fn[T] Client::with_tx(self : Client, f : async (Tx) -> T) -> T {
  self.pipe.conn.with_exclusive(() => {
    let tx : Tx = { pipe: self.pipe, active: true, }
    defer {
      tx.active = false
    }
    let mut begin_clean = false
    errdefer (if !begin_clean && !self.is_closed() { self.close() })
    let _ = self.pipe.run_query(
      "BEGIN",
      [],
      bypass_tx_gate=true,
      allow_tx_control=true,
    ) catch {
      Server(_) as err if self.pipe.tx_status.val == b'I' => {
        begin_clean = true
        raise err
      }
      err => raise err
    }
    begin_clean = true
    let res = {
      errdefer @exec.protect_from_cancel(() => {
        if !self.is_closed() {
          if !self.is_idle() {
            if self.pipe.conf.cancel_on_timeout {
              let cancel_t = if self.pipe.conf.connect_timeout_ms > 0 &&
                self.pipe.conf.connect_timeout_ms < CANCEL_TIMEOUT_MS {
                self.pipe.conf.connect_timeout_ms
              } else {
                CANCEL_TIMEOUT_MS
              }
              ignore(
                self.pipe.cancel_backend(timeout_ms=cancel_t) catch {
                  _ => false
                },
              )
            }
            self.close()
          } else {
            let rb_timeout = if self.pipe.conf.query_timeout_ms > 0 &&
              self.pipe.conf.query_timeout_ms < 2000 {
              self.pipe.conf.query_timeout_ms
            } else {
              2000
            }
            try {
              @exec.with_timeout(rb_timeout, () => {
                let _ = self.pipe.run_query(
                  "ROLLBACK",
                  [],
                  bypass_tx_gate=true,
                  allow_tx_control=true,
                )
              })
              if self.pipe.tx_status.val != b'I' {
                self.close()
              }
            } catch {
              _ => self.close()
            }
          }
        }
      })
      f(tx)
    }
    errdefer (if self.pipe.tx_status.val != b'I' { self.close() })
    let commit_res = self.pipe.run_query(
      "COMMIT",
      [],
      bypass_tx_gate=true,
      allow_tx_control=true,
    )
    if commit_res.command_tag != "COMMIT" {
      raise Protocol(
        "transaction was rolled back instead of committed: \{commit_res.command_tag}",
      )
    }
    res
  })
}

///|
pub extend Client with Executor::{query, query_one, exec, simple_query}

///|
pub extend Tx with Executor::{query, query_one, exec, simple_query}
