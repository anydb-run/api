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
/// Probe whether the Linux kernel supports `kTLS` (`TCP_ULP` `"tls"`).
pub fn ktls_probe() -> Bool {
  ffi_ktls_probe() != 0
}

///|
/// Async Linux TCP transport driven by `LinuxDriver` (`io_uring` or `epoll`).
pub struct LinuxTcpTransport {
  priv drv : LinuxDriver
  priv fd : Int32
  priv mut closed : Bool
  priv mut dirty_rd : Bool
  priv mut tls_overlay : &@trait.Transport?
}

///|
pub fn LinuxTcpTransport::from_raw_fd(
  drv : LinuxDriver,
  fd : Int32,
) -> LinuxTcpTransport {
  if fd >= 0 && drv.cap_val.registered_fds {
    ignore(ffi_register_fd(drv.raw, fd))
  }
  { drv, fd, closed: fd < 0, dirty_rd: false, tls_overlay: None, }
}

///|
pub fn LinuxTcpTransport::raw_fd(self : LinuxTcpTransport) -> Int32 {
  self.fd
}

///|
pub impl @trait.Transport for LinuxTcpTransport with fn ktls_fd(self) {
  if self.closed || self.tls_overlay is Some(_) {
    -1
  } else {
    self.fd
  }
}

///|
pub impl @trait.Transport for LinuxTcpTransport with fn read(self) {
  if self.tls_overlay is Some(t) {
    return t.read()
  }
  if self.closed || self.fd < 0 {
    return None
  }
  if self.drv.closed {
    raise @trait.NetError::Closed
  }
  if !self.dirty_rd {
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
  }
  let op_id = ffi_op_recv(self.drv.raw, self.fd, 16384, self.drv.err_out)
  if op_id <= 0L {
    raise net_error_from_errno(self.drv.err_out[0], "tcp read")
  }
  let out = self.drv.await_op(op_id, want_bytes=true, on_cancel=_ => {
    self.dirty_rd = true
  }) catch {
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
pub impl @trait.Transport for LinuxTcpTransport with fn try_writev(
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
pub impl @trait.Transport for LinuxTcpTransport with fn write(self, data) {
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
pub impl @trait.Transport for LinuxTcpTransport with fn start_tls(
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
      let raw_copy = LinuxTcpTransport::from_raw_fd(self.drv, self.fd)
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
pub impl @trait.Transport for LinuxTcpTransport with fn close(self) {
  if !self.closed {
    self.closed = true
    match self.tls_overlay {
      Some(t) => t.close()
      None =>
        if self.fd >= 0 {
          ffi_unregister_fd(self.drv.raw, self.fd)
          ignore(ffi_fd_close(self.fd))
        }
    }
  }
}

///|
pub impl @trait.Transport for LinuxTcpTransport with fn is_closed(self) {
  self.closed
}

///|
pub extend LinuxTcpTransport with @trait.Transport::{
  read,
  write,
  start_tls,
  close,
  is_closed,
}

///|
/// Async Linux TCP dialer backed by `LinuxDriver`.
pub struct LinuxDialer {
  priv drv : LinuxDriver
}

///|
pub fn LinuxDialer::new(drv : LinuxDriver) -> LinuxDialer {
  { drv, }
}

///|
pub impl @trait.Dialer for LinuxDialer with fn dial(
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
  let transport = LinuxTcpTransport::from_raw_fd(self.drv, sfd)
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
pub extend LinuxDialer with @trait.Dialer::{dial}

///|
/// Async Linux TCP listener backed by `LinuxDriver`.
pub struct LinuxTcpListener {
  priv drv : LinuxDriver
  priv fd : Int32
  priv mut closed : Bool
}

///|
pub fn LinuxTcpListener::bind(
  drv : LinuxDriver,
  host : String,
  port : Int32,
  cfg : @trait.SockCfg,
) -> LinuxTcpListener raise @trait.IoError {
  let fd = @posix.tcp_listen_raw(host, port, cfg)
  { drv, fd, closed: false, }
}

///|
pub fn LinuxTcpListener::from_raw_fd(
  drv : LinuxDriver,
  fd : Int32,
) -> LinuxTcpListener {
  { drv, fd, closed: fd < 0, }
}

///|
pub fn LinuxTcpListener::wrap_driver(
  driver : &@trait.IoDriver,
  fd : Int32,
) -> LinuxTcpListener raise @trait.IoError {
  let drv = resolve_linux_driver(driver, None)
  LinuxTcpListener::from_raw_fd(drv, fd)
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
  let drv = resolve_linux_driver(driver, None)
  drv.poll_fd(fd, events)
}

///|
pub fn LinuxTcpListener::raw_fd(self : LinuxTcpListener) -> Int32 {
  self.fd
}

///|
pub impl @trait.Listener for LinuxTcpListener with fn local_port(self) {
  @posix.tcp_local_port_raw(self.fd)
}

///|
pub impl @trait.Listener for LinuxTcpListener with fn accept(self) {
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
      let tr = LinuxTcpTransport::from_raw_fd(self.drv, out.res)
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
pub impl @trait.Listener for LinuxTcpListener with fn close(self) {
  if !self.closed {
    self.closed = true
    if self.fd >= 0 {
      ffi_listener_close(self.drv.raw, self.fd)
      ignore(ffi_fd_close(self.fd))
    }
  }
}

///|
pub extend LinuxTcpListener with @trait.Listener::{local_port, accept, close}

///|
priv struct DriverRegistry {
  items : Array[LinuxDriver]
}

///|
let linux_driver_registry : DriverRegistry = { items: [], }

///|
fn register_linux_driver(drv : LinuxDriver) -> Unit {
  linux_driver_registry.items.retain(d => !d.closed)
  linux_driver_registry.items.push(drv)
}

///|
fn resolve_linux_driver(
  driver : &@trait.IoDriver,
  preferred : LinuxDriver?,
) -> LinuxDriver raise @trait.IoError {
  let desc = driver.platform_desc()
  if desc.os_name != "linux" {
    raise @trait.IoError(
      kind=InvalidInput,
      code=-22,
      msg="expected linux IoDriver, got \{desc.os_name}",
    )
  }
  let reactor = driver.cap().reactor
  if preferred is Some(d) && !d.closed && d.cap_val.reactor == reactor {
    return d
  }
  let len = linux_driver_registry.items.length()
  for idx = len - 1; idx >= 0; idx = idx - 1 {
    let d = linux_driver_registry.items[idx]
    if !d.closed && d.cap_val.reactor == reactor {
      return d
    }
  }
  raise @trait.IoError(
    kind=InvalidInput,
    code=-9,
    msg="LinuxDriver is closed or not registered",
  )
}

///|
/// Linux `@trait.Platform` implementation.
pub struct LinuxPlatform {
  priv backend : LinuxBackend
  priv mut last_driver : LinuxDriver?
}

///|
pub fn LinuxPlatform::new(backend~ : LinuxBackend = Auto) -> LinuxPlatform {
  { backend, last_driver: None, }
}

///|
pub impl @trait.Platform for LinuxPlatform with fn desc(self) {
  let reactor : @trait.ReactorKind = match self.backend {
    Epoll => Epoll
    Auto | IoUring => IoUring
  }
  {
    os_name: "linux",
    arch: @utf8.decode_lossy(ffi_arch_name()),
    reactor,
    version: @utf8.decode_lossy(ffi_os_version()),
  }
}

///|
pub impl @trait.Platform for LinuxPlatform with fn probe_topo(_self) {
  LinuxTopology::probe() as &@trait.Topology
}

///|
pub impl @trait.Platform for LinuxPlatform with fn new_driver(self, cfg) {
  let drv = LinuxDriver::new(cfg, backend=self.backend)
  register_linux_driver(drv)
  self.last_driver = Some(drv)
  drv as &@trait.IoDriver
}

///|
pub impl @trait.Platform for LinuxPlatform with fn new_dialer(self, driver) {
  let drv = resolve_linux_driver(driver, self.last_driver)
  LinuxDialer::new(drv) as &@trait.Dialer
}

///|
pub impl @trait.Platform for LinuxPlatform with fn listen_tcp(
  self,
  driver,
  host,
  port,
  cfg,
) {
  let drv = resolve_linux_driver(driver, self.last_driver)
  LinuxTcpListener::bind(drv, host, port, cfg) as &@trait.Listener
}

///|
pub extend LinuxPlatform with @trait.Platform::{
  desc,
  probe_topo,
  new_driver,
  new_dialer,
  listen_tcp,
}
