///|
/// Socket address family.
#derive(Eq, Debug)
pub(all) enum Domain {
  V4
  V6
}

///|
/// Socket type.
#derive(Eq, Debug)
pub(all) enum SockType {
  Stream
  Dgram
}

///|
/// Socket shutdown direction.
#derive(Eq, Debug)
pub(all) enum Shutdown {
  Read
  Write
  Both
}

///|
/// Socket configuration options applied at bind/listen/connect time.
#derive(Eq, Debug)
pub(all) struct SockCfg {
  reuse_addr : Bool
  reuse_port : Bool
  nodelay : Bool
  snd_buf : Int32?
  rcv_buf : Int32?
  v6_only : Bool?
  tcp_defer_accept : Int32?
}

///|
/// Default `SockCfg`: `reuse_addr = true`, `nodelay = true`, all optional
/// overrides unset.
pub fn SockCfg::default() -> SockCfg {
  {
    reuse_addr: true,
    reuse_port: false,
    nodelay: true,
    snd_buf: None,
    rcv_buf: None,
    v6_only: None,
    tcp_defer_accept: None,
  }
}

///|
pub impl Default for SockCfg with fn default() -> SockCfg {
  SockCfg::default()
}

///|
/// TLS mode for dialing a connection.
#derive(Eq, Debug)
pub(all) enum TlsMode {
  Off
  On
  StartTls
}

///|
pub fn TlsMode::to_int(self : TlsMode) -> Int32 {
  match self {
    Off => 0
    On => 1
    StartTls => 2
  }
}

///|
pub fn TlsMode::from_int(value : Int32) -> TlsMode {
  match value {
    1 => On
    2 => StartTls
    _ => Off
  }
}

///|
/// Client TLS configuration with kTLS offload opt-in and software-fallback toggle.
#derive(Eq, Debug)
pub(all) struct TlsConfig {
  server_name : String?
  verify : Bool
  ca_pem_path : String?
  allow_ktls : Bool
  force_software_tls : Bool
}

///|
/// Default `TlsConfig`: verifies certificates, enables kTLS when available, and
/// does not force software TLS.
pub fn TlsConfig::default() -> TlsConfig {
  {
    server_name: None,
    verify: true,
    ca_pem_path: None,
    allow_ktls: true,
    force_software_tls: false,
  }
}

///|
pub impl Default for TlsConfig with fn default() -> TlsConfig {
  TlsConfig::default()
}

///|
/// Effective TLS offload status reported after handshake.
#derive(Eq, Debug)
pub(all) enum KtlsStatus {
  Offloaded
  SoftwareFallback(String)
}

///|
/// Pull-based async byte stream abstraction unifying native TCP/TLS,
/// Cloudflare Workers sockets, and mock transports.
pub(open) trait Transport {
  async fn read(Self) -> Bytes? raise NetError
  async fn write(Self, BytesView) -> Unit raise NetError
  async fn start_tls(Self, host~ : String, tls_config~ : TlsConfig) -> Unit raise NetError
  fn close(Self) -> Unit
  fn is_closed(Self) -> Bool
  /// Try one immediate gather write. Return the number of bytes sent in
  /// order. Zero means the caller must use the ordinary async write path.
  fn try_writev(Self, BytesView, BytesView, BytesView) -> Int32 = _
  /// Write all remaining slices in order. Borrowed until this call returns.
  /// Record transports can encode them together without a plaintext copy.
  async fn writev(Self, BytesView, BytesView, BytesView) -> Unit raise NetError = _
  /// Borrow a nonblocking TCP fd for POSIX TLS, including Linux kTLS. Wrappers opt out by default.
  fn ktls_fd(Self) -> Int32 = _
}

///|
impl Transport with fn try_writev(_self, _head, _data, _tail) {
  0
}

///|
impl Transport with fn writev(self, head, data, tail) {
  if !head.is_empty() {
    self.write(head)
  }
  if !data.is_empty() {
    self.write(data)
  }
  if !tail.is_empty() {
    self.write(tail)
  }
}

///|
impl Transport with fn ktls_fd(_self) {
  -1
}

///|
/// Async outbound connection dialer.
pub(open) trait Dialer {
  async fn dial(
    Self,
    host : String,
    port : Int32,
    tls~ : TlsMode,
    tls_config~ : TlsConfig,
  ) -> &Transport raise NetError
}

///|
/// Async inbound TCP/stream listener.
pub(open) trait Listener {
  fn local_port(Self) -> Int32
  async fn accept(Self) -> (&Transport, String)?
  fn close(Self) -> Unit
}

///|
/// Server-side TLS acceptor with credentials prepared before serving.
pub(open) trait TlsAcceptor {
  async fn accept_tls(Self, raw : &Transport) -> &Transport raise NetError
}
