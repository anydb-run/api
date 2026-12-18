///|
#external
priv type RawLinuxDrv

///|
priv type MbLinuxWake

///|
extern "c" fn ffi_is_host() -> Int32 = "hio_linux_is_host"

///|
pub fn is_host() -> Bool {
  ffi_is_host() != 0
}

///|
extern "c" fn ffi_arch_name() -> Bytes = "hio_linux_arch_name"

///|
extern "c" fn ffi_os_version() -> Bytes = "hio_linux_os_version"

///|
extern "c" fn ffi_cpu_count() -> Int32 = "hio_linux_cpu_count"

///|
extern "c" fn ffi_probe_topo_count() -> Int32 = "hio_linux_probe_topo_count"

///|
#borrow(ids, kinds, numas, smts)
extern "c" fn ffi_probe_topo_fill(
  ids : FixedArray[Int32],
  kinds : FixedArray[Int32],
  numas : FixedArray[Int32],
  smts : FixedArray[Int32],
  cap : Int32,
) -> Int32 = "hio_linux_probe_topo_fill"

///|
extern "c" fn ffi_pin_current(cpu_id : Int32, numa_id : Int32) -> Int32 = "hio_linux_pin_current"

///|
extern "c" fn ffi_pin_verify(cpu_id : Int32) -> Int32 = "hio_linux_pin_verify"

///|
#borrow(err_out)
extern "c" fn ffi_driver_new(
  backend_pref : Int32,
  sq_cap : Int32,
  cq_mult : Int32,
  fixed_fd_cap : Int32,
  submit_all : Int32,
  setup_tier : Int32,
  poll_mode : Int32,
  poll_arg : Int32,
  err_out : FixedArray[Int32],
) -> RawLinuxDrv = "hio_linux_driver_new"

///|
extern "c" fn ffi_driver_is_null(drv : RawLinuxDrv) -> Int32 = "hio_linux_driver_is_null"

///|
extern "c" fn ffi_driver_reactor_kind(drv : RawLinuxDrv) -> Int32 = "hio_linux_driver_reactor_kind"

///|
extern "c" fn ffi_driver_setup_tier(drv : RawLinuxDrv) -> Int32 = "hio_linux_driver_setup_tier"

///|
extern "c" fn ffi_driver_sqpoll_active(drv : RawLinuxDrv) -> Int32 = "hio_linux_driver_sqpoll_active"

///|
extern "c" fn ffi_driver_in_flight(drv : RawLinuxDrv) -> Int32 = "hio_linux_driver_in_flight"

///|
extern "c" fn ffi_driver_leaked_slots(drv : RawLinuxDrv) -> Int32 = "hio_linux_driver_leaked_slots"

///|
extern "c" fn ffi_driver_caps(drv : RawLinuxDrv) -> Int32 = "hio_linux_driver_caps"

///|
extern "c" fn ffi_register_fd(drv : RawLinuxDrv, fd : Int32) -> Int32 = "hio_linux_register_fd"

///|
extern "c" fn ffi_unregister_fd(drv : RawLinuxDrv, fd : Int32) -> Unit = "hio_linux_unregister_fd"

///|
extern "c" fn ffi_listener_close(drv : RawLinuxDrv, listen_fd : Int32) -> Unit = "hio_linux_listener_close"

///|
extern "c" fn ffi_wake_get(drv : RawLinuxDrv) -> MbLinuxWake = "hio_linux_wake_get"

///|
#borrow(w)
extern "c" fn ffi_wake_trigger(w : MbLinuxWake) -> Unit = "hio_linux_wake_trigger"

///|
#borrow(w)
extern "c" fn ffi_wake_spawn_test_thread(
  w : MbLinuxWake,
  delay_ms : Int32,
) -> Int32 = "hio_linux_wake_spawn_test_thread"

///|
#borrow(err_out)
extern "c" fn ffi_driver_flush(
  drv : RawLinuxDrv,
  err_out : FixedArray[Int32],
) -> Int32 = "hio_linux_driver_flush"

///|
#borrow(err_out)
extern "c" fn ffi_driver_wait(
  drv : RawLinuxDrv,
  timeout_ms : Int32,
  err_out : FixedArray[Int32],
) -> Int32 = "hio_linux_driver_wait"

///|
#borrow(ids_out, res_out)
extern "c" fn ffi_driver_reap_batch(
  drv : RawLinuxDrv,
  offset : Int32,
  ids_out : FixedArray[Int64],
  res_out : FixedArray[Int32],
  max_n : Int32,
) -> Int32 = "hio_linux_driver_reap_batch"

///|
extern "c" fn ffi_driver_reap_unconsume(drv : RawLinuxDrv, idx : Int32) -> Unit = "hio_linux_driver_reap_unconsume"

///|
extern "c" fn ffi_driver_reap_peer(drv : RawLinuxDrv, idx : Int32) -> Bytes = "hio_linux_driver_reap_peer"

///|
extern "c" fn ffi_driver_reap_bytes(drv : RawLinuxDrv, idx : Int32) -> Bytes = "hio_linux_driver_reap_bytes"

///|
extern "c" fn ffi_driver_reap_release(drv : RawLinuxDrv) -> Unit = "hio_linux_driver_reap_release"

///|
extern "c" fn ffi_driver_reclaim(drv : RawLinuxDrv) -> Unit = "hio_linux_driver_reclaim"

///|
extern "c" fn ffi_driver_close(drv : RawLinuxDrv) -> Unit = "hio_linux_driver_close"

///|
extern "c" fn ffi_op_cancel(drv : RawLinuxDrv, op_id : Int64) -> Int32 = "hio_linux_op_cancel"

///|
#borrow(err_out)
extern "c" fn ffi_op_poll_fd(
  drv : RawLinuxDrv,
  fd : Int32,
  events : Int32,
  err_out : FixedArray[Int32],
) -> Int64 = "hio_linux_op_poll_fd"

///|
#borrow(err_out)
extern "c" fn ffi_op_accept(
  drv : RawLinuxDrv,
  listen_fd : Int32,
  err_out : FixedArray[Int32],
) -> Int64 = "hio_linux_op_accept"

///|
#borrow(host, fd_out, err_out)
extern "c" fn ffi_op_connect(
  drv : RawLinuxDrv,
  host : Bytes,
  host_len : Int32,
  port : Int32,
  fd_out : FixedArray[Int32],
  err_out : FixedArray[Int32],
) -> Int64 = "hio_linux_op_connect"

///|
#borrow(err_out)
extern "c" fn ffi_try_recv(
  drv : RawLinuxDrv,
  fd : Int32,
  cap : Int32,
  err_out : FixedArray[Int32],
) -> Int32 = "hio_linux_try_recv"

///|
extern "c" fn ffi_driver_take_imm_bytes(drv : RawLinuxDrv, n : Int32) -> Bytes = "hio_linux_driver_take_imm_bytes"

///|
#borrow(err_out)
extern "c" fn ffi_op_recv(
  drv : RawLinuxDrv,
  fd : Int32,
  cap : Int32,
  err_out : FixedArray[Int32],
) -> Int64 = "hio_linux_op_recv"

///|
extern "c" fn ffi_ktls_probe() -> Int32 = "hio_linux_ktls_probe"

///|
fn ffi_fd_close(fd : Int32) -> Int32 {
  @posix.fd_close(fd)
}

///|
fn errno_to_kind(code : Int32) -> @trait.ErrorKind {
  @posix.errno_to_kind(code)
}

///|
fn io_error_from_errno(code : Int32, ctx : String) -> @trait.IoError {
  @posix.io_error_from_errno(code, ctx)
}

///|
fn net_error_from_errno(code : Int32, ctx : String) -> @trait.NetError {
  @posix.net_error_from_errno(code, ctx)
}
