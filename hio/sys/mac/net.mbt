///|
priv struct TlsUpgraderBox {
  mut fn_opt : (async (&@trait.Transport, Int32, String, @trait.TlsConfig) -> &@trait.Transport raise @trait.NetError)?
}

///|
let tls_upgrader_box : TlsUpgraderBox = { fn_opt: None, }

///|
pub fn register_tls_upgrader(
  upgrader : async (&@trait.Transport, Int32, String, @trait.TlsConfig) -> &@trait.Transport raise @trait.NetError,
) -> Unit {
  tls_upgrader_box.fn_opt = Some(upgrader)
}

///|
/// Async macOS TCP transport driven by `MacDriver` (`kqueue`).
pub struct MacTcpTransport {
  priv drv : MacDriver
  priv fd : Int32
  priv mut closed : Bool
  priv mut tls_overlay : &@trait.Transport?
}

///|
pub fn MacTcpTransport::from_raw_fd(
  drv : MacDriver,
  fd : Int32,
) -> MacTcpTransport {
  { drv, fd, closed: fd < 0, tls_overlay: None, }
}

///|
pub fn MacTcpTransport::raw_fd(self : MacTcpTransport) -> Int32 {
  self.fd
}

///|
pub impl @trait.Transport for MacTcpTransport with fn ktls_fd(self) {
  if self.closed || self.drv.closed || self.tls_overlay is Some(_) {
    -1
  } else {
    self.fd
  }
}

///|
pub impl @trait.Transport for MacTcpTransport with fn read(self) {
  if self.tls_overlay is Some(t) {
    return t.read()
  }
  if self.closed || self.fd < 0 {
    return None
  }
  if self.drv.closed {
    raise @trait.NetError::Closed
  }
  let imm = ffi_try_recv(self.drv.raw, self.fd, 16384, self.drv.err_out)
  if imm > 0 {
    return Some(ffi_driver_take_imm_bytes(self.drv.raw, imm))
  }
  if imm == 0 {
    return None
  }
  if imm == -2 {
    raise net_error_from_errno(self.drv.err_out[0], "tcp read")
  }
  let op_id = ffi_op_recv(self.drv.raw, self.fd, 16384, self.drv.err_out)
  if op_id <= 0L {
    raise net_error_from_errno(self.drv.err_out[0], "tcp read")
  }
  let out = self.drv.await_op(op_id, want_bytes=true) catch {
    @trait.NetError::Closed => raise @trait.NetError::Closed
    err => raise @trait.NetError::IoError(err.to_string())
  }
  if out.res == 0 {
    return None
  }
  if out.res < 0 {
    raise net_error_from_errno(-out.res, "tcp read")
  }
  Some(out.bytes)
}

///|
pub impl @trait.Transport for MacTcpTransport with fn try_writev(
  self,
  head,
  data,
  tail,
) {
  if self.closed ||
    self.fd < 0 ||
    self.drv.closed ||
    self.tls_overlay is Some(_) {
    return 0
  }
  @posix.try_writev(self.fd, head, data, tail)
}

///|
pub impl @trait.Transport for MacTcpTransport with fn write(self, data) {
  if self.tls_overlay is Some(t) {
    t.write(data)
    return
  }
  let mut off = 0
  for ;; {
    if self.closed || self.fd < 0 || self.drv.closed {
      raise @trait.NetError::Closed
    }
    off = @posix.send_available(self.fd, data, off)
    if off == data.length() {
      return
    }
    // Wait for capacity, then resume from the original view.
    ignore(self.drv.poll_fd(self.fd, 2)) catch {
      err => raise @trait.NetError::IoError(err.message())
    }
  }
}

///|
pub impl @trait.Transport for MacTcpTransport with fn start_tls(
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
      let raw_copy = MacTcpTransport::from_raw_fd(self.drv, self.fd)
      let upgraded = upgrader(
        raw_copy as &@trait.Transport,
        self.fd,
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
pub impl @trait.Transport for MacTcpTransport with fn close(self) {
  if !self.closed {
    self.closed = true
    match self.tls_overlay {
      Some(t) => t.close()
      None => if self.fd >= 0 { ignore(ffi_fd_close(self.fd)) }
    }
  }
}

///|
pub impl @trait.Transport for MacTcpTransport with fn is_closed(self) {
  self.closed
}

///|
pub extend MacTcpTransport with @trait.Transport::{
  read,
  write,
  start_tls,
  close,
  is_closed,
}

///|
/// Async macOS TCP dialer backed by `MacDriver`.
pub struct MacDialer {
  priv drv : MacDriver
}

///|
pub fn MacDialer::new(drv : MacDriver) -> MacDialer {
  { drv, }
}

///|
pub impl @trait.Dialer for MacDialer with fn dial(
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
  let fd_out = FixedArray::make(1, -1)
  let err_out = FixedArray::make(1, 0)
  let op_id = ffi_op_connect(
    self.drv.raw,
    host_bytes,
    host_bytes.length(),
    port,
    fd_out,
    err_out,
  )
  if op_id <= 0L {
    let msg = @posix.error_detail(err_out[0])
    raise @trait.NetError::ConnectFailed("connect \{host}:\{port}: \{msg}")
  }
  let sfd = fd_out[0]
  let out = self.drv.await_op(
    op_id,
    on_cancel=cancelled_in_c => {
      if !cancelled_in_c && sfd >= 0 {
        ignore(ffi_fd_close(sfd))
      }
    },
    on_discard=_ => if sfd >= 0 { ignore(ffi_fd_close(sfd)) },
  ) catch {
    err => raise @trait.NetError::ConnectFailed("connect cancelled: \{err}")
  }
  if out.res < 0 {
    if sfd >= 0 {
      ignore(ffi_fd_close(sfd))
    }
    let msg = @posix.error_detail(-out.res)
    raise @trait.NetError::ConnectFailed("connect \{host}:\{port}: \{msg}")
  }
  let transport = MacTcpTransport::from_raw_fd(self.drv, sfd)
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
pub extend MacDialer with @trait.Dialer::{dial}

///|
/// Async macOS TCP listener backed by `MacDriver`.
pub struct MacTcpListener {
  priv drv : MacDriver
  priv fd : Int32
  priv mut closed : Bool
}

///|
pub fn MacTcpListener::bind(
  drv : MacDriver,
  host : String,
  port : Int32,
  cfg : @trait.SockCfg,
) -> MacTcpListener raise @trait.IoError {
  let fd = @posix.tcp_listen_raw(host, port, cfg)
  { drv, fd, closed: false, }
}

///|
pub fn MacTcpListener::from_raw_fd(
  drv : MacDriver,
  fd : Int32,
) -> MacTcpListener {
  { drv, fd, closed: fd < 0, }
}

///|
pub fn MacTcpListener::wrap_driver(
  driver : &@trait.IoDriver,
  fd : Int32,
) -> MacTcpListener raise @trait.IoError {
  let drv = resolve_mac_driver(driver, None)
  MacTcpListener::from_raw_fd(drv, fd)
}

///|
pub fn tcp_listen_raw(
  host : String,
  port : Int32,
  cfg : @trait.SockCfg,
) -> Int32 raise @trait.IoError {
  @posix.tcp_listen_raw(host, port, cfg)
}

///|
pub fn tcp_local_port_raw(fd : Int32) -> Int32 {
  @posix.tcp_local_port_raw(fd)
}

///|
pub async fn poll_driver_fd(
  driver : &@trait.IoDriver,
  fd : Int32,
  events : Int32,
) -> Int32 raise @trait.IoError {
  let drv = resolve_mac_driver(driver, None)
  drv.poll_fd(fd, events)
}

///|
pub fn MacTcpListener::raw_fd(self : MacTcpListener) -> Int32 {
  self.fd
}

///|
pub impl @trait.Listener for MacTcpListener with fn local_port(self) {
  @posix.tcp_local_port_raw(self.fd)
}

///|
pub impl @trait.Listener for MacTcpListener with fn accept(self) {
  for ;; {
    if self.closed || self.drv.closed || self.fd < 0 {
      return None
    }
    let op_id = ffi_op_accept(self.drv.raw, self.fd, self.drv.err_out)
    if op_id <= 0L {
      return None
    }
    let out = self.drv.await_op(op_id, want_peer=true, on_discard=out => {
      if out.res >= 0 {
        ignore(ffi_fd_close(out.res))
      }
    }) catch {
      _ => return None
    }
    if out.res >= 0 {
      let tr = MacTcpTransport::from_raw_fd(self.drv, out.res)
      return Some((tr as &@trait.Transport, out.peer))
    }
    let kind = errno_to_kind(-out.res)
    if kind is (Interrupted | WouldBlock) {
      continue
    }
    return None
  }
}

///|
pub impl @trait.Listener for MacTcpListener with fn close(self) {
  if !self.closed {
    self.closed = true
    if self.fd >= 0 {
      ignore(ffi_fd_close(self.fd))
    }
  }
}

///|
pub extend MacTcpListener with @trait.Listener::{local_port, accept, close}

///|
priv struct DriverRegistry {
  items : Array[MacDriver]
}

///|
let mac_driver_registry : DriverRegistry = { items: [], }

///|
fn register_mac_driver(drv : MacDriver) -> Unit {
  mac_driver_registry.items.retain(d => !d.closed)
  mac_driver_registry.items.push(drv)
}

///|
fn resolve_mac_driver(
  driver : &@trait.IoDriver,
  preferred : MacDriver?,
) -> MacDriver raise @trait.IoError {
  let desc = driver.platform_desc()
  if desc.os_name != "macos" {
    raise @trait.IoError(
      kind=InvalidInput,
      code=-22,
      msg="expected macos IoDriver, got \{desc.os_name}",
    )
  }
  if preferred is Some(d) && !d.closed {
    return d
  }
  let len = mac_driver_registry.items.length()
  for idx = len - 1; idx >= 0; idx = idx - 1 {
    let d = mac_driver_registry.items[idx]
    if !d.closed {
      return d
    }
  }
  raise @trait.IoError(
    kind=InvalidInput,
    code=-9,
    msg="MacDriver is closed or not registered",
  )
}

///|
/// macOS `@trait.Platform` implementation.
pub struct MacPlatform {
  priv mut last_driver : MacDriver?
}

///|
pub fn MacPlatform::new() -> MacPlatform {
  { last_driver: None, }
}

///|
pub impl @trait.Platform for MacPlatform with fn desc(_self) {
  {
    os_name: "macos",
    arch: @utf8.decode_lossy(ffi_arch_name()),
    reactor: Kqueue,
    version: @utf8.decode_lossy(ffi_os_version()),
  }
}

///|
pub impl @trait.Platform for MacPlatform with fn probe_topo(_self) {
  MacTopology::probe() as &@trait.Topology
}

///|
pub impl @trait.Platform for MacPlatform with fn new_driver(self, cfg) {
  let drv = MacDriver::new(cfg)
  self.last_driver = Some(drv)
  drv as &@trait.IoDriver
}

///|
pub impl @trait.Platform for MacPlatform with fn new_dialer(self, driver) {
  let drv = resolve_mac_driver(driver, self.last_driver)
  MacDialer::new(drv) as &@trait.Dialer
}

///|
pub impl @trait.Platform for MacPlatform with fn listen_tcp(
  self,
  driver,
  host,
  port,
  cfg,
) {
  let drv = resolve_mac_driver(driver, self.last_driver)
  MacTcpListener::bind(drv, host, port, cfg) as &@trait.Listener
}

///|
pub extend MacPlatform with @trait.Platform::{
  desc,
  probe_topo,
  new_driver,
  new_dialer,
  listen_tcp,
}
