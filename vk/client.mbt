///|
/// High-level async Valkey client, transaction handle, and `Executor` trait.

///|
/// Common command and pipeline execution interface implemented by `Client`, `Tx`, `PeerClient`, `Sentinel`, and `Cluster`.
pub(open) trait Executor {
  async fn cmd(Self, Array[&@vk_proto.ToArg]) -> @vk_proto.Resp raise VkError
  async fn pipeline(Self, Array[Array[&@vk_proto.ToArg]]) -> Array[
    @vk_proto.Resp,
  ] raise VkError
}

///|
/// Async RESP3/RESP2 client for a single Valkey server connection.
pub struct Client {
  priv pipe : VkPipeline
}

///|
/// Interactive `MULTI ... EXEC` transaction handle scoped to `Client::with_tx` or `PeerClient::with_tx`.
pub struct Tx {
  priv pipe : VkPipeline
  priv mut active : Bool
}

///|
fn to_raw_args(args : Array[&@vk_proto.ToArg]) -> Array[@vk_proto.Arg] {
  args.map(a => a.to_arg())
}

///|
fn format_addr(host : String, port : Int32) -> String {
  if host.contains(":") && !host.has_prefix("[") {
    "[\{host}]:\{port}"
  } else {
    "\{host}:\{port}"
  }
}

///|
fn is_hello_unsupported(msg : String) -> Bool {
  msg.contains("unknown command") ||
  msg.contains("NOPROTO") ||
  msg.contains("unknown subcommand")
}

///|
/// RESP2 handshake for servers without `HELLO`: `AUTH` + `CLIENT SETNAME`.
fn resp2_fallback_commands(conf : Config) -> Array[Array[@vk_proto.Arg]] {
  let out : Array[Array[@vk_proto.Arg]] = []
  if conf.password is Some(pass) {
    out.push(@vk_proto.auth_args(username=conf.username, password=pass))
  }
  if conf.client_name is Some(name) {
    out.push([Text("CLIENT"), Text("SETNAME"), Text(name)])
  }
  out
}

///|
fn is_printable_ascii(b : Bytes) -> Bool {
  for byte in b {
    let v = byte.to_int()
    if v < 0x20 || v > 0x7E {
      return false
    }
  }
  true
}

///|
fn format_vk_arg(arg : @vk_proto.Arg) -> String {
  match arg {
    Text(s) => repr(@log.truncate(s, max_len=64))
    Bytes(b) =>
      if b.length() <= 64 && is_printable_ascii(b) {
        repr(@utf8.decode_lossy(b))
      } else {
        "<\{b.length()} bytes>"
      }
    Int(v) => v.to_string()
    Double(v) => v.to_string()
    Bool(b) => if b { "true" } else { "false" }
  }
}

///|
fn format_vk_args(
  cmd_upper : String,
  args : ArrayView[@vk_proto.Arg],
) -> String {
  if args.length() <= 1 {
    return ""
  }
  let sb = StringBuilder()
  let last_idx = args.length() - 1
  for i in 1..<args.length() {
    if i > 1 {
      sb.write_char(' ')
    }
    let redact = if cmd_upper == "AUTH" && i == last_idx {
      true
    } else if cmd_upper == "HELLO" &&
      i >= 3 &&
      @vk_proto.arg_text_upper(args[i - 2]) == Some("AUTH") {
      true
    } else {
      false
    }
    if redact {
      sb.write_string("\"***\"")
    } else {
      sb.write_string(format_vk_arg(args[i]))
    }
  }
  sb.to_string()
}

///|
fn format_vk_batch_summary(commands : Array[Array[@vk_proto.Arg]]) -> String {
  let sb = StringBuilder()
  let limit = if commands.length() > 8 { 8 } else { commands.length() }
  for i in 0..<limit {
    if i > 0 {
      sb.write_string(", ")
    }
    sb.write_string(@vk_proto.cmd_name(commands[i]))
  }
  if commands.length() > limit {
    sb.write_string(", ...")
  }
  sb.to_string()
}

///|
fn first_batch_error(replies : Array[@vk_proto.Resp]) -> String? {
  for r in replies {
    if r.error_message() is Some(msg) {
      return Some(msg)
    }
  }
  None
}

///|
async fn VkPipeline::send_single(
  self : VkPipeline,
  args : Array[@vk_proto.Arg],
  bypass_tx_gate~ : Bool,
) -> @vk_proto.Resp raise VkError {
  let log_on = @log.is_scope_enabled("vk", Error)
  if self.on_cmd is None && !log_on {
    let replies = self.execute_encoded(
      buf => @vk_proto.encode_command_into(buf, args),
      1,
      bypass_tx_gate~,
    )
    guard replies is [resp] else {
      raise Protocol("unexpected reply count from Valkey")
    }
    match resp.error_message() {
      Some(msg) => raise Server(msg)
      None => return resp
    }
  }
  let cmd = @vk_proto.cmd_name(args)
  let args_str = if log_on { format_vk_args(cmd, args) } else { "" }
  let t0_us = @time.mono_us()
  let settled : Ref[Bool] = { val: false, }
  defer (if !settled.val {
    let elapsed_us = @time.mono_us() - t0_us
    if self.on_cmd is Some(hook) {
      hook(cmd, elapsed_us / 1000L, false)
    }
    @log.log_vk(
      host=self.host_label,
      cmd~,
      args=args_str,
      ok=false,
      err="cancelled",
      duration_ms=@log.us_to_ms(elapsed_us),
    )
  })
  let outcome : Result[@vk_proto.Resp, VkError] = try {
    let replies = self.execute_encoded(
      buf => @vk_proto.encode_command_into(buf, args),
      1,
      bypass_tx_gate~,
    )
    guard replies is [resp] else {
      raise Protocol("unexpected reply count from Valkey")
    }
    match resp.error_message() {
      Some(msg) => raise Server(msg)
      None => Ok(resp)
    }
  } catch {
    err => Err(as_vk_error(err))
  }
  settled.val = true
  let elapsed_us = @time.mono_us() - t0_us
  match outcome {
    Ok(resp) => {
      if self.on_cmd is Some(hook) {
        hook(cmd, elapsed_us / 1000L, true)
      }
      @log.log_vk(
        host=self.host_label,
        cmd~,
        args=args_str,
        ok=true,
        duration_ms=@log.us_to_ms(elapsed_us),
      )
      resp
    }
    Err(err) => {
      if self.on_cmd is Some(hook) {
        hook(cmd, elapsed_us / 1000L, false)
      }
      @log.log_vk(
        host=self.host_label,
        cmd~,
        args=args_str,
        ok=false,
        err=err.message(),
        duration_ms=@log.us_to_ms(elapsed_us),
      )
      raise err
    }
  }
}

///|
async fn VkPipeline::send_batch(
  self : VkPipeline,
  commands : Array[Array[@vk_proto.Arg]],
  bypass_tx_gate~ : Bool,
) -> Array[@vk_proto.Resp] raise VkError {
  if commands.is_empty() {
    return []
  }
  let log_on = @log.is_scope_enabled("vk", Error)
  if self.on_cmd is None && !log_on {
    return self.execute_encoded(
      buf => @vk_proto.encode_pipeline_into(buf, commands),
      commands.length(),
      bypass_tx_gate~,
    )
  }
  let cmd = "PIPELINE(\{commands.length()})"
  let args_str = if log_on { format_vk_batch_summary(commands) } else { "" }
  let t0_us = @time.mono_us()
  let settled : Ref[Bool] = { val: false, }
  defer (if !settled.val {
    let elapsed_us = @time.mono_us() - t0_us
    if self.on_cmd is Some(hook) {
      hook(cmd, elapsed_us / 1000L, false)
    }
    @log.log_vk(
      host=self.host_label,
      cmd~,
      args=args_str,
      ok=false,
      err="cancelled",
      duration_ms=@log.us_to_ms(elapsed_us),
    )
  })
  let outcome : Result[Array[@vk_proto.Resp], VkError] = Ok(
    self.execute_encoded(
      buf => @vk_proto.encode_pipeline_into(buf, commands),
      commands.length(),
      bypass_tx_gate~,
    ),
  ) catch {
    err => Err(as_vk_error(err))
  }
  settled.val = true
  let elapsed_us = @time.mono_us() - t0_us
  match outcome {
    Ok(replies) => {
      match first_batch_error(replies) {
        Some(err_msg) => {
          if self.on_cmd is Some(hook) {
            hook(cmd, elapsed_us / 1000L, false)
          }
          @log.log_vk(
            host=self.host_label,
            cmd~,
            args=args_str,
            ok=false,
            err=err_msg,
            duration_ms=@log.us_to_ms(elapsed_us),
          )
        }
        None => {
          if self.on_cmd is Some(hook) {
            hook(cmd, elapsed_us / 1000L, true)
          }
          @log.log_vk(
            host=self.host_label,
            cmd~,
            args=args_str,
            ok=true,
            duration_ms=@log.us_to_ms(elapsed_us),
          )
        }
      }
      replies
    }
    Err(err) => {
      if self.on_cmd is Some(hook) {
        hook(cmd, elapsed_us / 1000L, false)
      }
      @log.log_vk(
        host=self.host_label,
        cmd~,
        args=args_str,
        ok=false,
        err=err.message(),
        duration_ms=@log.us_to_ms(elapsed_us),
      )
      raise err
    }
  }
}

///|
/// Build `[ASKING?, MULTI, cmd_0 .. cmd_{n-1}, EXEC]`.
fn tx_batch_commands(
  raw_cmds : Array[Array[@vk_proto.Arg]],
  asking~ : Bool = false,
) -> Array[Array[@vk_proto.Arg]] {
  let batch : Array[Array[@vk_proto.Arg]] = Array(
    capacity=raw_cmds.length() + 3,
  )
  if asking {
    batch.push([Text("ASKING")])
  }
  batch.push([Text("MULTI")])
  for c in raw_cmds {
    batch.push(c)
  }
  batch.push([Text("EXEC")])
  batch
}

///|
/// Map an `EXEC` reply: `Null` means the transaction was aborted (`WATCH`).
fn exec_result(exec_reply : @vk_proto.Resp) -> Array[@vk_proto.Resp]? {
  match exec_reply {
    Null => None
    Array(items) => Some(items)
    other => Some([other])
  }
}

///|
fn parse_exec_batch(
  replies : Array[@vk_proto.Resp],
  offset : Int32,
  cmd_count : Int32,
) -> Array[@vk_proto.Resp]? raise VkError {
  // Expected from `offset`: [MULTI (+OK), cmd_0 (+QUEUED) .. cmd_{n-1} (+QUEUED), EXEC (Array|Null|Error)]
  if replies.length() != offset + cmd_count + 2 {
    raise Protocol("unexpected reply count from Valkey MULTI/EXEC batch")
  }
  for i in offset..<replies.length() {
    if replies[i].error_message() is Some(msg) {
      raise Server(msg)
    }
  }
  exec_result(replies[replies.length() - 1])
}

///|
async fn Client::connect_with_extra(
  transport : &@net.Transport,
  conf : Config,
  extra_cmd~ : Array[@vk_proto.Arg]? = None,
  handshake_timeout_ms~ : Int32 = conf.connect_timeout_ms,
) -> (Client, @vk_proto.Resp?) raise VkError {
  let host_label = if conf.host.is_empty() {
    ""
  } else {
    format_addr(conf.host, conf.port)
  }
  let pipe = VkPipeline::new(
    transport,
    conf.cmd_timeout_ms,
    auto_pipeline=conf.auto_pipeline,
    auto_pipeline_limit=conf.auto_pipeline_limit,
    host_label~,
    on_cmd=conf.on_cmd,
  )
  errdefer pipe.fail_all(Closed)
  let mut extra_reply : @vk_proto.Resp? = None
  with_optional_timeout(handshake_timeout_ms, () => {
    let batch : Array[Array[@vk_proto.Arg]] = [
      @vk_proto.hello_args(
        username=conf.username,
        password=conf.password,
        client_name=conf.client_name,
      ),
    ]
    if conf.database is Some(db) {
      batch.push(@vk_proto.select_args(db))
    }
    if extra_cmd is Some(ec) {
      batch.push(ec)
    }
    let replies = pipe.send_batch(batch, bypass_tx_gate=true)
    if replies[0].error_message() is Some(msg) {
      if !is_hello_unsupported(msg) {
        raise Server(msg)
      }
      // RESP2 server: authenticate, then re-run only the commands that
      // failed before authentication (e.g. `NOAUTH`).
      let fallback = resp2_fallback_commands(conf)
      let fixed = fallback.length()
      let retried : Array[Int32] = []
      for i in 1..<batch.length() {
        if replies[i].error_message() is Some(_) {
          fallback.push(batch[i])
          retried.push(i)
        }
      }
      if !fallback.is_empty() {
        let fb_replies = pipe.send_batch(fallback, bypass_tx_gate=true)
        for i in 0..<fixed {
          if fb_replies[i].error_message() is Some(m) {
            raise Server(m)
          }
        }
        for k, i in retried {
          replies[i] = fb_replies[fixed + k]
        }
      }
    }
    let extra_idx = if extra_cmd is Some(_) { batch.length() - 1 } else { -1 }
    for i in 1..<replies.length() {
      if i == extra_idx {
        extra_reply = Some(replies[i])
      } else if replies[i].error_message() is Some(msg) {
        raise Server(msg)
      }
    }
  }) catch {
    err => raise as_vk_error(err)
  }
  ({ pipe, }, extra_reply)
}

///|
/// Complete Valkey RESP3 (`HELLO 3`) + `SELECT` handshake in 1 RTT, falling back
/// to RESP2 `AUTH` + `CLIENT SETNAME` + `SELECT` on older servers without `HELLO`.
pub async fn Client::connect_with(
  transport : &@net.Transport,
  conf : Config,
) -> Client raise VkError {
  Client::connect_with_extra(transport, conf).0
}

///|
async fn Client::connect_extra(
  conf : Config,
  extra_cmd~ : Array[@vk_proto.Arg]? = None,
) -> (Client, @vk_proto.Resp?) raise VkError {
  let (transport, handshake_timeout_ms) = @net.dial_budget(
    conf.host,
    conf.port,
    tls=conf.tls,
    tls_config=conf.tls_config,
    timeout_ms=conf.connect_timeout_ms,
    dialer=conf.dialer,
  ) catch {
    err => raise as_vk_error(err)
  }
  Client::connect_with_extra(transport, conf, extra_cmd~, handshake_timeout_ms~)
}

///|
/// Dial TCP/TLS via `conf.dialer` (or platform default) and connect to Valkey.
pub async fn Client::connect(conf : Config) -> Client raise VkError {
  Client::connect_extra(conf).0
}

///|
/// Connect a temporary `Client`, execute `f`, and ensure `close()` runs.
pub async fn[T] with_client(conf : Config, f : async (Client) -> T) -> T {
  let client = Client::connect(conf)
  defer client.close()
  f(client)
}

///|
/// Return whether automatic write coalescing (pipelining) is enabled on this client.
pub fn Client::auto_pipeline_enabled(self : Client) -> Bool {
  self.pipe.conn.auto_pipeline_enabled()
}

///|
/// Return the total number of transport write flushes performed by this client.
pub fn Client::flush_count(self : Client) -> Int64 {
  self.pipe.conn.flush_count()
}

///|
/// Return whether the underlying connection has been closed.
pub fn Client::is_closed(self : Client) -> Bool {
  self.pipe.is_closed()
}

///|
/// Close the client connection and fail all pending commands with `Closed`.
pub fn Client::close(self : Client) -> Unit {
  if !self.pipe.is_closed() {
    self.pipe.fail_all(Closed)
  }
}

///|
/// Pop the next buffered RESP3 out-of-band push frame if one is immediately available.
pub fn Client::try_next_push(self : Client) -> @vk_proto.Resp? {
  self.pipe.pushes.try_get()
}

///|
/// Wait for and return the next RESP3 out-of-band push frame from the server.
pub async fn Client::next_push(self : Client) -> @vk_proto.Resp raise VkError {
  for ;; {
    if self.pipe.pushes.try_get() is Some(p) {
      return p
    }
    if self.is_closed() {
      raise Closed
    }
    @exec.race([
      () => self.pipe.push_cond.wait(),
      () => self.pipe.conn.pump_once(),
    ]) catch {
      @exec.QueueClosed => raise Closed
      err => raise as_vk_error(err)
    }
  }
}

///|
const PUBSUB_TX_REJECT_MSG : String = "use PubSub for (P|S)SUBSCRIBE/(P|S)UNSUBSCRIBE and with_tx()/tx_batch() for MULTI/EXEC/DISCARD"

///|
pub impl Executor for Client with fn cmd(self, args) {
  let raw = to_raw_args(args)
  if @vk_proto.is_pubsub_or_tx_cmd(raw) {
    raise Protocol(PUBSUB_TX_REJECT_MSG)
  }
  self.pipe.send_single(raw, bypass_tx_gate=false)
}

///|
pub impl Executor for Client with fn pipeline(self, commands) {
  let raw = commands.map(to_raw_args)
  for c in raw {
    if @vk_proto.is_pubsub_or_tx_cmd(c) {
      raise Protocol(PUBSUB_TX_REJECT_MSG)
    }
  }
  self.pipe.send_batch(raw, bypass_tx_gate=false)
}

///|
pub impl Executor for Tx with fn cmd(self, args) {
  if !self.active {
    raise Closed
  }
  self.pipe.send_single(to_raw_args(args), bypass_tx_gate=true)
}

///|
pub impl Executor for Tx with fn pipeline(self, commands) {
  if !self.active {
    raise Closed
  }
  self.pipe.send_batch(commands.map(to_raw_args), bypass_tx_gate=true)
}

///|
async fn Client::tx_batch_raw(
  self : Client,
  raw_cmds : Array[Array[@vk_proto.Arg]],
) -> Array[@vk_proto.Resp]? raise VkError {
  if raw_cmds.is_empty() {
    return Some([])
  }
  self.pipe.conn.with_exclusive(() => {
    let replies = self.pipe.send_batch(
      tx_batch_commands(raw_cmds),
      bypass_tx_gate=true,
    )
    parse_exec_batch(replies, 0, raw_cmds.length())
  }) catch {
    err => raise as_vk_error(err)
  }
}

///|
/// Execute an atomic `MULTI ... EXEC` batch in 1 RTT without acquiring interactive turns.
pub async fn Client::tx_batch(
  self : Client,
  commands : Array[Array[&@vk_proto.ToArg]],
) -> Array[@vk_proto.Resp]? raise VkError {
  if commands.is_empty() {
    return Some([])
  }
  self.tx_batch_raw(commands.map(to_raw_args))
}

///|
/// Execute `f` inside an exclusive `MULTI ... EXEC` transaction,
/// automatically issuing `DISCARD` (`protect_from_cancel`) on error or cancellation.
pub async fn Client::with_tx(
  self : Client,
  f : async (Tx) -> Unit,
) -> Array[@vk_proto.Resp]? {
  self.pipe.conn.with_exclusive(() => {
    let tx : Tx = { pipe: self.pipe, active: true, }
    defer {
      tx.active = false
    }
    let mut multi_clean = false
    errdefer (if !multi_clean && !self.is_closed() { self.close() })
    let _ = self.pipe.send_single([Text("MULTI")], bypass_tx_gate=true) catch {
      Server(_) as err => {
        multi_clean = true
        raise err
      }
      err => raise err
    }
    multi_clean = true
    {
      errdefer @exec.protect_from_cancel(() => {
        if !self.is_closed() {
          try {
            let _ = self.pipe.send_single(
              [Text("DISCARD")],
              bypass_tx_gate=true,
            )
          } catch {
            Server(msg) if msg.contains("DISCARD without MULTI") => ()
            _ => self.close()
          }
        }
      })
      f(tx)
    }
    let mut exec_clean = false
    errdefer (if !exec_clean && !self.is_closed() { self.close() })
    let exec_res = self.pipe.send_single([Text("EXEC")], bypass_tx_gate=true) catch {
      Server(_) as err => {
        exec_clean = true
        raise err
      }
      err => raise err
    }
    exec_clean = true
    exec_result(exec_res)
  })
}

///|
pub extend Client with Executor::{cmd, pipeline}

///|
pub extend Tx with Executor::{cmd, pipeline}
