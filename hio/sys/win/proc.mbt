///|
/// Windows console signal handling and multi-process worker spawning (`CreateProcessW` + `WSADuplicateSocketW`).

///|
pub fn init_signals() -> Unit {
  let _ = ffi_signal_init()
}

///|
pub fn poll_signal_code() -> Int32 {
  ffi_signal_poll()
}

///|
pub fn spawn_worker_process(
  worker_idx : Int32,
  cpu_id : Int32,
  listen_sock : Int64,
) -> (Int64, Int32) {
  let pid_out = FixedArray::make(1, -1)
  let handle = ffi_spawn_worker(worker_idx, cpu_id, listen_sock, pid_out)
  (handle, pid_out[0])
}

///|
pub fn wait_process(proc_handle : Int64) -> Int32 {
  ffi_wait_process(proc_handle)
}

///|
pub fn worker_index() -> Int32 {
  ffi_worker_index()
}

///|
pub fn worker_cpu() -> Int32 {
  ffi_worker_cpu()
}

///|
pub fn worker_inherit_listen_sock() -> Int64 {
  ffi_worker_inherit_listen_sock()
}

///|
pub fn exit_process(code : Int32) -> Unit {
  ffi_exit_process(code)
}

///|
pub fn sock_close(sock : Int64) -> Int32 {
  ffi_sock_close(sock)
}
