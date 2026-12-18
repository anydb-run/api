///|
priv struct TlsUpgraderBox {
  mut fn_opt : (async (&@trait.Transport, Int64, String, @trait.TlsConfig) -> &@trait.Transport raise @trait.NetError)?
}

///|
let tls_upgrader_box : TlsUpgraderBox = { fn_opt: None, }

///|
pub fn register_tls_upgrader(
  upgrader : async (&@trait.Transport, Int64, String, @trait.TlsConfig) -> &@trait.Transport raise @trait.NetError,
) -> Unit {
  tls_upgrader_box.fn_opt = Some(upgrader)
}

///|
/// Async Windows Winsock2/IOCP TCP transport.
pub struct WinTcpTransport {
  priv drv : WinDriver
  priv sock : Int64
  priv skip_ok : Bool
  priv mut closed : Bool
  priv mut tls_overlay : &@trait.Transport?
}

///|
pub fn WinTcpTransport::from_raw_socket(
  drv : WinDriver,
  sock : Int64,
) -> WinTcpTransport {
  let skip_ok = if sock >= 0L {
    ffi_associate_client_sock(drv.raw, sock) != 0
  } else {
    false
  }
  { drv, sock, skip_ok, closed: sock < 0L, tls_overlay: None, }
}

///|
pub fn WinTcpTransport::raw_socket(self : WinTcpTransport) -> Int64 {
  self.sock
}

///|
pub impl @trait.Transport for WinTcpTransport with fn read(self) {
  if self.tls_overlay is Some(t) {
    return t.read()
  }
  if self.closed || self.sock < 0L {
    return None
  }
  if self.drv.closed {
    raise @trait.NetError::Closed
  }
  let op_id = ffi_op_recv(
    self.drv.raw,
    self.sock,
    16384,
    if self.skip_ok {
      1
    } else {
      0
    },
    self.drv.status_out,
    self.drv.err_out,
  )
  if op_id < 0L {
    raise net_error_from_wsa(self.drv.err_out[0], "tcp read")
  }
  if op_id == 0L {
    let n = self.drv.status_out[0]
    if n <= 0 {
      return None
    }
    return Some(ffi_driver_take_imm_bytes(self.drv.raw, n))
  }
  let out = self.drv.await_op(op_id, want_bytes=true) catch {
    @trait.NetError::Closed => raise @trait.NetError::Closed
    err => raise @trait.NetError::IoError(err.to_string())
  }
  if out.res < 0 {
    raise net_error_from_wsa(out.err, "tcp read")
  }
  if out.res == 0 {
    return None
  }
  Some(out.bytes)
}

///|
pub impl @trait.Transport for WinTcpTransport with fn write(self, data) {
  if self.tls_overlay is Some(t) {
    t.write(data)
    return
  }
  if self.closed || self.sock < 0L {
    raise @trait.NetError::Closed
  }
  if self.drv.closed {
    raise @trait.NetError::Closed
  }
  let total = data.length()
  if total == 0 {
    return
  }
  let bytes = data.data()
  let base_off = data.start_offset()
  let skip_flag : Int32 = if self.skip_ok { 1 } else { 0 }
  let mut off = 0
  while off < total {
    // Only the overlapped fallback needs its own buffer. Bound each
    // outstanding copy even when a peer stalls on a large write.
    let remaining = total - off
    if remaining > 16384 {
      let sent = @trait.Transport::try_writev(self, b"", data[off:], b"")
      if sent > 0 {
        off += sent
        continue
      }
    }
    let chunk_len = remaining.min(16384)
    let op_id = ffi_op_send(
      self.drv.raw,
      self.sock,
      bytes,
      base_off + off,
      chunk_len,
      skip_flag,
      self.drv.status_out,
      self.drv.err_out,
    )
    if op_id < 0L {
      raise net_error_from_wsa(self.drv.err_out[0], "tcp write")
    }
    if op_id == 0L {
      let n = self.drv.status_out[0]
      if n <= 0 {
        raise @trait.NetError::Closed
      }
      off += n
      continue
    }
    let out = self.drv.await_op(op_id) catch {
      @trait.NetError::Closed => raise @trait.NetError::Closed
      err => raise @trait.NetError::IoError(err.to_string())
    }
    if out.res < 0 {
      raise net_error_from_wsa(out.err, "tcp write")
    }
    if out.res == 0 {
      raise @trait.NetError::Closed
    }
    off += out.res
  }
}

///|
pub impl @trait.Transport for WinTcpTransport with fn try_writev(
  self,
  head,
  data,
  tail,
) {
  if self.tls_overlay is Some(_) || self.closed || self.sock < 0L {
    return 0
  }
  ffi_try_send_parts(
    self.sock,
    head.data(),
    head.start_offset(),
    head.length(),
    data.data(),
    data.start_offset(),
    data.length(),
    tail.data(),
    tail.start_offset(),
    tail.length(),
  )
}

///|
pub impl @trait.Transport for WinTcpTransport with fn start_tls(
  self,
  host~,
  tls_config~,
) {
  if self.closed {
    raise @trait.NetError::Closed
  }
  if self.tls_overlay is Some(_) {
    return
  }
  match tls_upgrader_box.fn_opt {
    Some(upgrader) => {
      let raw_copy : WinTcpTransport = {
        drv: self.drv,
        sock: self.sock,
        skip_ok: self.skip_ok,
        closed: false,
        tls_overlay: None,
      }
      let upgraded = upgrader(
        raw_copy as &@trait.Transport,
        self.sock,
        host,
        tls_config,
      )
      self.tls_overlay = Some(upgraded)
    }
    None =>
      raise @trait.NetError::TlsError("TLS upgrader not registered in hio/sys")
  }
}

///|
pub impl @trait.Transport for WinTcpTransport with fn close(self) {
  if !self.closed {
    self.closed = true
    match self.tls_overlay {
      Some(t) => t.close()
      None => if self.sock >= 0L { ignore(ffi_sock_close(self.sock)) }
    }
  }
}

///|
pub impl @trait.Transport for WinTcpTransport with fn is_closed(self) {
  self.closed
}

///|
pub extend WinTcpTransport with @trait.Transport::{
  read,
  write,
  try_writev,
  start_tls,
  close,
  is_closed,
}

///|
/// Async Windows TCP dialer backed by `WinDriver` (`ConnectEx`).
pub struct WinDialer {
  priv drv : WinDriver
}

///|
pub fn WinDialer::new(drv : WinDriver) -> WinDialer {
  { drv, }
}

///|
pub impl @trait.Dialer for WinDialer with fn dial(
  self,
  host,
  port,
  tls~,
  tls_config~,
) {
  if self.drv.closed {
    raise @trait.NetError::Closed
  }
  let host_bytes = @utf8.encode(host)
  let sock_out = FixedArray::make(1, -1L)
  let op_id = ffi_op_connect(
    self.drv.raw,
    host_bytes,
    host_bytes.length(),
    port,
    sock_out,
    self.drv.err_out,
  )
  if op_id <= 0L {
    let msg = @utf8.decode_lossy(ffi_strerror(self.drv.err_out[0]))
    raise @trait.NetError::ConnectFailed("connect \{host}:\{port}: \{msg}")
  }
  let sock = sock_out[0]
  let out = self.drv.await_op(
    op_id,
    on_cancel=cancelled_in_c => {
      if !cancelled_in_c && sock >= 0L {
        ignore(ffi_sock_close(sock))
      }
    },
    on_discard=_ => if sock >= 0L { ignore(ffi_sock_close(sock)) },
  ) catch {
    err => raise @trait.NetError::ConnectFailed("connect cancelled: \{err}")
  }
  if out.res < 0 {
    if sock >= 0L {
      ignore(ffi_sock_close(sock))
    }
    let msg = @utf8.decode_lossy(ffi_strerror(out.err))
    raise @trait.NetError::ConnectFailed("connect \{host}:\{port}: \{msg}")
  }
  let transport = WinTcpTransport::from_raw_socket(self.drv, sock)
  if tls is On {
    let sni = match tls_config.server_name {
      Some(s) => s
      None => host
    }
    errdefer transport.close()
    transport.start_tls(host=sni, tls_config~)
  }
  transport as &@trait.Transport
}

///|
pub extend WinDialer with @trait.Dialer::{dial}

///|
/// Async Windows TCP listener backed by `WinDriver` (`AcceptEx`).
pub struct WinTcpListener {
  priv drv : WinDriver
  priv sock : Int64
  priv family : Int32
  priv mut associated : Bool
  priv mut closed : Bool
}

///|
pub fn WinTcpListener::bind(
  drv : WinDriver,
  host : String,
  port : Int32,
  cfg : @trait.SockCfg,
) -> WinTcpListener raise @trait.IoError {
  let hb = @utf8.encode(host)
  let fam_out = FixedArray::make(1, 2)
  let err_out = FixedArray::make(1, 0)
  let sock = ffi_tcp_listen(
    hb,
    hb.length(),
    port,
    if cfg.reuse_addr {
      1
    } else {
      0
    },
    if cfg.nodelay {
      1
    } else {
      0
    },
    cfg.snd_buf.unwrap_or(-1),
    cfg.rcv_buf.unwrap_or(-1),
    match cfg.v6_only {
      Some(true) => 1
      Some(false) => 0
      None => -1
    },
    fam_out,
    err_out,
  )
  if sock < 0L {
    raise io_error_from_wsa(err_out[0], "tcp listen \{host}:\{port}")
  }
  { drv, sock, family: fam_out[0], associated: false, closed: false, }
}

///|
pub fn WinTcpListener::from_raw_socket(
  drv : WinDriver,
  sock : Int64,
) -> WinTcpListener {
  let family = if sock >= 0L { ffi_sock_family(sock) } else { 2 }
  { drv, sock, family, associated: false, closed: sock < 0L, }
}

///|
pub fn WinTcpListener::raw_socket(self : WinTcpListener) -> Int64 {
  self.sock
}

///|
pub impl @trait.Listener for WinTcpListener with fn local_port(self) {
  ffi_tcp_local_port(self.sock)
}

///|
pub impl @trait.Listener for WinTcpListener with fn accept(self) {
  for ;; {
    if self.closed || self.drv.closed || self.sock < 0L {
      return None
    }
    if !self.associated {
      ffi_associate_listen_sock(self.drv.raw, self.sock)
      self.associated = true
    }
    let op_id = ffi_op_accept(
      self.drv.raw,
      self.sock,
      self.family,
      self.drv.err_out,
    )
    if op_id <= 0L {
      return None
    }
    let out = self.drv.await_op(op_id, want_socket=true, want_peer=true, on_discard=out => {
      if out.sock >= 0L {
        ignore(ffi_sock_close(out.sock))
      }
    }) catch {
      _ => return None
    }
    if out.res >= 0 && out.sock >= 0L {
      let tr = WinTcpTransport::from_raw_socket(self.drv, out.sock)
      return Some((tr as &@trait.Transport, out.peer))
    }
    let kind = wsa_to_kind(out.err)
    if kind is WouldBlock {
      continue
    }
    return None
  }
}

///|
pub impl @trait.Listener for WinTcpListener with fn close(self) {
  if !self.closed {
    self.closed = true
    if self.sock >= 0L {
      ignore(ffi_sock_close(self.sock))
    }
  }
}

///|
pub extend WinTcpListener with @trait.Listener::{local_port, accept, close}

///|
priv struct DriverRegistry {
  items : Array[WinDriver]
}

///|
let win_driver_registry : DriverRegistry = { items: [], }

///|
fn register_win_driver(drv : WinDriver) -> Unit {
  win_driver_registry.items.retain(d => !d.closed)
  win_driver_registry.items.push(drv)
}

///|
fn resolve_win_driver(
  driver : &@trait.IoDriver,
  preferred : WinDriver?,
) -> WinDriver raise @trait.IoError {
  let desc = driver.platform_desc()
  if desc.os_name != "windows" {
    raise @trait.IoError(
      kind=InvalidInput,
      code=-22,
      msg="expected windows IoDriver, got \{desc.os_name}",
    )
  }
  if preferred is Some(d) && !d.closed {
    return d
  }
  let len = win_driver_registry.items.length()
  for idx = len - 1; idx >= 0; idx = idx - 1 {
    let d = win_driver_registry.items[idx]
    if !d.closed {
      return d
    }
  }
  raise @trait.IoError(
    kind=InvalidInput,
    code=-9,
    msg="WinDriver is closed or not registered",
  )
}

///|
/// Windows `@trait.Platform` implementation.
pub struct WinPlatform {
  priv mut last_driver : WinDriver?
}

///|
pub fn WinPlatform::new() -> WinPlatform {
  { last_driver: None, }
}

///|
pub impl @trait.Platform for WinPlatform with fn desc(_self) {
  {
    os_name: "windows",
    arch: @utf8.decode_lossy(ffi_arch_name()),
    reactor: Iocp,
    version: @utf8.decode_lossy(ffi_os_version()),
  }
}

///|
pub impl @trait.Platform for WinPlatform with fn probe_topo(_self) {
  WinTopology::probe() as &@trait.Topology
}

///|
pub impl @trait.Platform for WinPlatform with fn new_driver(self, cfg) {
  let drv = WinDriver::new(cfg)
  self.last_driver = Some(drv)
  drv as &@trait.IoDriver
}

///|
pub impl @trait.Platform for WinPlatform with fn new_dialer(self, driver) {
  let drv = resolve_win_driver(driver, self.last_driver)
  WinDialer::new(drv) as &@trait.Dialer
}

///|
pub impl @trait.Platform for WinPlatform with fn listen_tcp(
  self,
  driver,
  host,
  port,
  cfg,
) {
  let drv = resolve_win_driver(driver, self.last_driver)
  WinTcpListener::bind(drv, host, port, cfg) as &@trait.Listener
}

///|
pub extend WinPlatform with @trait.Platform::{
  desc,
  probe_topo,
  new_driver,
  new_dialer,
  listen_tcp,
}
