///|
#cfg(not(platform="windows"))
fn init {
  @sys_linux.register_tls_upgrader((raw, fd, host, cfg) => {
    wrap_client(raw, host~, config=cfg, raw_fd=fd) as &@trait.Transport
  })
  @sys_mac.register_tls_upgrader((raw, fd, host, cfg) => {
    wrap_client(raw, host~, config=cfg, raw_fd=fd) as &@trait.Transport
  })
}

///|
#cfg(platform="windows")
fn init {
  @sys_win.register_tls_upgrader((raw, _sock, host, cfg) => {
    wrap_client(raw, host~, config=cfg) as &@trait.Transport
  })
}
