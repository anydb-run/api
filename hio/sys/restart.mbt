///|
/// Graceful restart, drain tracking, signal handling, `FdListener`, and `SCM_RIGHTS` handover.

///|
/// Tracks active connections, in-flight requests, and graceful drain state.
pub struct DrainTracker {
  priv mut draining : Bool
  priv mut conns : Int32
  priv mut reqs : Int32
  priv drained : @exec.Cond
  priv trigger_cond : @exec.Cond
  priv conn_slot_cond : @exec.Cond
}

///|
pub fn DrainTracker::DrainTracker() -> DrainTracker {
  {
    draining: false,
    conns: 0,
    reqs: 0,
    drained: @exec.Cond(),
    trigger_cond: @exec.Cond(),
    conn_slot_cond: @exec.Cond(),
  }
}

///|
pub fn DrainTracker::drain_cond(self : DrainTracker) -> @exec.Cond {
  self.trigger_cond
}

///|
pub fn DrainTracker::is_draining(self : DrainTracker) -> Bool {
  self.draining
}

///|
pub fn DrainTracker::trigger(self : DrainTracker) -> Unit {
  if !self.draining {
    self.draining = true
    self.trigger_cond.broadcast()
    self.conn_slot_cond.broadcast()
  }
  if self.conns <= 0 && self.reqs <= 0 {
    self.drained.broadcast()
  }
}

///|
pub fn DrainTracker::on_conn_open(self : DrainTracker) -> Unit {
  self.conns += 1
}

///|
pub fn DrainTracker::on_conn_close(self : DrainTracker) -> Unit {
  if self.conns > 0 {
    self.conns -= 1
  }
  self.conn_slot_cond.signal()
  if self.draining && self.conns <= 0 && self.reqs <= 0 {
    self.drained.broadcast()
  }
}

///|
pub async fn DrainTracker::wait_conn_slot(
  self : DrainTracker,
  max_conns : Int32,
) -> Unit {
  if max_conns <= 0 {
    return
  }
  while !self.draining && self.conns >= max_conns {
    self.conn_slot_cond.wait()
  }
}

///|
pub fn DrainTracker::on_req_start(self : DrainTracker) -> Unit {
  self.reqs += 1
}

///|
pub fn DrainTracker::on_req_end(self : DrainTracker) -> Unit {
  if self.reqs > 0 {
    self.reqs -= 1
  }
  if self.draining && self.conns <= 0 && self.reqs <= 0 {
    self.drained.broadcast()
  }
}

///|
pub fn DrainTracker::active_conns(self : DrainTracker) -> Int32 {
  self.conns
}

///|
pub fn DrainTracker::in_flight_reqs(self : DrainTracker) -> Int32 {
  self.reqs
}

///|
pub async fn DrainTracker::wait_drained(
  self : DrainTracker,
  timeout_ms : Int32,
) -> Bool {
  self.trigger()
  if self.conns <= 0 && self.reqs <= 0 {
    return true
  }
  let res = @exec.with_timeout_opt(timeout_ms, () => {
    while self.conns > 0 || self.reqs > 0 {
      self.drained.wait()
    }
    true
  })
  res.unwrap_or(false)
}

///|
/// OS process signal handled by the graceful restart subsystem.
#derive(Eq, Debug)
pub(all) enum Signal {
  Term
  Int
  Usr2
  Hup
}

///|
fn signal_from_code(code : Int32) -> Signal? {
  match code {
    1 => Some(Term)
    2 => Some(Int)
    3 => Some(Usr2)
    4 => Some(Hup)
    _ => None
  }
}

///|
pub fn init_signals() -> Unit {
  (os_ops.init_signals)()
}

///|
pub fn poll_signal() -> Signal? {
  signal_from_code((os_ops.poll_signal_code)())
}

///|
pub async fn wait_signal() -> Signal {
  init_signals()
  let mut use_poll = true
  for ;; {
    if poll_signal() is Some(sig) {
      return sig
    }
    let sig_fd = (os_ops.signal_read_fd)()
    let has_os_reactor = match active_rt_state.driver {
      Some(drv) =>
        drv.platform_desc().reactor is (IoUring | Epoll | Kqueue | Iocp)
      None => false
    }
    if use_poll &&
      sig_fd >= 0 &&
      has_os_reactor &&
      active_rt_state.driver is Some(drv) {
      let ok = try {
        let _ = (os_ops.poll_fd)(drv, sig_fd, 1)
        true
      } catch {
        @trait.IoError::IoError(kind=Interrupted, ..) => true
        @trait.IoError::IoError(kind=InvalidInput | Unsupported, ..) => {
          use_poll = false
          false
        }
        _ => {
          use_poll = false
          false
        }
      }
      if !ok {
        let waiter : @exec.Waiter[Unit] = @exec.Waiter()
        waiter.wait()
      }
    } else {
      let waiter : @exec.Waiter[Unit] = @exec.Waiter()
      waiter.wait()
    }
  }
}

///|
/// Non-blocking TCP listener handle transferable across process restarts (`SCM_RIGHTS`).
pub struct FdListener {
  priv fd : Int32
  priv mut inner : &@trait.Listener?
  priv mut closed : Bool
}

///|
pub fn FdListener::bind(
  host : String,
  port : Int32,
  reuse_port~ : Bool = false,
) -> FdListener raise @trait.NetError {
  init_signals()
  let fd = (os_ops.bind_raw_fd)(host, port, reuse_port)
  if fd < 0 {
    raise @trait.NetError::ConnectFailed("tcp listen failed on \{host}:\{port}")
  }
  { fd, inner: None, closed: false, }
}

///|
pub fn FdListener::from_raw_fd(fd : Int32) -> FdListener {
  init_signals()
  { fd, inner: None, closed: fd < 0, }
}

///|
pub fn FdListener::raw_fd(self : FdListener) -> Int32 {
  self.fd
}

///|
fn FdListener::ensure_inner(self : FdListener) -> &@trait.Listener? {
  match self.inner {
    Some(l) => Some(l)
    None =>
      match active_rt_state.driver {
        Some(drv) => {
          let wrapped = (os_ops.wrap_listener_fd)(drv, self.fd) catch {
            _ => return None
          }
          self.inner = Some(wrapped)
          Some(wrapped)
        }
        None => None
      }
  }
}

///|
pub impl @trait.Listener for FdListener with fn local_port(self) {
  (os_ops.local_port_fd)(self.fd)
}

///|
pub impl @trait.Listener for FdListener with fn accept(self) {
  if self.closed || self.fd < 0 {
    return None
  }
  match self.ensure_inner() {
    Some(l) => l.accept()
    None => None
  }
}

///|
pub impl @trait.Listener for FdListener with fn close(self) {
  if !self.closed {
    self.closed = true
    match self.inner {
      Some(l) => l.close()
      None => if self.fd >= 0 { ignore((os_ops.fd_close)(self.fd)) }
    }
  }
}

///|
pub extend FdListener with @trait.Listener::{local_port, accept, close}

///|
/// Control Unix Domain Socket server that transfers a listener fd via `SCM_RIGHTS`.
pub struct HandoffServer {
  priv uds_fd : Int32
  priv path : String
  priv mut handed_off : Bool
  priv mut closed : Bool
}

///|
pub fn HandoffServer::bind(uds_path : String) -> HandoffServer? {
  let fd = (os_ops.uds_bind)(uds_path)
  if fd < 0 {
    None
  } else {
    Some({ uds_fd: fd, path: uds_path, handed_off: false, closed: false, })
  }
}

///|
pub async fn HandoffServer::wait_handoff(
  self : HandoffServer,
  listen_fd : Int32,
  poll_ms~ : Int32 = 20,
  ack_timeout_ms~ : Int32 = 5000,
) -> Bool {
  for ;; {
    if self.closed {
      return false
    }
    let conn_fd = (os_ops.uds_accept_send_fd)(self.uds_fd, listen_fd)
    if conn_fd >= 0 {
      let deadline = @time.recent_ms() + ack_timeout_ms.to_int64()
      for ;; {
        let st = (os_ops.uds_poll_ack)(conn_fd)
        if st == 1 {
          let _ = (os_ops.fd_close)(conn_fd)
          self.handed_off = true
          return true
        }
        if st < 0 || @time.recent_ms() >= deadline {
          let _ = (os_ops.fd_close)(conn_fd)
          break
        }
        @exec.sleep(10)
      }
      continue
    }
    if conn_fd == -1 {
      @exec.sleep(poll_ms)
      continue
    }
    return false
  }
}

///|
pub fn HandoffServer::close(self : HandoffServer) -> Unit {
  if !self.closed {
    self.closed = true
    let _ = (os_ops.fd_close)(self.uds_fd)
    if !self.handed_off {
      let _ = (os_ops.unlink_path)(self.path)
    }
  }
}

///|
/// Handle held by the replacement process to acknowledge readiness to the old process.
pub struct HandoffClient {
  priv mut ack_conn_fd : Int32
}

///|
pub async fn HandoffClient::recv_listener(
  uds_path : String,
  timeout_ms~ : Int32 = 2000,
) -> (FdListener, HandoffClient)? {
  let cfd = (os_ops.uds_connect)(uds_path)
  if cfd < 0 {
    return None
  }
  let deadline = @time.recent_ms() + timeout_ms.to_int64()
  for ;; {
    let fd = (os_ops.uds_poll_recv_fd)(cfd)
    if fd >= 0 {
      return Some((FdListener::from_raw_fd(fd), { ack_conn_fd: cfd, }))
    }
    if fd == -2 || @time.recent_ms() >= deadline {
      let _ = (os_ops.fd_close)(cfd)
      return None
    }
    @exec.sleep(2)
  }
}

///|
pub fn HandoffClient::send_ack(self : HandoffClient) -> Unit {
  if self.ack_conn_fd >= 0 {
    let _ = (os_ops.uds_send_ack)(self.ack_conn_fd)
    self.ack_conn_fd = -1
  }
}

///|
pub fn HandoffClient::close(self : HandoffClient) -> Unit {
  if self.ack_conn_fd >= 0 {
    let _ = (os_ops.fd_close)(self.ack_conn_fd)
    self.ack_conn_fd = -1
  }
}

///|
/// Report service lifecycle state (`READY=1`, `RELOADING=1`, `STOPPING=1`) to `NOTIFY_SOCKET`.
pub fn sd_notify(state : String) -> Unit {
  (os_ops.sd_notify)(state)
}
