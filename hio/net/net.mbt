///|
/// Unified cross-target networking facade (`native` + `wasm`/`wasm-gc`/`js`).
/// Re-exports core `@trait` networking types/traits and delegates `default_dialer()`
/// to `hio/net/internal/native` or `hio/net/internal/cf`.

///|
pub using @trait {
  type NetError,
  type TlsMode,
  type TlsConfig,
  trait Transport,
  trait Dialer,
  trait Listener,
  trait TlsAcceptor,
}

///|
/// Returns the default platform `Dialer` (`NativeDialer` on native,
/// `CfDialer` on Cloudflare Workers `wasm-gc`, stub on `wasm`/`js`).
pub fn default_dialer() -> &Dialer {
  @imp.default_dialer()
}

///|
/// Creates a connected pair of in-memory mock transports (`@mock.mock_pipe()`).
pub fn mock_pipe() -> (&Transport, &Transport) {
  @mock.mock_pipe()
}

///|
/// Dials a TCP/TLS connection using `dialer` (or `default_dialer()` when `None`),
/// optionally bounded by `timeout_ms` when positive.
pub async fn dial(
  host : String,
  port : Int32,
  tls~ : TlsMode = Off,
  tls_config~ : TlsConfig = TlsConfig::default(),
  timeout_ms~ : Int32 = 0,
  dialer~ : &Dialer? = None,
) -> &Transport raise NetError {
  let d = match dialer {
    Some(custom) => custom
    None => default_dialer()
  }
  if timeout_ms <= 0 {
    return d.dial(host, port, tls~, tls_config~)
  }
  @exec.with_timeout(timeout_ms, () => d.dial(host, port, tls~, tls_config~)) catch {
    @trait.NetError::ConnectFailed(m) => raise @trait.NetError::ConnectFailed(m)
    @trait.NetError::IoError(m) => raise @trait.NetError::IoError(m)
    @trait.NetError::TlsError(m) => raise @trait.NetError::TlsError(m)
    @trait.NetError::Closed => raise @trait.NetError::Closed
    @trait.NetError::InvalidAddress(m) =>
      raise @trait.NetError::InvalidAddress(m)
    @exec.TimeoutError => raise @trait.NetError::ConnectFailed("dial timed out")
    err => raise @trait.NetError::IoError(err.to_string())
  }
}

///|
/// Dials like `dial` and returns the transport together with the remaining
/// `timeout_ms` budget (`0` when unbounded).
pub async fn dial_budget(
  host : String,
  port : Int32,
  tls~ : TlsMode = Off,
  tls_config~ : TlsConfig = TlsConfig::default(),
  timeout_ms~ : Int32 = 0,
  dialer~ : &Dialer? = None,
) -> (&Transport, Int32) raise NetError {
  if timeout_ms <= 0 {
    return (dial(host, port, tls~, tls_config~, dialer~), 0)
  }
  let t0 = @time.recent_ms()
  let transport = dial(host, port, tls~, tls_config~, timeout_ms~, dialer~)
  let rem = timeout_ms.to_int64() - (@time.recent_ms() - t0)
  if rem <= 0L {
    transport.close()
    raise @trait.NetError::ConnectFailed("dial timed out")
  }
  (transport, rem.to_int())
}
