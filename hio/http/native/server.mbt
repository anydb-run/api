///|
#borrow(path)
extern "c" fn ffi_write_ready_file(
  path : Bytes,
  path_len : Int32,
  port : Int32,
) -> Int32 = "hio_http_native_write_ready_file"

///|
/// Native HTTP server for the active Hio runtime. Supports TLS, kTLS,
/// listener handoff and CPU-pinned worker processes.
pub struct Server {
  priv service : &@srv.Service
  priv cfg : ServerConfig
  priv shutdown : @sys.DrainTracker
  priv on_ready : (Int32) -> Unit
}

///|
fn wrap_service(service : &@srv.Service, cfg : ServerConfig) -> &@srv.Service {
  if cfg.compress.enabled {
    @srv.Layer::wrap(@compress.CompressLayer(cfg=cfg.compress), service)
  } else {
    service
  }
}

///|
/// Create a `Server` wrapping `service` with optional `cfg`, `shutdown` tracker, and `on_ready` callback.
pub fn Server::Server(
  service : &@srv.Service,
  cfg~ : ServerConfig = ServerConfig::default(),
  shutdown~ : @sys.DrainTracker = @sys.DrainTracker(),
  on_ready~ : (Int32) -> Unit = _ => (),
) -> Server {
  { service: wrap_service(service, cfg), cfg, shutdown, on_ready, }
}

///|
fn write_ready_file(path : String?, port : Int32) -> Unit {
  match path {
    Some(p) if p != "" => {
      let pb = @utf8.encode(p)
      ignore(ffi_write_ready_file(pb, pb.length(), port))
    }
    _ => ()
  }
}

///|
async fn handle_accepted_conn(
  store : @tls.CertStore?,
  raw_transport : &@trait.Transport,
  peer_ip : String,
  service : &@srv.Service,
  cfg : ServerConfig,
  shutdown : @sys.DrainTracker,
) -> Unit {
  defer shutdown.on_conn_close()
  let transport : &@trait.Transport = match store {
    Some(certs) => {
      let handshake = async fn() { certs.accept(raw_transport, offer_h2=true) }
      let t = try {
        if cfg.h1.head_timeout_ms > 0 {
          @exec.with_timeout(cfg.h1.head_timeout_ms, handshake)
        } else {
          handshake()
        }
      } catch {
        _ => {
          raw_transport.close()
          return
        }
      }
      if t.is_h2() {
        @h2.serve_conn(t, peer_ip, service, cfg.limits(), shutdown, cfg.env)
        return
      }
      t as &@trait.Transport
    }
    None => raw_transport
  }
  @h1.serve_conn(
    transport,
    peer_ip,
    service,
    cfg=cfg.h1,
    is_draining=() => shutdown.is_draining(),
    drain_cond=shutdown.drain_cond(),
    env=cfg.env,
    on_req_start=() => shutdown.on_req_start(),
    on_req_end=() => shutdown.on_req_end(),
  )
}

///|
async fn run_serve_loop(
  service : &@srv.Service,
  cfg : ServerConfig,
  shutdown : @sys.DrainTracker,
  listener : &@trait.Listener,
  ready : () -> Unit,
  handoff? : (@sys.HandoffServer, Int32),
  quic? : QuicListener,
) -> Unit {
  let store = match cfg.tls {
    Some(tls) => Some(@tls.CertStore::open(tls))
    None => None
  }
  let endpoint = match quic {
    Some(q) => {
      guard store is Some(certs) else { fail("HTTP/3 requires TLS") }
      Some(q.bind(certs, cfg.max_connections))
    }
    None => None
  }
  defer (if endpoint is Some(ep) { ep.close() })
  let tcp = match quic {
    Some(q) => q.advertise(service)
    None => service
  }
  ready()
  @exec.with_task_group(tg => {
    if store is Some(certs) {
      tg.spawn_bg(() => certs.watch(), no_wait=true)
    }
    if endpoint is Some(ep) {
      tg.spawn_bg(() => {
        ep.serve(service, cfg.limits(), shutdown, cfg.env, cfg.max_connections)
      })
    }
    let accept_task = tg.spawn(
      () => {
        // A closed or failed listener must also release the drain waiter.
        defer shutdown.trigger()
        while !shutdown.is_draining() {
          if cfg.max_connections > 0 {
            shutdown.wait_conn_slot(cfg.max_connections)
            if shutdown.is_draining() {
              break
            }
          }
          match listener.accept() {
            Some((transport, peer_ip)) => {
              shutdown.on_conn_open()
              tg.spawn_bg(
                () => {
                  handle_accepted_conn(
                    store, transport, peer_ip, tcp, cfg, shutdown,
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

    if handoff is Some((hs, fd)) {
      tg.spawn_bg(() => {
        if hs.wait_handoff(fd, poll_ms=10) {
          shutdown.trigger()
        }
      })
    }
    if @sys.active_driver() is Some(drv) &&
      drv.platform_desc().reactor is (IoUring | Epoll | Kqueue | Iocp) {
      tg.spawn_bg(() => {
        while !shutdown.is_draining() {
          if @sys.wait_signal() is (Term | Int) {
            shutdown.trigger()
          }
        }
      })
    }
    while !shutdown.is_draining() {
      shutdown.drain_cond().wait()
    }
    @sys.sd_notify("STOPPING=1")
    if handoff is Some((hs, _)) {
      hs.close()
    }
    accept_task.cancel()
    let _ = accept_task.wait() catch { _ => () }
    listener.close()
    ignore(shutdown.wait_drained(cfg.drain_timeout_ms))
    tg.return_immediately()
  })
}

///|
/// Serve HTTP/1.1 (or HTTPS) traffic over an already-bound `&@trait.Listener`.
pub async fn serve_on_listener(
  listener : &@trait.Listener,
  service : &@srv.Service,
  cfg~ : ServerConfig = ServerConfig::default(),
  shutdown~ : @sys.DrainTracker = @sys.DrainTracker(),
  on_ready~ : (Int32) -> Unit = _ => (),
) -> Unit {
  @sys.init_signals()
  run_serve_loop(wrap_service(service, cfg), cfg, shutdown, listener, () => {
    notify_ready(listener, cfg, on_ready)
  })
}

///|
fn notify_ready(
  listener : &@trait.Listener,
  cfg : ServerConfig,
  on_ready : (Int32) -> Unit,
) -> Unit {
  let port = listener.local_port()
  write_ready_file(cfg.ready_file, port)
  @sys.sd_notify("READY=1")
  on_ready(port)
}

///|
fn listen_tcp(
  host : String,
  port : Int32,
  reuse_port : Bool,
) -> &@trait.Listener raise {
  guard @exec.driver_hooks() is Some(hooks) else {
    fail("native HTTP requires an active @sys.run loop")
  }
  (hooks.listen)(host, port, {
    ..@trait.SockCfg::default(),
    reuse_addr: true,
    reuse_port,
  })
}

///|
/// Serve HTTP/1.1 or HTTPS on the active Hio runtime until shutdown or handoff.
pub async fn Server::serve(self : Server, host : String, port : Int32) -> Unit {
  let cfg = self.cfg
  if cfg.pin_cpu is Some(cpu_id) {
    ignore(@sys.pin_current_cpu(cpu_id))
  }
  @sys.init_signals()
  match cfg.ctrl_uds {
    Some(path) if path != "" => {
      let (listener, ack) = match @sys.HandoffClient::recv_listener(path) {
        Some((l, c)) => (l, Some(c))
        None =>
          (@sys.FdListener::bind(host, port, reuse_port=cfg.reuse_port), None)
      }
      defer listener.close()
      let handoff = @sys.HandoffServer::bind(path).map(hs => {
        (hs, listener.raw_fd())
      })
      defer (if handoff is Some((hs, _)) { hs.close() })
      run_serve_loop(
        self.service,
        cfg,
        self.shutdown,
        listener,
        () => {
          notify_ready(listener, cfg, self.on_ready)
          if ack is Some(c) {
            c.send_ack()
          }
        },
        handoff?,
      )
    }
    _ => {
      let listener = listen_tcp(host, port, cfg.reuse_port)
      defer listener.close()
      run_serve_loop(self.service, cfg, self.shutdown, listener, () => {
        notify_ready(listener, cfg, self.on_ready)
      })
    }
  }
}

///|
/// Convenience helper to construct and run `Server::serve(host, port)` in one call.
pub async fn Server::serve_addr(
  host : String,
  port : Int32,
  service : &@srv.Service,
  cfg~ : ServerConfig = ServerConfig::default(),
  shutdown~ : @sys.DrainTracker = @sys.DrainTracker(),
  on_ready~ : (Int32) -> Unit = _ => (),
) -> Unit {
  Server(service, cfg~, shutdown~, on_ready~).serve(host, port)
}

///|
/// Serve `service` on `host:port` inside `@sys.run`.
pub async fn serve(
  host : String,
  port : Int32,
  service : &@srv.Service,
  cfg~ : ServerConfig = ServerConfig::default(),
  shutdown~ : @sys.DrainTracker = @sys.DrainTracker(),
  on_ready~ : (Int32) -> Unit = _ => (),
) -> Unit {
  Server::serve_addr(host, port, service, cfg~, shutdown~, on_ready~)
}

///|
/// Serve a `@srv.Router` on `host:port` inside `@sys.run`.
pub async fn serve_router(
  host : String,
  port : Int32,
  router : @srv.Router,
  cfg~ : ServerConfig = ServerConfig::default(),
  shutdown~ : @sys.DrainTracker = @sys.DrainTracker(),
  on_ready~ : (Int32) -> Unit = _ => (),
) -> Unit {
  Server::serve_addr(
    host,
    port,
    router as &@srv.Service,
    cfg~,
    shutdown~,
    on_ready~,
  )
}

///|
/// Serve on CPU-pinned worker processes. On Linux, multiple workers require
/// the QUIC router on h3_port_base. Other hosts advertise base + worker_idx.
pub fn serve_workers(
  host : String,
  port : Int32,
  service : &@srv.Service,
  workers~ : Int32 = 1,
  h3_port_base? : Int32,
  cfg~ : ServerConfig = ServerConfig::default(),
  driver_cfg~ : @trait.DriverCfg = @trait.DriverCfg::default(),
  platform? : &@trait.Platform,
  shutdown~ : @sys.DrainTracker = @sys.DrainTracker(),
  on_ready~ : (Int32, Int32, @trait.CpuInfo) -> Unit = (_w, _p, _c) => (),
) -> Unit raise {
  let eff_workers = if workers > 1 {
    workers
  } else if cfg.workers > 1 {
    cfg.workers
  } else {
    1
  }
  let sock_cfg : @trait.SockCfg = {
    ..@trait.SockCfg::default(),
    reuse_addr: true,
    reuse_port: cfg.reuse_port,
  }
  if h3_port_base is Some(base) {
    guard @h3.worker_port(base, 0, eff_workers) > 0 &&
      cfg.tls is Some(_) &&
      cfg.ctrl_uds is None else {
      fail(
        "HTTP/3 workers require TLS, no TCP handoff and a valid UDP port range",
      )
    }
  }
  @sys.run_workers(
    host,
    port,
    workers=eff_workers,
    cfg=driver_cfg,
    sock_cfg~,
    placement=cfg.placement,
    platform?,
    (listener, worker_idx, cpu) => {
      @sys.init_signals()
      let bound_port = listener.local_port()
      let wrapped = wrap_service(service, cfg)
      let ready = () => {
        if worker_idx == 0 {
          write_ready_file(cfg.ready_file, bound_port)
        }
        @sys.sd_notify("READY=1")
        on_ready(worker_idx, bound_port, cpu)
      }
      let quic = h3_port_base.map(base => QuicListener::{
        host,
        port: @h3.worker_port(base, worker_idx, eff_workers),
        worker_index: worker_idx,
        workers: eff_workers,
      })
      run_serve_loop(wrapped, cfg, shutdown, listener, ready, quic?)
    },
  )
}
