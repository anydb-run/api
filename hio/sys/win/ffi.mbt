///|
#external
priv type RawWinDrv

///|
priv type MbWinWake

///|
extern "c" fn ffi_is_host() -> Int32 = "hio_win_is_host"

///|
pub fn is_host() -> Bool {
  ffi_is_host() != 0
}

///|
extern "c" fn ffi_arch_name() -> Bytes = "hio_win_arch_name"

///|
extern "c" fn ffi_os_version() -> Bytes = "hio_win_os_version"

///|
extern "c" fn ffi_cpu_count() -> Int32 = "hio_win_cpu_count"

///|
extern "c" fn ffi_probe_topo_count() -> Int32 = "hio_win_probe_topo_count"

///|
#borrow(ids, kinds, numas, smts)
extern "c" fn ffi_probe_topo_fill(
  ids : FixedArray[Int32],
  kinds : FixedArray[Int32],
  numas : FixedArray[Int32],
  smts : FixedArray[Int32],
  cap : Int32,
) -> Int32 = "hio_win_probe_topo_fill"

///|
extern "c" fn ffi_pin_current(cpu_id : Int32) -> Int32 = "hio_win_pin_current"

///|
extern "c" fn ffi_pin_verify(cpu_id : Int32) -> Int32 = "hio_win_pin_verify"

///|
#borrow(err_out)
extern "c" fn ffi_driver_new(err_out : FixedArray[Int32]) -> RawWinDrv = "hio_win_driver_new"

///|
extern "c" fn ffi_driver_is_null(drv : RawWinDrv) -> Int32 = "hio_win_driver_is_null"

///|
extern "c" fn ffi_driver_in_flight(drv : RawWinDrv) -> Int32 = "hio_win_driver_in_flight"

///|
extern "c" fn ffi_driver_leaked_slots(drv : RawWinDrv) -> Int32 = "hio_win_driver_leaked_slots"

///|
extern "c" fn ffi_wake_get(drv : RawWinDrv) -> MbWinWake = "hio_win_wake_get"

///|
#borrow(w)
extern "c" fn ffi_wake_trigger(w : MbWinWake) -> Unit = "hio_win_wake_trigger"

///|
#borrow(w)
extern "c" fn ffi_wake_spawn_test_thread(
  w : MbWinWake,
  delay_ms : Int32,
) -> Int32 = "hio_win_wake_spawn_test_thread"

///|
#borrow(err_out)
extern "c" fn ffi_driver_wait(
  drv : RawWinDrv,
  timeout_ms : Int32,
  err_out : FixedArray[Int32],
) -> Int32 = "hio_win_driver_wait"

///|
#borrow(ids_out, res_out, err_out)
extern "c" fn ffi_driver_reap_batch(
  drv : RawWinDrv,
  offset : Int32,
  ids_out : FixedArray[Int64],
  res_out : FixedArray[Int32],
  err_out : FixedArray[Int32],
  max_n : Int32,
) -> Int32 = "hio_win_driver_reap_batch"

///|
extern "c" fn ffi_driver_reap_unconsume(drv : RawWinDrv, idx : Int32) -> Unit = "hio_win_driver_reap_unconsume"

///|
extern "c" fn ffi_driver_reap_socket(drv : RawWinDrv, idx : Int32) -> Int64 = "hio_win_driver_reap_socket"

///|
extern "c" fn ffi_driver_reap_peer(drv : RawWinDrv, idx : Int32) -> Bytes = "hio_win_driver_reap_peer"

///|
extern "c" fn ffi_driver_reap_bytes(drv : RawWinDrv, idx : Int32) -> Bytes = "hio_win_driver_reap_bytes"

///|
extern "c" fn ffi_driver_reap_release(drv : RawWinDrv) -> Unit = "hio_win_driver_reap_release"

///|
extern "c" fn ffi_associate_listen_sock(drv : RawWinDrv, sock : Int64) -> Unit = "hio_win_associate_listen_sock"

///|
extern "c" fn ffi_associate_client_sock(drv : RawWinDrv, sock : Int64) -> Int32 = "hio_win_associate_client_sock"

///|
extern "c" fn ffi_driver_take_imm_bytes(drv : RawWinDrv, n : Int32) -> Bytes = "hio_win_driver_take_imm_bytes"

///|
#borrow(head, body, tail)
extern "c" fn ffi_try_send_parts(
  sock : Int64,
  head : Bytes,
  ho : Int32,
  hn : Int32,
  body : Bytes,
  bo : Int32,
  bn : Int32,
  tail : Bytes,
  to : Int32,
  tn : Int32,
) -> Int32 = "hio_win_try_send_parts"

///|
extern "c" fn ffi_driver_reclaim(drv : RawWinDrv) -> Unit = "hio_win_driver_reclaim"

///|
extern "c" fn ffi_driver_close(drv : RawWinDrv) -> Unit = "hio_win_driver_close"

///|
extern "c" fn ffi_op_cancel(drv : RawWinDrv, op_id : Int64) -> Int32 = "hio_win_op_cancel"

///|
#borrow(err_out)
extern "c" fn ffi_op_accept(
  drv : RawWinDrv,
  listen_sock : Int64,
  family : Int32,
  err_out : FixedArray[Int32],
) -> Int64 = "hio_win_op_accept"

///|
#borrow(host, sock_out, err_out)
extern "c" fn ffi_op_connect(
  drv : RawWinDrv,
  host : Bytes,
  host_len : Int32,
  port : Int32,
  sock_out : FixedArray[Int64],
  err_out : FixedArray[Int32],
) -> Int64 = "hio_win_op_connect"

///|
#borrow(status_out, err_out)
extern "c" fn ffi_op_recv(
  drv : RawWinDrv,
  sock : Int64,
  cap : Int32,
  skip_ok : Int32,
  status_out : FixedArray[Int32],
  err_out : FixedArray[Int32],
) -> Int64 = "hio_win_op_recv"

///|
#borrow(data, status_out, err_out)
extern "c" fn ffi_op_send(
  drv : RawWinDrv,
  sock : Int64,
  data : Bytes,
  off : Int32,
  len : Int32,
  skip_ok : Int32,
  status_out : FixedArray[Int32],
  err_out : FixedArray[Int32],
) -> Int64 = "hio_win_op_send"

///|
#borrow(host, family_out, err_out)
extern "c" fn ffi_tcp_listen(
  host : Bytes,
  host_len : Int32,
  port : Int32,
  reuse_addr : Int32,
  nodelay : Int32,
  snd_buf : Int32,
  rcv_buf : Int32,
  v6_only : Int32,
  family_out : FixedArray[Int32],
  err_out : FixedArray[Int32],
) -> Int64 = "hio_win_tcp_listen"

///|
extern "c" fn ffi_tcp_local_port(sock : Int64) -> Int32 = "hio_win_tcp_local_port"

///|
extern "c" fn ffi_sock_family(sock : Int64) -> Int32 = "hio_win_sock_family"

///|
extern "c" fn ffi_sock_close(sock : Int64) -> Int32 = "hio_win_sock_close"

///|
extern "c" fn ffi_signal_init() -> Int32 = "hio_win_signal_init"

///|
extern "c" fn ffi_signal_poll() -> Int32 = "hio_win_signal_poll"

///|
#borrow(pid_out)
extern "c" fn ffi_spawn_worker(
  worker_idx : Int32,
  cpu_id : Int32,
  listen_sock : Int64,
  pid_out : FixedArray[Int32],
) -> Int64 = "hio_win_spawn_worker"

///|
extern "c" fn ffi_wait_process(handle : Int64) -> Int32 = "hio_win_wait_process"

///|
extern "c" fn ffi_worker_index() -> Int32 = "hio_win_worker_index"

///|
extern "c" fn ffi_worker_cpu() -> Int32 = "hio_win_worker_cpu"

///|
extern "c" fn ffi_worker_inherit_listen_sock() -> Int64 = "hio_win_worker_inherit_listen_sock"

///|
extern "c" fn ffi_exit_process(code : Int32) -> Unit = "hio_win_exit_process"

///|
extern "c" fn ffi_errno_kind(err : Int32) -> Int32 = "hio_win_errno_kind"

///|
extern "c" fn ffi_strerror(err : Int32) -> Bytes = "hio_win_strerror"

///|
fn wsa_to_kind(code : Int32) -> @trait.ErrorKind {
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
fn io_error_from_wsa(code : Int32, ctx : String) -> @trait.IoError {
  let msg_bytes = ffi_strerror(code)
  let detail = if msg_bytes.is_empty() {
    "err=\{code}"
  } else {
    @utf8.decode_lossy(msg_bytes)
  }
  @trait.IoError(kind=wsa_to_kind(code), code~, msg="\{ctx}: \{detail}")
}

///|
fn net_error_from_wsa(code : Int32, ctx : String) -> @trait.NetError {
  let msg_bytes = ffi_strerror(code)
  let detail = if msg_bytes.is_empty() {
    "err=\{code}"
  } else {
    @utf8.decode_lossy(msg_bytes)
  }
  @trait.NetError::IoError("\{ctx}: \{detail}")
}
