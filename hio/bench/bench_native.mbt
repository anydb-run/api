///|
/// Native OS, TCP, multi-process HTTP server, and TLS/kTLS benchmark scenarios.

///|
extern "c" fn ffi_getpid() -> Int32 = "hio_bench_getpid"

///|
#borrow(path)
extern "c" fn ffi_file_exists(path : Bytes, path_len : Int32) -> Int32 = "hio_bench_file_exists"

///|
#borrow(path, data)
extern "c" fn ffi_write_file(
  path : Bytes,
  path_len : Int32,
  data : Bytes,
  data_len : Int32,
) -> Int32 = "hio_bench_write_file"

///|
#borrow(path)
extern "c" fn ffi_read_file(path : Bytes, path_len : Int32) -> Bytes = "hio_bench_read_file"

///|
#borrow(path)
extern "c" fn ffi_remove_file(path : Bytes, path_len : Int32) -> Int32 = "hio_bench_remove_file"

///|
#borrow(msg)
extern "c" fn ffi_eprintln(msg : Bytes, msg_len : Int32) -> Unit = "hio_bench_eprintln"

///|
pub fn eprintln_str(s : String) -> Unit {
  let b = @utf8.encode(s)
  ffi_eprintln(b, b.length())
}

///|
fn bench_temp_dir() -> String {
  match @env.get_env_var("TMPDIR") {
    Some(d) if d != "" => d
    _ =>
      match @env.get_env_var("TEMP") {
        Some(d) if d != "" => d
        _ =>
          if @sys.default_platform().desc().os_name == "windows" {
            "_build"
          } else {
            "/tmp"
          }
      }
  }
}

///|
fn temp_path(name : String) -> String {
  let dir = bench_temp_dir()
  if dir.has_suffix("/") || dir.has_suffix("\\") {
    "\{dir}\{name}"
  } else {
    "\{dir}/\{name}"
  }
}

///|
fn write_text_file(path : String, content : String) -> Bool {
  let pb = @utf8.encode(path)
  let db = @utf8.encode(content)
  ffi_write_file(pb, pb.length(), db, db.length()) == 0
}

///|
fn read_text_file(path : String) -> String {
  let pb = @utf8.encode(path)
  let bytes = ffi_read_file(pb, pb.length())
  if bytes.is_empty() {
    ""
  } else {
    @utf8.decode_lossy(bytes)
  }
}

///|
fn remove_file(path : String) -> Unit {
  let pb = @utf8.encode(path)
  ignore(ffi_remove_file(pb, pb.length()))
}

///|
pub fn apply_backend_env(pref : BackendPref) -> Unit {
  match pref {
    Auto => @env.unset_env_var("HIO_LINUX_BACKEND")
    Uring => @env.set_env_var("HIO_LINUX_BACKEND", "uring")
    Epoll => @env.set_env_var("HIO_LINUX_BACKEND", "epoll")
  }
}

///|
priv struct UnpinnedTopology {
  inner : &@trait.Topology
}

///|
impl @trait.Topology for UnpinnedTopology with fn allowed_cpus(self) {
  self.inner.allowed_cpus()
}

///|
impl @trait.Topology for UnpinnedTopology with fn pin_current(_self, _cpu) {
  true
}

///|
impl @trait.Topology for UnpinnedTopology with fn pin_verify(_self, _cpu_id) {
  false
}

///|
priv struct UnpinnedPlatform {
  inner : &@trait.Platform
}

///|
impl @trait.Platform for UnpinnedPlatform with fn desc(self) {
  self.inner.desc()
}

///|
impl @trait.Platform for UnpinnedPlatform with fn probe_topo(self) {
  ({ inner: self.inner.probe_topo(), } : UnpinnedTopology) as &@trait.Topology
}

///|
impl @trait.Platform for UnpinnedPlatform with fn new_driver(self, cfg) {
  self.inner.new_driver(cfg)
}

///|
impl @trait.Platform for UnpinnedPlatform with fn new_dialer(self, drv) {
  self.inner.new_dialer(drv)
}

///|
impl @trait.Platform for UnpinnedPlatform with fn listen_tcp(
  self,
  drv,
  host,
  port,
  cfg,
) {
  self.inner.listen_tcp(drv, host, port, cfg)
}

///|
fn make_platform(pin_cpu : PinSpec) -> &@trait.Platform {
  let base = @sys.default_platform()
  match pin_cpu {
    PinNone => ({ inner: base, } : UnpinnedPlatform) as &@trait.Platform
    PinAuto | PinCpu(_) => base
  }
}

///|
fn resolve_pin(
  plat : &@trait.Platform,
  pin_cpu : PinSpec,
  workers : Int32,
) -> (@trait.Placement, Bool, String) {
  match pin_cpu {
    PinNone => (PerfCoreFirst, false, "none")
    PinCpu(id) => (PinList([id]), true, "cpu:\{id}")
    PinAuto => {
      let topo = plat.probe_topo() catch {
        _ => return (PerfCoreFirst, true, "auto")
      }
      let cores = topo.select_cores(workers, PerfCoreFirst)
      if cores.is_empty() {
        (PerfCoreFirst, true, "auto")
      } else if workers <= 1 {
        (PerfCoreFirst, true, "auto:\{cores[0].id}")
      } else {
        let last_idx = cores.length() - 1
        (PerfCoreFirst, true, "auto:\{cores[0].id}-\{cores[last_idx].id}")
      }
    }
  }
}

///|
async fn read_exact_bytes(t : &@trait.Transport, target_len : Int32) -> Bool {
  let mut got = 0
  while got < target_len {
    match t.read() {
      Some(chunk) => got += chunk.length()
      None => return false
    }
  }
  true
}

///|
async fn write_exact_bytes(
  t : &@trait.Transport,
  data : Bytes,
) -> Unit raise @trait.NetError {
  t.write(data[:])
}

///|
fn run_tcp_echo_scenario(
  opt : BenchOpt,
  plat : &@trait.Platform,
  placement : @trait.Placement,
  do_pin : Bool,
  pinned_cpu : String,
  simd_level : String,
  rows : Array[BenchRow],
) -> Unit {
  if !opt_matches(opt, "net/tcp_loopback_echo") {
    return
  }
  let rt = @sys.RuntimeBuilder::new()
    .with_platform(plat)
    .with_pin_cpu(do_pin)
    .with_placement(placement)
    .build() catch {
      err => {
        rows.push(
          BenchRow::skipped_row(
            "net/tcp_loopback_echo",
            "net/tcp_loopback_echo",
            "default",
            reactor_str(plat.desc().reactor),
            simd_level,
            "n/a",
            pinned_cpu,
            1,
            err.message(),
          ),
        )
        return
      }
    }
  defer rt.close()
  let backend = reactor_str(rt.driver().platform_desc().reactor)
  let listener = rt.listen_tcp("127.0.0.1", 0) catch {
    err => {
      rows.push(
        BenchRow::skipped_row(
          "net/tcp_loopback_echo",
          "net/tcp_loopback_echo",
          "default",
          backend,
          simd_level,
          "n/a",
          pinned_cpu,
          1,
          err.message(),
        ),
      )
      return
    }
  }
  let port = listener.local_port()
  let msg_len = 4096
  let payload = Bytes::make(msg_len, b'\x5A')
  let mut measured : BenchRow? = None

  rt.run(() => {
    @exec.with_task_group(tg => {
      tg.spawn_bg(
        () => {
          match listener.accept() {
            Some((conn, _)) => {
              for ;; {
                let mut got = 0
                let chunks : Array[Bytes] = []
                let mut eof = false
                while got < msg_len {
                  match conn.read() {
                    Some(ch) => {
                      got += ch.length()
                      chunks.push(ch)
                    }
                    None => {
                      eof = true
                      break
                    }
                  }
                }
                if eof {
                  break
                }
                for ch in chunks {
                  conn.write(ch[:])
                }
              }
              conn.close()
            }
            None => ()
          }
          listener.close()
        },
        allow_failure=true,
      )
      tg.spawn_bg(() => {
        let cli = @net.dial("127.0.0.1", port, timeout_ms=5000)
        let row = measure_async(
          "net/tcp_loopback_echo",
          "net/tcp_loopback_echo",
          if do_pin {
            "pinned"
          } else {
            "unpinned"
          },
          opt,
          iter => {
            for _ in 0..<iter {
              write_exact_bytes(cli, payload)
              if !read_exact_bytes(cli, msg_len) {
                fail("unexpected EOF in tcp_loopback_echo")
              }
            }
            (iter, iter.to_int64() * msg_len.to_int64(), iter.to_int64())
          },
          backend~,
          simd_level~,
          pinned_cpu~,
          iter_max=16384,
          lat_samples=64,
        )
        measured = Some(row)
        cli.close()
      })
    })
  }) catch {
    err => {
      listener.close()
      rows.push(
        BenchRow::skipped_row(
          "net/tcp_loopback_echo",
          "net/tcp_loopback_echo",
          if do_pin {
            "pinned"
          } else {
            "unpinned"
          },
          backend,
          simd_level,
          "n/a",
          pinned_cpu,
          1,
          "\{err}",
        ),
      )
      return
    }
  }
  if measured is Some(r) {
    rows.push(r)
  }
}

///|
async fn read_http_ping_resp(
  t : &@trait.Transport,
  rb : @buf.ReadBuf,
  body_len : Int32,
) -> Bool {
  let mut head_end = -1
  for ;; {
    match rb.find_crlf2(0) {
      Some(idx) => {
        head_end = idx
        break
      }
      None => ()
    }
    match t.read() {
      Some(ch) => rb.push(ch)
      None => return false
    }
  }
  let need = head_end + 4 + body_len
  while rb.length() < need {
    match t.read() {
      Some(ch) => rb.push(ch)
      None => return false
    }
  }
  rb.consume(need)
  true
}

///|
async fn dial_with_retry(
  port : Int32,
  retries : Int32,
) -> &@trait.Transport raise @trait.NetError {
  let mut attempt = 0
  for ;; {
    let res = Some(@net.dial("127.0.0.1", port, timeout_ms=5000)) catch {
      err => if attempt + 1 >= retries { raise err } else { None }
    }
    match res {
      Some(t) => return t
      None => {
        attempt += 1
        @exec.sleep(10)
      }
    }
  }
}

///|
async fn drive_http_server_bench(
  ports : Array[Int32],
  opt : BenchOpt,
  workers : Int32,
  backend : String,
  simd_level : String,
  pinned_cpu : String,
) -> BenchRow {
  let conns_cnt = if workers > 1 { workers * 4 } else { 4 }
  let pipe_per_conn = 4
  let req_one = "GET /ping HTTP/1.1\r\nHost: 127.0.0.1\r\n\r\n"
  let sb = StringBuilder(capacity=req_one.length() * pipe_per_conn)
  for _ in 0..<pipe_per_conn {
    sb.write_string(req_one)
  }
  let pipe_req = @utf8.encode(sb.to_string())
  let reqs_per_round = conns_cnt * pipe_per_conn
  let bytes_per_round = (pipe_req.length() * conns_cnt).to_int64()

  let clients : Array[&@trait.Transport] = []
  let bufs : Array[@buf.ReadBuf] = []
  for ci in 0..<conns_cnt {
    let p = ports[ci % ports.length()]
    clients.push(dial_with_retry(p, 40))
    bufs.push(@buf.ReadBuf::ReadBuf(warm_capacity=4096))
  }
  defer (for c in clients {
    c.close()
  })

  let variant = if opt.pin_cpu is PinNone {
    "w\{workers}_unpinned"
  } else {
    "w\{workers}_pinned"
  }

  measure_async(
    "http/tcp_loopback_server",
    "http/tcp_loopback_server",
    variant,
    opt,
    iter => {
      let mut acc = 0L
      @exec.with_task_group(tg => {
        for ci in 0..<conns_cnt {
          let idx = ci
          tg.spawn_bg(() => {
            let cli = clients[idx]
            let rb = bufs[idx]
            for _ in 0..<iter {
              cli.write(pipe_req[:])
              for _ in 0..<pipe_per_conn {
                if !read_http_ping_resp(cli, rb, 4) {
                  fail("unexpected EOF from http/tcp_loopback_server")
                }
                acc += 1L
              }
            }
          })
        }
      })
      (iter * reqs_per_round, iter.to_int64() * bytes_per_round, acc)
    },
    backend~,
    simd_level~,
    pinned_cpu~,
    workers~,
    iter_max=2048,
    lat_samples=32,
  )
}

///|
fn err_msg(err : Error) -> String {
  match err {
    @trait.IoError::IoError(msg~, ..) => msg
    @trait.NetError::ConnectFailed(m)
    | @trait.NetError::IoError(m)
    | @trait.NetError::TlsError(m)
    | @trait.NetError::InvalidAddress(m) => m
    @trait.NetError::Closed => "closed"
    _ => "\{err}"
  }
}

///|
fn execute_http_workers_job(
  opt : BenchOpt,
  workers : Int32,
  target_port : Int32,
  done_path : String,
  out_path : String,
  plat : &@trait.Platform,
  placement : @trait.Placement,
  pinned_cpu : String,
  simd_level : String,
) -> Unit raise {
  let done_bytes = @utf8.encode(done_path)
  let sock_cfg : @trait.SockCfg = {
    ..@trait.SockCfg::default(),
    reuse_addr: true,
    reuse_port: true,
  }
  @sys.run_workers(
    "127.0.0.1",
    target_port,
    workers=workers + 1,
    sock_cfg~,
    placement~,
    platform=plat,
    (listener, idx, _cpu) => {
      try {
        let drv = @sys.active_driver().unwrap()
        let desc = drv.platform_desc()
        let backend = reactor_str(desc.reactor)
        let is_win = desc.os_name == "windows"
        if idx < workers {
          let eff_listener : &@trait.Listener = if is_win && idx > 0 {
            listener.close()
            plat.listen_tcp(drv, "127.0.0.1", 0, sock_cfg)
          } else {
            listener
          }
          if is_win {
            ignore(
              write_text_file(
                "\{done_path}.w\{idx}",
                eff_listener.local_port().to_string(),
              ),
            )
          }
          let shutdown = @sys.DrainTracker()
          let app = @srv.Router().get("/ping", (_req, sink) => {
            @srv.send_bytes(sink, @base.STATUS_OK, "text/plain", b"pong")
          })
          @exec.with_task_group(tg => {
            let accept_task = tg.spawn(
              () => {
                for ;; {
                  if shutdown.is_draining() {
                    break
                  }
                  match eff_listener.accept() {
                    Some((tr, peer_ip)) => {
                      shutdown.on_conn_open()
                      tg.spawn_bg(
                        () => {
                          defer shutdown.on_conn_close()
                          @h1.serve_conn(
                            tr,
                            peer_ip,
                            app as &@srv.Service,
                            is_draining=() => shutdown.is_draining(),
                            drain_cond=shutdown.drain_cond(),
                            on_req_start=() => shutdown.on_req_start(),
                            on_req_end=() => shutdown.on_req_end(),
                          )
                        },
                        allow_failure=true,
                      )
                    }
                    None => break
                  }
                }
              },
              allow_failure=true,
            )
            tg.spawn_bg(
              () => {
                while ffi_file_exists(done_bytes, done_bytes.length()) == 0 {
                  @exec.sleep(10)
                }
                shutdown.trigger()
                accept_task.cancel()
                let _ = accept_task.wait() catch { _ => () }
                eff_listener.close()
                let _ = shutdown.wait_drained(2000)
                tg.return_immediately()
              },
              allow_failure=true,
            )
          })
        } else {
          defer ignore(write_text_file(done_path, "1"))
          let bound_port = listener.local_port()
          listener.close()
          let ports : Array[Int32] = []
          if is_win {
            for wi in 0..<workers {
              let wp = "\{done_path}.w\{wi}"
              let wp_b = @utf8.encode(wp)
              for _ in 0..<200 {
                if ffi_file_exists(wp_b, wp_b.length()) != 0 {
                  let txt = read_text_file(wp)
                  let p = @string.parse_int(txt) catch { _ => 0 }
                  if p > 0 {
                    ports.push(p)
                    break
                  }
                }
                @exec.sleep(10)
              }
            }
            if ports.length() != workers {
              fail(
                "timed out waiting for Windows worker ports (\{ports.length()}/\{workers})",
              )
            }
          } else {
            @exec.sleep(30)
            ports.push(bound_port)
          }
          let row = drive_http_server_bench(
            ports, opt, workers, backend, simd_level, pinned_cpu,
          )
          let ok_out = write_text_file(out_path, row.to_json().stringify())
          if !ok_out {
            fail("failed to write worker benchmark output")
          }
        }
      } catch {
        err => {
          let msg = err_msg(err)
          eprintln_str("worker[\{idx}] failed: \{msg}")
          fail("worker[\{idx}] failed: \{msg}")
        }
      }
    },
  )
}

///|
fn init {
  if maybe_run_windows_worker() {
    @env.exit(0)
  }
}

///|
/// Windows worker-process re-entry path (called from `init` / `main()` when
/// `HIO_WORKER_INDEX` is set by `CreateProcessW`).
pub fn maybe_run_windows_worker() -> Bool {
  match @env.get_env_var("HIO_WORKER_INDEX") {
    None => return false
    Some(_) => ()
  }
  let job = @env.get_env_var("HIO_BENCH_WORKER_JOB").unwrap_or("")
  if job != "http_srv" {
    return false
  }
  let workers = @string.parse_int(
    @env.get_env_var("HIO_BENCH_WORKER_W").unwrap_or("1"),
  ) catch {
    _ => 1
  }
  let target_port = @string.parse_int(
    @env.get_env_var("HIO_BENCH_WORKER_PORT").unwrap_or("0"),
  ) catch {
    _ => 0
  }
  let done_path = @env.get_env_var("HIO_BENCH_WORKER_DONE").unwrap_or("")
  let out_path = @env.get_env_var("HIO_BENCH_WORKER_OUT").unwrap_or("")
  let sec = @string.parse_double(
    @env.get_env_var("HIO_BENCH_WORKER_SEC").unwrap_or("0.05"),
  ) catch {
    _ => 0.05
  }
  let warmup = @string.parse_int(
    @env.get_env_var("HIO_BENCH_WORKER_WARMUP").unwrap_or("2"),
  ) catch {
    _ => 2
  }
  let iters = @string.parse_int(
    @env.get_env_var("HIO_BENCH_WORKER_ITERS").unwrap_or("0"),
  ) catch {
    _ => 0
  }
  let pin_str = @env.get_env_var("HIO_BENCH_WORKER_PIN").unwrap_or("auto")
  let pin_cpu = match pin_str {
    "none" => PinNone
    "auto" => PinAuto
    _ =>
      match pin_str.strip_prefix("cpu:") {
        Some(id_sv) => {
          let id = @string.parse_int(id_sv) catch { _ => -1 }
          if id >= 0 {
            PinCpu(id)
          } else {
            PinAuto
          }
        }
        None => PinAuto
      }
  }
  let opt : BenchOpt = {
    ..BenchOpt::default(),
    workers,
    pin_cpu,
    warmup,
    iters,
    sec,
  }
  let plat = make_platform(pin_cpu)
  let (placement, _, pinned_cpu) = resolve_pin(plat, pin_cpu, workers)
  let simd_level = simd_level_str(@simd.active_level())
  execute_http_workers_job(
    opt, workers, target_port, done_path, out_path, plat, placement, pinned_cpu,
    simd_level,
  ) catch {
    err => {
      eprintln_str("worker job failed: \{err}")
      @env.exit(1)
    }
  }
  true
}

///|
fn pick_ephemeral_port(plat : &@trait.Platform) -> Int32 {
  let rt = @sys.RuntimeBuilder::new().with_platform(plat).build() catch {
      _ => return 0
    }
  defer rt.close()
  let l = rt.listen_tcp("127.0.0.1", 0) catch { _ => return 0 }
  let p = l.local_port()
  l.close()
  p
}

///|
fn run_http_loopback_server_scenario(
  opt : BenchOpt,
  plat : &@trait.Platform,
  placement : @trait.Placement,
  pinned_cpu : String,
  simd_level : String,
  rows : Array[BenchRow],
) -> Unit {
  if !opt_matches(opt, "http/tcp_loopback_server") {
    return
  }
  let pid = ffi_getpid()
  let done_path = temp_path("hio_bench_done_\{pid}.flag")
  let out_path = temp_path("hio_bench_out_\{pid}.json")
  remove_file(done_path)
  remove_file(out_path)

  let is_windows = plat.desc().os_name == "windows"
  let target_port = if is_windows { 0 } else { pick_ephemeral_port(plat) }

  @env.set_env_var("HIO_BENCH_WORKER_JOB", "http_srv")
  @env.set_env_var("HIO_BENCH_WORKER_W", opt.workers.to_string())
  @env.set_env_var("HIO_BENCH_WORKER_PORT", target_port.to_string())
  @env.set_env_var("HIO_BENCH_WORKER_DONE", done_path)
  @env.set_env_var("HIO_BENCH_WORKER_OUT", out_path)
  @env.set_env_var("HIO_BENCH_WORKER_SEC", opt.sec.to_string())
  @env.set_env_var("HIO_BENCH_WORKER_WARMUP", opt.warmup.to_string())
  @env.set_env_var("HIO_BENCH_WORKER_ITERS", opt.iters.to_string())
  @env.set_env_var("HIO_BENCH_WORKER_PIN", pin_spec_str(opt.pin_cpu))
  defer {
    @env.unset_env_var("HIO_BENCH_WORKER_JOB")
    @env.unset_env_var("HIO_BENCH_WORKER_W")
    @env.unset_env_var("HIO_BENCH_WORKER_PORT")
    @env.unset_env_var("HIO_BENCH_WORKER_DONE")
    @env.unset_env_var("HIO_BENCH_WORKER_OUT")
    @env.unset_env_var("HIO_BENCH_WORKER_SEC")
    @env.unset_env_var("HIO_BENCH_WORKER_WARMUP")
    @env.unset_env_var("HIO_BENCH_WORKER_ITERS")
    @env.unset_env_var("HIO_BENCH_WORKER_PIN")
    remove_file(done_path)
    remove_file(out_path)
    for wi in 0..<opt.workers {
      remove_file("\{done_path}.w\{wi}")
    }
  }

  let variant = if opt.pin_cpu is PinNone {
    "w\{opt.workers}_unpinned"
  } else {
    "w\{opt.workers}_pinned"
  }
  execute_http_workers_job(
    opt,
    opt.workers,
    target_port,
    done_path,
    out_path,
    plat,
    placement,
    pinned_cpu,
    simd_level,
  ) catch {
    err => {
      rows.push(
        BenchRow::skipped_row(
          "http/tcp_loopback_server",
          "http/tcp_loopback_server",
          variant,
          reactor_str(plat.desc().reactor),
          simd_level,
          "n/a",
          pinned_cpu,
          opt.workers,
          err_msg(err),
        ),
      )
      return
    }
  }

  let raw = read_text_file(out_path)
  let parsed = @json.parse(raw) catch {
    err => {
      rows.push(
        BenchRow::skipped_row(
          "http/tcp_loopback_server",
          "http/tcp_loopback_server",
          variant,
          reactor_str(plat.desc().reactor),
          simd_level,
          "n/a",
          pinned_cpu,
          opt.workers,
          "invalid worker output json: \{err}",
        ),
      )
      return
    }
  }
  match BenchRow::from_json(parsed) {
    Some(r) => rows.push(r)
    None =>
      rows.push(
        BenchRow::skipped_row(
          "http/tcp_loopback_server",
          "http/tcp_loopback_server",
          variant,
          reactor_str(plat.desc().reactor),
          simd_level,
          "n/a",
          pinned_cpu,
          opt.workers,
          "missing worker row fields",
        ),
      )
  }
}

///|
fn run_tls_loopback_scenario(
  opt : BenchOpt,
  plat : &@trait.Platform,
  placement : @trait.Placement,
  do_pin : Bool,
  pinned_cpu : String,
  simd_level : String,
  rows : Array[BenchRow],
) -> Unit {
  let want_ktls = opt_matches(opt, "tls/loopback_stream/ktls")
  let want_sw = opt_matches(opt, "tls/loopback_stream/sw_tls")
  if !want_ktls && !want_sw {
    return
  }

  let pid = ffi_getpid()
  let cert_prefix = temp_path("hio_bench_tls_\{pid}")
  defer {
    remove_file("\{cert_prefix}_cert.pem")
    remove_file("\{cert_prefix}_key.pem")
  }
  let (srv_cfg_base, ca_pem) = match
    @tls.generate_test_server_cfg(cert_prefix, common_name="localhost") {
    Some(pair) => pair
    None => {
      if want_ktls {
        rows.push(
          BenchRow::skipped_row(
            "tls/loopback_stream/ktls",
            "tls/loopback_stream",
            "ktls",
            reactor_str(plat.desc().reactor),
            simd_level,
            "unavailable",
            pinned_cpu,
            1,
            "generate_test_server_cfg failed",
          ),
        )
      }
      if want_sw {
        rows.push(
          BenchRow::skipped_row(
            "tls/loopback_stream/sw_tls",
            "tls/loopback_stream",
            "sw_tls",
            reactor_str(plat.desc().reactor),
            simd_level,
            "unavailable",
            pinned_cpu,
            1,
            "generate_test_server_cfg failed",
          ),
        )
      }
      return
    }
  }

  let ktls_avail = @tls.ktls_probe()
  let os_name = plat.desc().os_name
  let chunk_len = 16384
  let payload = Bytes::make(chunk_len, b'\x6C')

  for force_sw in [false, true] {
    let variant = if force_sw { "sw_tls" } else { "ktls" }
    let id = "tls/loopback_stream/\{variant}"
    if !opt_matches(opt, id) {
      continue
    }
    let allow_ktls = !force_sw
    let ktls_fallback_label = if force_sw {
      "software_fallback(forced)"
    } else if ktls_avail {
      "ktls_enabled(probe=true)"
    } else if os_name == "windows" {
      "software_fallback(windows-schannel)"
    } else {
      "software_fallback(kernel_ktls_unavailable)"
    }

    let rt = @sys.RuntimeBuilder::new()
      .with_platform(plat)
      .with_pin_cpu(do_pin)
      .with_placement(placement)
      .build() catch {
        err => {
          rows.push(
            BenchRow::skipped_row(
              id,
              "tls/loopback_stream",
              variant,
              reactor_str(plat.desc().reactor),
              simd_level,
              ktls_fallback_label,
              pinned_cpu,
              1,
              err.message(),
            ),
          )
          continue
        }
      }
    let backend = reactor_str(rt.driver().platform_desc().reactor)
    let listener = rt.listen_tcp("127.0.0.1", 0) catch {
      err => {
        rt.close()
        rows.push(
          BenchRow::skipped_row(
            id,
            "tls/loopback_stream",
            variant,
            backend,
            simd_level,
            ktls_fallback_label,
            pinned_cpu,
            1,
            err.message(),
          ),
        )
        continue
      }
    }
    let port = listener.local_port()
    let srv_cfg : @tls.ServerTls = {
      ..srv_cfg_base,
      allow_ktls,
      force_software_tls: force_sw,
    }
    let cli_cfg : @trait.TlsConfig = {
      server_name: Some("localhost"),
      verify: true,
      ca_pem_path: Some(ca_pem),
      allow_ktls,
      force_software_tls: force_sw,
    }
    let mut measured : BenchRow? = None
    let mut observed_ktls : @trait.KtlsStatus? = None

    rt.run(() => {
      let store = @tls.CertStore::open(srv_cfg)
      @exec.with_task_group(tg => {
        tg.spawn_bg(
          () => {
            match listener.accept() {
              Some((raw, _)) => {
                let tls_srv = store.accept(raw)
                observed_ktls = Some(tls_srv.ktls_status())
                let st = tls_srv as &@trait.Transport
                for ;; {
                  let mut got = 0
                  let chunks : Array[Bytes] = []
                  let mut eof = false
                  while got < chunk_len {
                    match st.read() {
                      Some(ch) => {
                        got += ch.length()
                        chunks.push(ch)
                      }
                      None => {
                        eof = true
                        break
                      }
                    }
                  }
                  if eof {
                    break
                  }
                  for ch in chunks {
                    st.write(ch[:])
                  }
                }
                st.close()
              }
              None => ()
            }
            listener.close()
          },
          allow_failure=true,
        )
        tg.spawn_bg(() => {
          let cli = @net.dial(
            "127.0.0.1",
            port,
            tls=On,
            tls_config=cli_cfg,
            timeout_ms=5000,
          )
          let row = measure_async(
            id,
            "tls/loopback_stream",
            variant,
            opt,
            iter => {
              for _ in 0..<iter {
                write_exact_bytes(cli, payload)
                if !read_exact_bytes(cli, chunk_len) {
                  fail("unexpected EOF in tls/loopback_stream")
                }
              }
              (iter, iter.to_int64() * chunk_len.to_int64(), iter.to_int64())
            },
            backend~,
            simd_level~,
            ktls_status=ktls_fallback_label,
            pinned_cpu~,
            iter_max=8192,
            lat_samples=64,
          )
          measured = Some(row)
          cli.close()
        })
      })
    }) catch {
      err => {
        listener.close()
        rt.close()
        rows.push(
          BenchRow::skipped_row(
            id,
            "tls/loopback_stream",
            variant,
            backend,
            simd_level,
            ktls_fallback_label,
            pinned_cpu,
            1,
            err_msg(err),
          ),
        )
        continue
      }
    }
    rt.close()
    if measured is Some(r) {
      let actual_ktls = match observed_ktls {
        Some(st) => ktls_status_str(st)
        None => r.ktls_status
      }
      rows.push({ ..r, ktls_status: actual_ktls, })
    }
  }
}

///|
pub fn run_native_suite(opt : BenchOpt) -> BenchReport {
  apply_backend_env(opt.backend)
  let plat = make_platform(opt.pin_cpu)
  let (placement, do_pin, pinned_cpu) = resolve_pin(
    plat,
    opt.pin_cpu,
    opt.workers,
  )

  let probe_rt = @sys.RuntimeBuilder::new()
    .with_platform(plat)
    .with_pin_cpu(false)
    .with_placement(placement)
    .build() catch {
      err => abort("failed to initialize native runtime: \{err.message()}")
    }
  let desc = probe_rt.driver().platform_desc()
  let active_backend = reactor_str(desc.reactor)
  let cpu_count = @sys.cpu_count()
  let ktls_ok = @tls.ktls_probe()
  @simd.set_forced_fallback(false)
  let hw_simd = simd_level_str(@simd.active_level())

  let rows : Array[BenchRow] = []

  // 1. Shared exec, time & HTTP/1.1 + Router/MW inside unpinned probe @sys.Runtime
  probe_rt.run(() => {
    run_exec_and_http_scenarios(opt, active_backend, hw_simd, "none", rows)
  }) catch {
    err => eprintln_str("exec/http scenarios error: \{err}")
  }
  probe_rt.close()

  // 1b. Timer wheel (virtual clock so wheel cost is isolated from OS sleep granularity)
  run_timer_wheel_scenario(opt, hw_simd, "none", rows)

  // 2. SIMD vs forced scalar fallback
  run_simd_scenarios(opt, active_backend, "none", rows)

  // 3. Native HTTP/1.1 loopback server FIRST (before single-process pinning alters parent affinity)
  run_http_loopback_server_scenario(
    opt, plat, placement, pinned_cpu, hw_simd, rows,
  )

  // 4. Native TCP loopback echo
  run_tcp_echo_scenario(opt, plat, placement, do_pin, pinned_cpu, hw_simd, rows)

  // 5. Native TLS/kTLS vs forced software TLS loopback stream
  run_tls_loopback_scenario(
    opt, plat, placement, do_pin, pinned_cpu, hw_simd, rows,
  )

  let meta : BenchMeta = {
    os: desc.os_name,
    arch: desc.arch,
    cpu_count,
    backend: active_backend,
    simd_level: hw_simd,
    ktls_probe: ktls_ok,
    workers: opt.workers,
    pin_cpu: pinned_cpu,
  }
  { meta, rows, }
}
