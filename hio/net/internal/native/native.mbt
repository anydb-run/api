///|
/// Native TCP/TLS dialer and listener delegating directly to the active
/// `hio/sys` event loop via `@exec.driver_hooks()`.

///|
/// Native `@trait.Dialer` using the active `@sys.run` / `@exec.run_with_driver` loop.
pub enum NativeDialer {
  NativeDialer
}

///|
/// Returns the default native `&@trait.Dialer` instance.
pub fn default_dialer() -> &@trait.Dialer {
  NativeDialer
}

///|
/// Starts a native TCP listener on the active `hio` event loop.
pub fn listen_tcp(
  host : String,
  port : Int32,
  cfg~ : @trait.SockCfg = @trait.SockCfg::default(),
) -> &@trait.Listener raise @trait.IoError {
  if @exec.is_hio_loop_active() {
    match @exec.driver_hooks() {
      Some(h) => return (h.listen)(host, port, cfg)
      None => ()
    }
  }
  raise @trait.IoError::IoError(
    kind=InvalidInput,
    code=-9,
    msg="native listen_tcp requires an active @sys.run / @exec.run_with_driver loop",
  )
}

///|
pub impl @trait.Dialer for NativeDialer with fn dial(
  self,
  host,
  port,
  tls~,
  tls_config~,
) {
  ignore(self)
  if host == "" || port < 1 || port > 65535 {
    raise @trait.NetError::InvalidAddress("\{host}:\{port}")
  }
  if @exec.is_hio_loop_active() {
    match @exec.driver_hooks() {
      Some(h) => return (h.dial)(host, port, tls, tls_config)
      None => ()
    }
  }
  raise @trait.NetError::ConnectFailed(
    "native dial requires an active @sys.run / @exec.run_with_driver loop",
  )
}

///|
pub extend NativeDialer with @trait.Dialer::{dial}
