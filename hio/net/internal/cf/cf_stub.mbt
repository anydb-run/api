///|
/// Stub dialer for non-`wasm-gc` non-native targets (`wasm`, `js`).
#cfg(not(target="wasm-gc"))
priv enum CfStubDialer {
  CfStubDialer
}

///|
#cfg(not(target="wasm-gc"))
impl @trait.Dialer for CfStubDialer with fn dial(
  _self,
  host,
  port,
  tls~,
  tls_config~,
) {
  ignore(tls)
  ignore(tls_config)
  if host == "" || port < 1 || port > 65535 {
    raise @trait.NetError::InvalidAddress("\{host}:\{port}")
  }
  raise @trait.NetError::ConnectFailed(
    "cloudflare:sockets is only supported on wasm-gc target",
  )
}

///|
#cfg(not(target="wasm-gc"))
pub fn default_dialer() -> &@trait.Dialer {
  CfStubDialer as &@trait.Dialer
}
