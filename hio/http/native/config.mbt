///|
pub using @sys {type DrainTracker}

///|
/// Configuration for the native HTTP server. The h1 request budgets also apply to HTTP/2 and HTTP/3.
pub(all) struct ServerConfig {
  h1 : @h1.H1Config
  compress : @compress.CompressConfig
  /// HTTP/2 and HTTP/3 stream flow-control stall budget. Zero disables it.
  write_timeout_ms : Int32
  drain_timeout_ms : Int32
  reuse_port : Bool
  pin_cpu : Int32?
  ctrl_uds : String?
  ready_file : String?
  max_connections : Int32
  env : (String) -> String?
  tls : @tls.ServerTls?
  workers : Int32
  placement : @trait.Placement
}

///|
/// Return default `ServerConfig`.
pub fn ServerConfig::default() -> ServerConfig {
  {
    h1: { ..@h1.H1Config::default(), emit_date: true, },
    compress: @compress.CompressConfig::default(),
    write_timeout_ms: 30000,
    drain_timeout_ms: 10000,
    reuse_port: false,
    pin_cpu: None,
    ctrl_uds: None,
    ready_file: None,
    max_connections: 0,
    env: _ => None,
    tls: None,
    workers: 1,
    placement: PerfCoreFirst,
  }
}

///|
pub impl Default for ServerConfig with fn default() {
  ServerConfig::default()
}

///|
/// Share request budgets across multiplexed transports.
fn ServerConfig::limits(self : ServerConfig) -> @mux.Limits {
  let h = self.h1
  {
    max_head_len: h.max_head_len,
    max_header_cnt: h.max_header_cnt,
    max_body_len: h.max_body_len,
    write_timeout_ms: self.write_timeout_ms,
    head_timeout_ms: if h.head_timeout_ms > 0 {
      h.head_timeout_ms
    } else {
      @h1.DEFAULT_HEAD_TIMEOUT_MS
    },
    read_timeout_ms: if h.read_timeout_ms > 0 {
      h.read_timeout_ms
    } else {
      @h1.DEFAULT_READ_TIMEOUT_MS
    },
  }
}
