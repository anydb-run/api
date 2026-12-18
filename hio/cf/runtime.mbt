///|
/// Pure non-JSPI Cloudflare Workers (`wasm-gc`) HTTP & runtime glue.
/// Registers `@crypto` random and `@exec` timer callbacks once per isolate
/// and exposes HTTP streaming & env helpers for `hio/http/cf`.
/// TCP socket support (`cloudflare:sockets`) lives separately in `anydb/api/hio/cf/socket`.

///|
fn host_now_ms() -> Double = "env" "now_ms"

///|
fn host_mono_now_ms() -> Double = "env" "mono_now_ms"

///|
fn host_mono_now_us() -> Double = "env" "mono_now_us"

///|
fn host_log_write(level : Int32, line : String) -> Unit = "env" "log_write"

///|
fn host_timer_set(id : Int32, ms : Int32) -> Unit = "env" "timer_set"

///|
fn host_timer_cancel(id : Int32) -> Unit = "env" "timer_cancel"

///|
fn host_random_bytes(len : Int32) -> String = "env" "random_bytes"

///|
fn host_task_resolve(req_id : Int32, result : String) -> Unit = "env" "task_resolve"

///|
fn host_task_reject(req_id : Int32, err : String) -> Unit = "env" "task_reject"

///|
fn host_http_head(
  req_id : Int32,
  status : Int32,
  headers_wire : String,
) -> Unit = "env" "http_head"

///|
fn host_http_chunk(req_id : Int32, data : String) -> Unit = "env" "http_chunk"

///|
fn host_http_end(req_id : Int32) -> Unit = "env" "http_end"

///|
fn host_http_full(
  req_id : Int32,
  status : Int32,
  headers_wire : String,
  data : String,
) -> Unit = "env" "http_full"

///|
fn host_http_err(req_id : Int32, msg : String) -> Unit = "env" "http_err"

///|
fn host_env_has(req_id : Int32, key : String) -> Int32 = "env" "env_has"

///|
fn host_env_get(req_id : Int32, key : String) -> String = "env" "env_get"

///|
priv struct InitFlag {
  mut done : Bool
}

///|
let initialized : InitFlag = { done: false, }

///|
/// Ensure `@crypto` random and `@exec` timer host hooks are initialized.
pub fn init_cf_runtime() -> Unit {
  if initialized.done {
    return
  }
  initialized.done = true
  @crypto.set_random_hook(len => {
    @buf.string_latin1_to_bytes(host_random_bytes(len))
  })
  @time.register_host(
    mono_ms=() => host_mono_now_ms().to_int64(),
    mono_us=() => host_mono_now_us().to_int64(),
    wall_ms=() => host_now_ms().to_int64(),
  )
  @exec.register_timer_host(
    set_timer=host_timer_set,
    cancel_timer=host_timer_cancel,
  )
  @log.set_sink((lv, line) => host_log_write(lv.to_int(), line))
  @log.set_clock(@time.recent_wall_ms)
}

///|
/// Decode a single-byte Latin-1 JS string into raw bytes.
pub fn latin1_to_bytes(text : StringView) -> Bytes {
  @buf.string_latin1_to_bytes(text)
}

///|
/// Encode raw bytes as a single-byte Latin-1 JS string.
pub fn bytes_to_latin1(data : BytesView) -> String {
  @buf.bytes_latin1_to_string(data)
}

///|
/// Spawn a Worker async task returning a `String` payload resolved/rejected back to JS.
pub fn run_worker_task(req_id : Int32, f : async () -> String) -> Unit {
  init_cf_runtime()
  let mut out = ""
  @exec.spawn_root(
    () => out = f(),
    on_ok=() => host_task_resolve(req_id, out),
    on_err=err => host_task_reject(req_id, err.to_string()),
  )
}

///|
/// Send HTTP response status and encoded headers wire (`k\0v\n...`) to the JS host.
pub fn http_send_head(
  req_id : Int32,
  status : Int32,
  headers_wire : String,
) -> Unit {
  host_http_head(req_id, status, headers_wire)
}

///|
/// Enqueue a response body byte chunk onto the JS `ReadableStream`.
pub fn http_send_chunk(req_id : Int32, chunk : BytesView) -> Unit {
  host_http_chunk(req_id, @buf.bytes_latin1_to_string(chunk))
}

///|
/// Send a complete non-streaming HTTP response (status, headers, body) in one FFI call.
pub fn http_send_full(
  req_id : Int32,
  status : Int32,
  headers_wire : String,
  body : BytesView,
) -> Unit {
  let body_str = if body.length() == 0 {
    ""
  } else {
    @buf.bytes_latin1_to_string(body)
  }
  host_http_full(req_id, status, headers_wire, body_str)
}

///|
/// Close the JS `ReadableStream` cleanly.
pub fn http_end(req_id : Int32) -> Unit {
  host_http_end(req_id)
}

///|
/// Abort or error the HTTP response in the JS host.
pub fn http_err(req_id : Int32, msg : String) -> Unit {
  host_http_err(req_id, msg)
}

///|
/// Read an environment binding string from the Cloudflare Worker request context.
pub fn env_get(req_id : Int32, key : String) -> String? {
  if host_env_has(req_id, key) == 0 {
    None
  } else {
    Some(host_env_get(req_id, key))
  }
}

///|
/// Host-to-Wasm event kind tags passed through `on_event`.
pub const EV_TIMER : Int32 = 0

///|
pub const EV_HTTP_ABORT : Int32 = 1

///|
pub const EV_SOCK_CONNECT_OK : Int32 = 2

///|
pub const EV_SOCK_CONNECT_ERR : Int32 = 3

///|
pub const EV_SOCK_READ_OK : Int32 = 4

///|
pub const EV_SOCK_READ_ERR : Int32 = 5

///|
pub const EV_SOCK_UNIT_OK : Int32 = 6

///|
pub const EV_SOCK_UNIT_ERR : Int32 = 7

///|
priv struct CfHooks {
  mut http_abort : (Int32) -> Unit
  mut sock_event : (Int32, Int32, Int32, String) -> Unit
}

///|
let cf_hooks : CfHooks = {
  http_abort: _ => (),
  sock_event: (_, _, _, _) => (),
}

///|
/// Register the HTTP request abort callback (called automatically by `hio/http/cf`).
pub fn register_http_abort_hook(f : (Int32) -> Unit) -> Unit {
  cf_hooks.http_abort = f
}

///|
/// Register the optional socket event callback (called automatically by `hio/cf/socket`).
/// Unused when `hio/cf/socket` is not linked, letting `wasm-opt --closed-world` drop socket code.
pub fn register_socket_event_hook(
  f : (Int32, Int32, Int32, String) -> Unit,
) -> Unit {
  cf_hooks.sock_event = f
}

///|
/// Dispatch a timer completion callback into `@exec`.
pub fn on_timer(id : Int32) -> Unit {
  @exec.on_timer_fired(id)
}

///|
/// Dispatch an HTTP request abort callback into the registered `hio/http/cf` hook.
pub fn on_http_abort(id : Int32) -> Unit {
  (cf_hooks.http_abort)(id)
}

///|
/// Dispatch a host callback event (`EV_TIMER`, `EV_HTTP_ABORT`, or `EV_SOCK_*`) into the active subsystem.
pub fn on_event(kind : Int32, id : Int32, iv : Int32, sv : String) -> Unit {
  match kind {
    EV_TIMER => on_timer(id)
    EV_HTTP_ABORT => on_http_abort(id)
    _ => (cf_hooks.sock_event)(kind, id, iv, sv)
  }
}
