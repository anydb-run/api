///|
#borrow(data)
extern "c" fn send(fd : Int32, data : Bytes, off : Int32, len : Int32) -> Int32 = "hio_posix_send"

///|
/// Drain the borrowed view until the socket needs a writable notification.
pub fn send_available(
  fd : Int32,
  data : BytesView,
  start : Int32,
) -> Int32 raise @trait.NetError {
  let mut off = start
  while off < data.length() {
    let sent = send(
      fd,
      data.data(),
      data.start_offset() + off,
      data.length() - off,
    )
    if sent < 0 {
      raise net_error_from_errno(-sent, "tcp write")
    }
    if sent == 0 {
      break
    }
    off += sent
  }
  off
}

///|
#borrow(header, body, tail)
extern "c" fn send_parts(
  fd : Int32,
  header : Bytes,
  hoff : Int32,
  hn : Int32,
  body : Bytes,
  boff : Int32,
  bn : Int32,
  tail : Bytes,
  toff : Int32,
  tn : Int32,
) -> Int32 = "hio_posix_try_send_parts"

///|
/// Borrow the three views for a single nonblocking sendmsg. A zero result
/// hands the entire write back to the async driver, including error handling.
pub fn try_writev(
  fd : Int32,
  head : BytesView,
  data : BytesView,
  tail : BytesView,
) -> Int32 {
  if head.length() > 0x7fffffff - data.length() - tail.length() {
    return 0
  }
  send_parts(
    fd,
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
extern "c" fn ffi_signal_init() -> Int32 = "hio_posix_signal_init"

///|
extern "c" fn ffi_signal_poll() -> Int32 = "hio_posix_signal_poll"

///|
extern "c" fn ffi_signal_fd() -> Int32 = "hio_posix_signal_fd"

///|
#borrow(path)
extern "c" fn ffi_uds_bind(path : Bytes, path_len : Int32) -> Int32 = "hio_posix_uds_bind"

///|
extern "c" fn ffi_uds_accept_send_fd(
  uds_fd : Int32,
  listen_fd : Int32,
) -> Int32 = "hio_posix_uds_accept_send_fd"

///|
extern "c" fn ffi_uds_poll_ack(conn_fd : Int32) -> Int32 = "hio_posix_uds_poll_ack"

///|
#borrow(path)
extern "c" fn ffi_uds_connect(path : Bytes, path_len : Int32) -> Int32 = "hio_posix_uds_connect"

///|
extern "c" fn ffi_uds_poll_recv_fd(conn_fd : Int32) -> Int32 = "hio_posix_uds_poll_recv_fd"

///|
extern "c" fn ffi_uds_send_ack(conn_fd : Int32) -> Int32 = "hio_posix_uds_send_ack"

///|
#borrow(path)
extern "c" fn ffi_unlink_path(path : Bytes, path_len : Int32) -> Int32 = "hio_posix_unlink_path"

///|
extern "c" fn ffi_fd_close(fd : Int32) -> Int32 = "hio_posix_fd_close"

///|
#borrow(state)
extern "c" fn ffi_sd_notify(state : Bytes, state_len : Int32) -> Int32 = "hio_posix_sd_notify"

///|
extern "c" fn ffi_fork() -> Int32 = "hio_posix_fork"

///|
extern "c" fn ffi_waitpid(pid : Int32) -> Int32 = "hio_posix_waitpid"

///|
extern "c" fn ffi_kill_pid(pid : Int32, sig : Int32) -> Int32 = "hio_posix_kill_pid"

///|
extern "c" fn ffi_exit_process(code : Int32) -> Unit = "hio_posix_exit_process"

///|
#borrow(host, err_out)
extern "c" fn ffi_tcp_listen(
  host : Bytes,
  host_len : Int32,
  port : Int32,
  reuse_addr : Int32,
  reuse_port : Int32,
  nodelay : Int32,
  snd_buf : Int32,
  rcv_buf : Int32,
  v6_only : Int32,
  defer_accept : Int32,
  err_out : FixedArray[Int32],
) -> Int32 = "hio_posix_tcp_listen"

///|
extern "c" fn ffi_tcp_local_port(fd : Int32) -> Int32 = "hio_posix_tcp_local_port"

///|
extern "c" fn ffi_errno_kind(err : Int32) -> Int32 = "hio_posix_errno_kind"

///|
extern "c" fn ffi_strerror(err : Int32) -> Bytes = "hio_posix_strerror"

///|
pub fn init_signals() -> Unit {
  let _ = ffi_signal_init()
}

///|
pub fn poll_signal_code() -> Int32 {
  ffi_signal_poll()
}

///|
pub fn signal_read_fd() -> Int32 {
  ffi_signal_fd()
}

///|
pub fn uds_bind(path : String) -> Int32 {
  let pb = @utf8.encode(path)
  ffi_uds_bind(pb, pb.length())
}

///|
pub fn uds_accept_send_fd(uds_fd : Int32, listen_fd : Int32) -> Int32 {
  ffi_uds_accept_send_fd(uds_fd, listen_fd)
}

///|
pub fn uds_poll_ack(conn_fd : Int32) -> Int32 {
  ffi_uds_poll_ack(conn_fd)
}

///|
pub fn uds_connect(path : String) -> Int32 {
  let pb = @utf8.encode(path)
  ffi_uds_connect(pb, pb.length())
}

///|
pub fn uds_poll_recv_fd(conn_fd : Int32) -> Int32 {
  ffi_uds_poll_recv_fd(conn_fd)
}

///|
pub fn uds_send_ack(conn_fd : Int32) -> Int32 {
  ffi_uds_send_ack(conn_fd)
}

///|
pub fn unlink_path(path : String) -> Int32 {
  let pb = @utf8.encode(path)
  ffi_unlink_path(pb, pb.length())
}

///|
pub fn fd_close(fd : Int32) -> Int32 {
  ffi_fd_close(fd)
}

///|
pub fn sd_notify(state : String) -> Unit {
  let sb = @utf8.encode(state)
  let _ = ffi_sd_notify(sb, sb.length())
}

///|
pub fn fork_process() -> Int32 {
  ffi_fork()
}

///|
pub fn wait_pid(pid : Int32) -> Int32 {
  ffi_waitpid(pid)
}

///|
pub fn kill_pid(pid : Int32, sig : Int32) -> Int32 {
  ffi_kill_pid(pid, sig)
}

///|
pub fn exit_process(code : Int32) -> Unit {
  ffi_exit_process(code)
}

///|
pub fn errno_to_kind(code : Int32) -> @trait.ErrorKind {
  match ffi_errno_kind(code) {
    0 => TimedOut
    1 => Interrupted
    2 => WouldBlock
    3 => NotFound
    4 => PermissionDenied
    5 => ConnectionRefused
    6 => ConnectionReset
    7 => ConnectionAborted
    8 => BrokenPipe
    9 => AddrInUse
    10 => AddrNotAvailable
    11 => InvalidInput
    12 => Unsupported
    13 => UnexpectedEof
    _ => Other
  }
}

///|
pub fn error_detail(code : Int32) -> String {
  let msg_bytes = ffi_strerror(code)
  if msg_bytes.is_empty() {
    "errno=\{code}"
  } else {
    @utf8.decode_lossy(msg_bytes)
  }
}

///|
pub fn io_error_from_errno(code : Int32, ctx : String) -> @trait.IoError {
  @trait.IoError(
    kind=errno_to_kind(code),
    code~,
    msg="\{ctx}: \{error_detail(code)}",
  )
}

///|
pub fn net_error_from_errno(code : Int32, ctx : String) -> @trait.NetError {
  @trait.NetError::IoError("\{ctx}: \{error_detail(code)}")
}

///|
pub fn tcp_listen_raw(
  host : String,
  port : Int32,
  cfg : @trait.SockCfg,
) -> Int32 raise @trait.IoError {
  let hb = @utf8.encode(host)
  let err_out = FixedArray::make(1, 0)
  let fd = ffi_tcp_listen(
    hb,
    hb.length(),
    port,
    if cfg.reuse_addr {
      1
    } else {
      0
    },
    if cfg.reuse_port {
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
    cfg.tcp_defer_accept.unwrap_or(-1),
    err_out,
  )
  if fd < 0 {
    raise io_error_from_errno(err_out[0], "tcp listen \{host}:\{port}")
  }
  fd
}

///|
pub fn tcp_local_port_raw(fd : Int32) -> Int32 {
  ffi_tcp_local_port(fd)
}
