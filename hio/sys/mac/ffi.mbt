///|
#external
priv type RawMacDrv

///|
priv type MbMacWake

///|
extern "c" fn ffi_is_host() -> Int32 = "hio_mac_is_host"

///|
pub fn is_host() -> Bool {
  ffi_is_host() != 0
}

///|
extern "c" fn ffi_arch_name() -> Bytes = "hio_mac_arch_name"

///|
extern "c" fn ffi_os_version() -> Bytes = "hio_mac_os_version"

///|
extern "c" fn ffi_cpu_count() -> Int32 = "hio_mac_cpu_count"

///|
extern "c" fn ffi_probe_topo_count() -> Int32 = "hio_mac_probe_topo_count"

///|
#borrow(ids, kinds, numas, smts)
extern "c" fn ffi_probe_topo_fill(
  ids : FixedArray[Int32],
  kinds : FixedArray[Int32],
  numas : FixedArray[Int32],
  smts : FixedArray[Int32],
  cap : Int32,
) -> Int32 = "hio_mac_probe_topo_fill"

///|
extern "c" fn ffi_pin_current(cpu_id : Int32, kind : Int32) -> Int32 = "hio_mac_pin_current"

///|
extern "c" fn ffi_pin_verify(cpu_id : Int32) -> Int32 = "hio_mac_pin_verify"

///|
#borrow(err_out)
extern "c" fn ffi_driver_new(err_out : FixedArray[Int32]) -> RawMacDrv = "hio_mac_driver_new"

///|
extern "c" fn ffi_driver_is_null(drv : RawMacDrv) -> Int32 = "hio_mac_driver_is_null"

///|
extern "c" fn ffi_driver_in_flight(drv : RawMacDrv) -> Int32 = "hio_mac_driver_in_flight"

///|
extern "c" fn ffi_wake_get(drv : RawMacDrv) -> MbMacWake = "hio_mac_wake_get"

///|
#borrow(w)
extern "c" fn ffi_wake_trigger(w : MbMacWake) -> Unit = "hio_mac_wake_trigger"

///|
#borrow(w)
extern "c" fn ffi_wake_spawn_test_thread(
  w : MbMacWake,
  delay_ms : Int32,
) -> Int32 = "hio_mac_wake_spawn_test_thread"

///|
#borrow(err_out)
extern "c" fn ffi_driver_wait(
  drv : RawMacDrv,
  timeout_ms : Int32,
  err_out : FixedArray[Int32],
) -> Int32 = "hio_mac_driver_wait"

///|
#borrow(ids_out, res_out)
extern "c" fn ffi_driver_reap_batch(
  drv : RawMacDrv,
  offset : Int32,
  ids_out : FixedArray[Int64],
  res_out : FixedArray[Int32],
  max_n : Int32,
) -> Int32 = "hio_mac_driver_reap_batch"

///|
extern "c" fn ffi_driver_reap_unconsume(drv : RawMacDrv, idx : Int32) -> Unit = "hio_mac_driver_reap_unconsume"

///|
extern "c" fn ffi_driver_reap_peer(drv : RawMacDrv, idx : Int32) -> Bytes = "hio_mac_driver_reap_peer"

///|
extern "c" fn ffi_driver_reap_bytes(drv : RawMacDrv, idx : Int32) -> Bytes = "hio_mac_driver_reap_bytes"

///|
extern "c" fn ffi_driver_reap_release(drv : RawMacDrv) -> Unit = "hio_mac_driver_reap_release"

///|
extern "c" fn ffi_driver_reclaim(drv : RawMacDrv) -> Unit = "hio_mac_driver_reclaim"

///|
extern "c" fn ffi_driver_close(drv : RawMacDrv) -> Unit = "hio_mac_driver_close"

///|
extern "c" fn ffi_op_cancel(drv : RawMacDrv, op_id : Int64) -> Int32 = "hio_mac_op_cancel"

///|
#borrow(err_out)
extern "c" fn ffi_op_poll_fd(
  drv : RawMacDrv,
  fd : Int32,
  events : Int32,
  err_out : FixedArray[Int32],
) -> Int64 = "hio_mac_op_poll_fd"

///|
#borrow(err_out)
extern "c" fn ffi_op_accept(
  drv : RawMacDrv,
  listen_fd : Int32,
  err_out : FixedArray[Int32],
) -> Int64 = "hio_mac_op_accept"

///|
#borrow(host, fd_out, err_out)
extern "c" fn ffi_op_connect(
  drv : RawMacDrv,
  host : Bytes,
  host_len : Int32,
  port : Int32,
  fd_out : FixedArray[Int32],
  err_out : FixedArray[Int32],
) -> Int64 = "hio_mac_op_connect"

///|
#borrow(err_out)
extern "c" fn ffi_try_recv(
  drv : RawMacDrv,
  fd : Int32,
  cap : Int32,
  err_out : FixedArray[Int32],
) -> Int32 = "hio_mac_try_recv"

///|
extern "c" fn ffi_driver_take_imm_bytes(drv : RawMacDrv, n : Int32) -> Bytes = "hio_mac_driver_take_imm_bytes"

///|
#borrow(err_out)
extern "c" fn ffi_op_recv(
  drv : RawMacDrv,
  fd : Int32,
  cap : Int32,
  err_out : FixedArray[Int32],
) -> Int64 = "hio_mac_op_recv"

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
