///|
pub using @quic {worker_port}

///|
/// A UDP endpoint owned by one worker. Reuse the same service and drain
/// tracker as the TCP listener on that port.
pub struct Endpoint {
  priv listener : @quic.Handle
  priv resolve : (async (String) -> @tls13.ServerContext)?
}

///|
pub fn Endpoint::bind(
  host : String,
  port : Int32,
  context : @tls13.ServerContext,
  resolve? : async (String) -> @tls13.ServerContext,
  max_connections~ : Int32 = 1024,
  worker_index~ : Int32 = 0,
  workers~ : Int32 = 1,
) -> Endpoint raise {
  guard port > 0 else {
    fail("HTTP/3 requires the TCP listener's assigned port")
  }
  guard context.is_dynamic() == (resolve is Some(_)) else {
    fail("HTTP/3 requires both a dynamic TLS context and an SNI resolver")
  }
  guard @quic.bind_with_context(
      host,
      port,
      context,
      alpn="h3",
      max_connections~,
      worker_index~,
      workers~,
    )
    is Some(listener) else {
    fail(
      "HTTP/3 listener unavailable, check UDP bind, P-256 PEM credentials and the Linux multi-worker router",
    )
  }
  { listener, resolve, }
}

///|
pub fn Endpoint::close(self : Endpoint) -> Unit {
  self.listener.close()
}

///|
/// Cancel an outstanding lookup on transport expiry, peer close or drain.
/// The surrounding handshake timeout also cancels both tasks.
async fn resolve_sni(
  name : String,
  lookup : async (String) -> @tls13.ServerContext,
  wake : @exec.Cond,
  pending : () -> Bool,
) -> @tls13.ServerContext {
  let result = @exec.race2(() => lookup(name), () => {
    while pending() {
      wake.wait()
    }
  })
  guard result is Left(ctx) && pending() else {
    fail("QUIC handshake closed during SNI resolution")
  }
  ctx
}

///|
async fn serve_connection(
  wake : @exec.Cond,
  conn : @quic.Handle,
  resolve : (async (String) -> @tls13.ServerContext)?,
  service : &@srv.Service,
  cfg : @mux.Limits,
  drain : @sys.DrainTracker,
  env : (String) -> String?,
) -> Unit {
  defer conn.close()
  defer drain.on_conn_close()
  @mux.with_read_timeout(cfg.head_timeout_ms, () => {
    while true {
      guard !drain.is_draining() else { fail("draining during QUIC handshake") }
      let n = conn.handshake()
      guard n >= 0 else { fail("QUIC handshake") }
      if n > 0 {
        break
      }
      if resolve is Some(lookup) && conn.take_sni() is Some(name) {
        let ctx = resolve_sni(name, lookup, wake, () => {
          !drain.is_draining() && conn.handshake() == 0
        })
        guard conn.resume_handshake(ctx) else {
          fail("QUIC failed to resume after SNI resolution")
        }
      }
      wake.wait()
    }
  })
  guard conn.open_uni() is Some(control) else { fail("HTTP/3 control stream") }
  defer control.close()
  // Unidirectional control stream and empty SETTINGS (QPACK capacity zero).
  send(control, b"\x00\x04\x00", wake, cfg.write_timeout_ms)
  let budget = Budget::{
    active: 0,
    body: @mux.BodyBudget::new(cfg.max_body_len),
    uni: 0,
    critical: 0,
  }
  @exec.with_task_group(tg => {
    while !drain.is_draining() || budget.active > 0 {
      if conn.tick() < 0 {
        break
      }
      if !drain.is_draining() {
        for _ in 0..<conn.pending() {
          guard conn.accept_stream() is Some(s) else { break }
          if s.is_peer_uni() {
            // Keep the peer's critical streams open for the connection.
            budget.uni += 1
            guard budget.uni <= 8 else { fail("unidirectional stream limit") }
            tg.spawn_bg(
              () => {
                defer s.close()
                let r = Reader::{
                  stream: s,
                  wake,
                  buf: FixedArray::make(1024, 0),
                  pos: 0,
                  end: 0,
                }
                r.control(budget)
              },
              no_wait=true,
            )
          } else {
            guard budget.active < 64 else { fail("request stream limit") }
            let peer = @utf8.decode(conn.peer())
            budget.active += 1
            tg.spawn_bg(
              () => {
                defer {
                  budget.active -= 1
                  if budget.active == 0 && drain.is_draining() {
                    wake.broadcast()
                  }
                }
                defer s.close()
                let r = Reader::{
                  stream: s,
                  wake,
                  buf: FixedArray::make(4096, 0),
                  pos: 0,
                  end: 0,
                }
                r.request(service, cfg, peer, drain, env, budget)
              },
              allow_failure=true,
            )
          }
        }
      }
      wake.wait()
    }
    tg.return_immediately()
  })
}

///|
pub async fn Endpoint::serve(
  self : Endpoint,
  service : &@srv.Service,
  cfg : @mux.Limits,
  drain : @sys.DrainTracker,
  env : (String) -> String?,
  max_connections : Int32,
) -> Unit {
  let max_conn = if max_connections > 0 { max_connections } else { 1024 }
  let waiters : Map[UInt64, @exec.Cond] = Map([])
  let mut draining = false
  @exec.with_task_group(tg => {
    while !drain.is_draining() || drain.active_conns() > 0 {
      let mut delay = self.listener.tick()
      guard delay >= 0 else { fail("QUIC event processing failed") }
      if !drain.is_draining() {
        for _ in 0..<self.listener.pending() {
          if drain.active_conns() >= max_conn {
            break
          }
          guard self.listener.accept() is Some(c) else { break }
          drain.on_conn_open()
          let id = c.connection_id()
          let wake = @exec.Cond()
          waiters[id] = wake
          delay = 1
          tg.spawn_bg(
            () => {
              defer waiters.remove(id)
              serve_connection(wake, c, self.resolve, service, cfg, drain, env)
            },
            allow_failure=true,
          )
        }
      } else if !draining {
        // Shutdown is the only transition that concerns every connection.
        draining = true
        for wake in waiters.values() {
          wake.broadcast()
        }
      }
      for ;; {
        let id = self.listener.next_ready()
        if id == 0UL {
          break
        }
        if waiters.get(id) is Some(wake) {
          wake.broadcast()
          // Local writes can arm an earlier pacing timer while we poll.
          // Recheck once after running freshly woken application tasks.
          delay = 1
        }
      }
      if self.listener.fd() >= 0 && @exec.is_hio_loop_active() {
        ignore(
          @exec.with_timeout_opt(delay.max(1), () => {
            @sys.poll_fd(self.listener.fd(), 1)
          }),
        )
      } else {
        @exec.sleep(delay.clamp(min=1, max=5))
      }
    }
    tg.return_immediately()
  })
}
