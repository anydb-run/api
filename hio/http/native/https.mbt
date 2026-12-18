///|
/// Run HTTP/1.1 and HTTP/2 over TLS and HTTP/3 over QUIC on one port.
/// Requires PEM credentials and a dedicated UDP endpoint.
/// The TCP handoff API cannot transfer QUIC connection state.
pub async fn Server::serve_h3(
  self : Server,
  host : String,
  port : Int32,
) -> Unit {
  let cfg = self.cfg
  guard cfg.tls is Some(_) else { fail("HTTP/3 requires TLS") }
  guard cfg.ctrl_uds is None && cfg.workers == 1 else {
    fail("HTTP/3 requires a single UDP owner per port")
  }
  if cfg.pin_cpu is Some(cpu) {
    ignore(@sys.pin_current_cpu(cpu))
  }
  @sys.init_signals()
  let listener = listen_tcp(host, port, false)
  defer listener.close()
  let actual = listener.local_port()
  run_serve_loop(
    self.service,
    cfg,
    self.shutdown,
    listener,
    () => notify_ready(listener, cfg, self.on_ready),
    quic=QuicListener::{ host, port: actual, worker_index: 0, workers: 1, },
  )
}

///|
priv struct QuicListener {
  host : String
  port : Int32
  worker_index : Int32
  workers : Int32
}

///|
fn QuicListener::bind(
  self : QuicListener,
  store : @tls.CertStore,
  max_connections : Int32,
) -> @h3.Endpoint raise {
  let resolve : (async (String) -> @tls.ServerContext)? = if store
    .context()
    .is_dynamic() {
    Some(host => store.resolve(host))
  } else {
    None
  }
  @h3.Endpoint::bind(
    self.host,
    self.port,
    store.context(),
    resolve?,
    max_connections~,
    worker_index=self.worker_index,
    workers=self.workers,
  )
}

///|
fn QuicListener::advertise(
  self : QuicListener,
  service : &@srv.Service,
) -> &@srv.Service {
  let alt = "h3=\":\{self.port}\"; ma=3600"
  @srv.FnService((req, sink) => {
    service.handle(req, AltSvc::{ inner: sink, alt, })
  })
}

///|
priv struct AltSvc {
  inner : &@srv.RespSink
  alt : String
}

///|
fn AltSvc::advertise(self : AltSvc, headers : @base.Headers) -> Unit {
  if !headers.has("alt-svc") {
    headers.set("alt-svc", self.alt)
  }
}

///|
impl @srv.RespSink for AltSvc with fn send_head(self, status, headers) {
  self.advertise(headers)
  self.inner.send_head(status, headers)
}

///|
impl @srv.RespSink for AltSvc with fn send_full(self, status, headers, body) {
  self.advertise(headers)
  self.inner.send_full(status, headers, body)
}

///|
impl @srv.RespSink for AltSvc with fn write_chunk(self, chunk) {
  self.inner.write_chunk(chunk)
}

///|
impl @srv.RespSink for AltSvc with fn finish(self) {
  self.inner.finish()
}

///|
impl @srv.RespSink for AltSvc with fn is_closed(self) {
  self.inner.is_closed()
}
