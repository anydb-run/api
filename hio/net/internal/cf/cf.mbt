///|
/// Cloudflare Workers (`wasm-gc`) default dialer backed by `hio/cf/socket`.
#cfg(target="wasm-gc")
pub fn default_dialer() -> &@trait.Dialer {
  @socket.default_dialer()
}
