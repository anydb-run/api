///|
/// Optional Cloudflare Workers `cloudflare:sockets` (`wasm-gc`) driver & FFI glue.
/// Kept separate from `anydb/api/hio/cf` so pure HTTP/RPC Workers pay zero socket overhead
/// and have zero `"env"` socket imports.

///|
fn host_socket_connect(
  op_id : Int32,
  host : String,
  port : Int32,
  mode : Int32,
) -> Unit = "env" "socket_connect"

///|
fn host_socket_read(op_id : Int32, sock_id : Int32) -> Unit = "env" "socket_read"

///|
fn host_socket_write(op_id : Int32, sock_id : Int32, data : String) -> Unit = "env" "socket_write"

///|
fn host_socket_start_tls(op_id : Int32, sock_id : Int32) -> Unit = "env" "socket_start_tls"

///|
fn host_socket_close(sock_id : Int32) -> Unit = "env" "socket_close"

///|
/// Encode raw bytes into a Latin-1 JS string for the `hio/cf/worker/bridge.js` socket ABI.
pub fn bytes_to_latin1(data : BytesView) -> String {
  @buf.bytes_latin1_to_string(data)
}

///|
/// Decode a Latin-1 JS string from the `hio/cf/worker/bridge.js` socket ABI into raw bytes.
pub fn latin1_to_bytes(text : StringView) -> Bytes {
  @buf.string_latin1_to_bytes(text)
}

///|
/// Host callback table for Cloudflare Workers `cloudflare:sockets` operations.
pub(all) struct CfSocketHost {
  connect : (Int32, String, Int32, Int32) -> Unit
  read : (Int32, Int32) -> Unit
  write : (Int32, Int32, String) -> Unit
  start_tls : (Int32, Int32) -> Unit
  close : (Int32) -> Unit
}

///|
priv struct CfDriverState {
  mut host : CfSocketHost?
  mut initialized : Bool
  mut next_op_id : Int32
  connect_ops : Map[Int32, (@exec.Waiter[Int32], Ref[Int32?])]
  read_ops : Map[Int32, CfTransport]
  unit_ops : Map[Int32, @exec.Waiter[Unit]]
}

///|
let cf_state : CfDriverState = {
  host: None,
  initialized: false,
  next_op_id: 0,
  connect_ops: {},
  read_ops: {},
  unit_ops: {},
}

///|
/// Register a `CfSocketHost` callback table (used by `init_cf_sockets()` or test harnesses).
pub fn register_cf_socket_host(host : CfSocketHost) -> Unit {
  cf_state.host = Some(host)
}

///|
/// Clear the registered `CfSocketHost` (primarily for testing).
pub fn clear_cf_socket_host() -> Unit {
  cf_state.host = None
  cf_state.initialized = false
}

///|
fn alloc_op_id() -> Int32 {
  if cf_state.next_op_id >= 0x7FFF_FFFF {
    cf_state.next_op_id = 1
  } else {
    cf_state.next_op_id += 1
  }
  cf_state.next_op_id
}

///|
fn require_host() -> CfSocketHost raise @trait.NetError {
  match cf_state.host {
    Some(h) => h
    None => raise @trait.NetError::ConnectFailed("CfSocketHost not registered")
  }
}

///|
fn map_waiter_net_err(
  err : Error,
  fallback : (String) -> @trait.NetError,
) -> @trait.NetError {
  match err {
    @trait.NetError::ConnectFailed(m) => @trait.NetError::ConnectFailed(m)
    @trait.NetError::IoError(m) => @trait.NetError::IoError(m)
    @trait.NetError::TlsError(m) => @trait.NetError::TlsError(m)
    @trait.NetError::Closed => @trait.NetError::Closed
    @trait.NetError::InvalidAddress(m) => @trait.NetError::InvalidAddress(m)
    _ => fallback(err.to_string())
  }
}

///|
/// Complete a pending `socket_connect` operation with a new `sock_id`.
pub fn on_socket_connect_ok(op_id : Int32, sock_id : Int32) -> Unit {
  match cf_state.connect_ops.get(op_id) {
    Some((waiter, sock_ref)) => {
      cf_state.connect_ops.remove(op_id)
      sock_ref.val = Some(sock_id)
      waiter.resolve(sock_id)
      @exec.pump()
    }
    None =>
      // Caller was cancelled before connect completed; close late socket cleanly.
      if cf_state.host is Some(host) {
        (host.close)(sock_id)
      }
  }
}

///|
/// Fail a pending `socket_connect` operation with `msg`.
pub fn on_socket_connect_err(op_id : Int32, msg : String) -> Unit {
  if cf_state.connect_ops.get(op_id) is Some((waiter, _)) {
    cf_state.connect_ops.remove(op_id)
    waiter.reject(@trait.NetError::ConnectFailed(msg))
    @exec.pump()
  }
}

///|
/// Complete a pending `socket_read` operation (`""` indicates clean EOF).
pub fn on_socket_read_ok(op_id : Int32, data : String) -> Unit {
  if cf_state.read_ops.get(op_id) is Some(tr) {
    cf_state.read_ops.remove(op_id)
    tr.reading = false
    let chunk = if data == "" { None } else { Some(latin1_to_bytes(data)) }
    if tr.read_waiter is Some(waiter) {
      tr.read_waiter = None
      waiter.resolve(chunk)
    } else if !tr.closed {
      tr.read_buf.push_back(chunk)
    }
    @exec.pump()
  }
}

///|
/// Fail a pending `socket_read` operation with `msg`.
pub fn on_socket_read_err(op_id : Int32, msg : String) -> Unit {
  if cf_state.read_ops.get(op_id) is Some(tr) {
    cf_state.read_ops.remove(op_id)
    tr.reading = false
    let err = @trait.NetError::IoError(msg)
    if tr.read_waiter is Some(waiter) {
      tr.read_waiter = None
      waiter.reject(err)
    } else if !tr.closed {
      tr.read_err = Some(err)
    }
    @exec.pump()
  }
}

///|
/// Complete a pending `socket_write` or `socket_start_tls` operation.
pub fn on_socket_unit_ok(op_id : Int32) -> Unit {
  if cf_state.unit_ops.get(op_id) is Some(waiter) {
    cf_state.unit_ops.remove(op_id)
    waiter.resolve(())
    @exec.pump()
  }
}

///|
/// Fail a pending `socket_write` or `socket_start_tls` operation with `msg`.
pub fn on_socket_unit_err(op_id : Int32, msg : String) -> Unit {
  if cf_state.unit_ops.get(op_id) is Some(waiter) {
    cf_state.unit_ops.remove(op_id)
    waiter.reject(@trait.NetError::IoError(msg))
    @exec.pump()
  }
}

///|
fn handle_socket_event(
  kind : Int32,
  op_id : Int32,
  iv : Int32,
  sv : String,
) -> Unit {
  match kind {
    @cf.EV_SOCK_CONNECT_OK => on_socket_connect_ok(op_id, iv)
    @cf.EV_SOCK_CONNECT_ERR => on_socket_connect_err(op_id, sv)
    @cf.EV_SOCK_READ_OK => on_socket_read_ok(op_id, sv)
    @cf.EV_SOCK_READ_ERR => on_socket_read_err(op_id, sv)
    @cf.EV_SOCK_UNIT_OK => on_socket_unit_ok(op_id)
    @cf.EV_SOCK_UNIT_ERR => on_socket_unit_err(op_id, sv)
    _ => ()
  }
}

///|
/// Dispatch a raw socket callback event (`EV_SOCK_*`) into the CF socket driver.
pub fn dispatch_socket_event(
  kind : Int32,
  op_id : Int32,
  iv : Int32,
  sv : String,
) -> Unit {
  handle_socket_event(kind, op_id, iv, sv)
}

///|
/// Register `cloudflare:sockets` host callbacks once per isolate (also ensures `@cf.init_cf_runtime()`).
pub fn init_cf_sockets() -> Unit {
  @cf.init_cf_runtime()
  if cf_state.initialized {
    return
  }
  cf_state.initialized = true
  @cf.register_socket_event_hook(handle_socket_event)
  register_cf_socket_host({
    connect: host_socket_connect,
    read: host_socket_read,
    write: host_socket_write,
    start_tls: host_socket_start_tls,
    close: host_socket_close,
  })
}

///|
/// Non-JSPI callback-driven `@trait.Transport` over Cloudflare Workers `cloudflare:sockets`.
pub struct CfTransport {
  priv sock_id : Int32
  priv mut closed : Bool
  priv read_buf : @deque.Deque[Bytes?]
  priv mut read_waiter : @exec.Waiter[Bytes?]?
  priv mut read_err : @trait.NetError?
  priv mut reading : Bool
}

///|
/// Dialer implementing `@trait.Dialer` for Cloudflare Workers `cloudflare:sockets`.
pub enum CfDialer {
  CfDialer
}

///|
/// Return the default Cloudflare Workers `@trait.Dialer`.
pub fn default_dialer() -> &@trait.Dialer {
  CfDialer
}

///|
pub impl @trait.Dialer for CfDialer with fn dial(
  self,
  host,
  port,
  tls~,
  tls_config~,
) {
  ignore(self)
  ignore(tls_config)
  if host == "" || port < 1 || port > 65535 {
    raise @trait.NetError::InvalidAddress("\{host}:\{port}")
  }
  let h = require_host()
  let op_id = alloc_op_id()
  let waiter : @exec.Waiter[Int32] = @exec.Waiter()
  let sock_ref : Ref[Int32?] = { val: None, }
  cf_state.connect_ops[op_id] = (waiter, sock_ref)
  defer cf_state.connect_ops.remove(op_id)
  errdefer (if sock_ref.val is Some(sid) {
    sock_ref.val = None
    (h.close)(sid)
  })
  (h.connect)(op_id, host, port, tls.to_int())
  let sock_id = waiter.wait() catch {
    err => raise map_waiter_net_err(err, m => @trait.NetError::ConnectFailed(m))
  }
  sock_ref.val = None
  (
    {
      sock_id,
      closed: false,
      read_buf: @deque.Deque([]),
      read_waiter: None,
      read_err: None,
      reading: false,
    } : CfTransport)
}

///|
pub impl @trait.Transport for CfTransport with fn read(self) {
  if self.read_buf.pop_front() is Some(chunk) {
    if chunk is None {
      self.close()
    }
    return chunk
  }
  if self.read_err is Some(err) {
    self.read_err = None
    raise err
  }
  if self.closed {
    return None
  }
  if self.read_waiter is Some(_) {
    raise @trait.NetError::IoError("concurrent read on CfTransport")
  }
  let h = require_host()
  let waiter : @exec.Waiter[Bytes?] = @exec.Waiter()
  self.read_waiter = Some(waiter)
  defer (if self.read_waiter is Some(cur) && physical_equal(cur, waiter) {
    self.read_waiter = None
  })
  if !self.reading {
    self.reading = true
    let op_id = alloc_op_id()
    cf_state.read_ops[op_id] = self
    (h.read)(op_id, self.sock_id)
  }
  let chunk = waiter.wait() catch {
    err => raise map_waiter_net_err(err, m => @trait.NetError::IoError(m))
  }
  if chunk is None {
    self.close()
  }
  chunk
}

///|
pub impl @trait.Transport for CfTransport with fn write(self, data) {
  if self.closed {
    raise @trait.NetError::Closed
  }
  if data.length() == 0 {
    return
  }
  let h = require_host()
  let op_id = alloc_op_id()
  let waiter : @exec.Waiter[Unit] = @exec.Waiter()
  cf_state.unit_ops[op_id] = waiter
  defer cf_state.unit_ops.remove(op_id)
  (h.write)(op_id, self.sock_id, bytes_to_latin1(data))
  waiter.wait() catch {
    err => raise map_waiter_net_err(err, m => @trait.NetError::IoError(m))
  }
}

///|
pub impl @trait.Transport for CfTransport with fn start_tls(
  self,
  host~,
  tls_config~,
) {
  ignore(host)
  ignore(tls_config)
  if self.closed {
    raise @trait.NetError::Closed
  }
  if self.reading {
    raise @trait.NetError::TlsError("cannot start_tls while a read is pending")
  }
  if !self.read_buf.is_empty() {
    raise @trait.NetError::TlsError(
      "unexpected buffered bytes before start_tls",
    )
  }
  let h = require_host()
  let op_id = alloc_op_id()
  let waiter : @exec.Waiter[Unit] = @exec.Waiter()
  cf_state.unit_ops[op_id] = waiter
  defer cf_state.unit_ops.remove(op_id)
  (h.start_tls)(op_id, self.sock_id)
  waiter.wait() catch {
    @trait.NetError::IoError(m) => raise @trait.NetError::TlsError(m)
    err => raise map_waiter_net_err(err, m => @trait.NetError::TlsError(m))
  }
}

///|
pub impl @trait.Transport for CfTransport with fn close(self) {
  if !self.closed {
    self.closed = true
    self.read_buf.clear()
    self.read_err = None
    if self.read_waiter is Some(waiter) {
      self.read_waiter = None
      waiter.resolve(None)
    }
    if cf_state.host is Some(h) {
      (h.close)(self.sock_id)
    }
  }
}

///|
pub impl @trait.Transport for CfTransport with fn is_closed(self) {
  self.closed
}

///|
pub extend CfTransport with @trait.Transport::{
  read,
  write,
  start_tls,
  close,
  is_closed,
}

///|
pub extend CfDialer with @trait.Dialer::{dial}
