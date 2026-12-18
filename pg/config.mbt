///|
/// Configuration for a single PostgreSQL TCP/TLS connection.
pub struct Config {
  host : String
  port : Int32
  database : String
  username : String?
  password : String?
  tls : @net.TlsMode
  tls_config : @net.TlsConfig
  /// Continue in plaintext when the server declines `SSLRequest`
  /// (`sslmode=prefer|allow`); only meaningful with `TlsMode::StartTls`.
  tls_optional : Bool
  connect_timeout_ms : Int32
  query_timeout_ms : Int32
  application_name : String?
  stmt_cache_capacity : Int32
  auto_pipeline : Bool
  auto_pipeline_limit : Int32
  cancel_on_timeout : Bool
  on_query : ((String, Int64, Bool) -> Unit)?
  dialer : &@net.Dialer?
}

///|
/// Create a PostgreSQL connection `Config` with sensible defaults.
pub fn Config::Config(
  host : String,
  port~ : Int32 = 5432,
  database~ : String,
  username~ : String? = None,
  password~ : String? = None,
  tls~ : @net.TlsMode = Off,
  tls_config~ : @net.TlsConfig = @net.TlsConfig::default(),
  tls_optional~ : Bool = false,
  connect_timeout_ms~ : Int32 = 5000,
  query_timeout_ms~ : Int32 = 0,
  application_name~ : String? = None,
  stmt_cache_capacity~ : Int32 = 128,
  auto_pipeline~ : Bool = true,
  auto_pipeline_limit~ : Int32 = @conn.WRITE_COALESCE_LIMIT,
  cancel_on_timeout~ : Bool = false,
  on_query~ : ((String, Int64, Bool) -> Unit)? = None,
  dialer~ : &@net.Dialer? = None,
) -> Config {
  {
    host,
    port,
    database,
    username,
    password,
    tls,
    tls_config,
    tls_optional,
    connect_timeout_ms,
    query_timeout_ms,
    application_name,
    stmt_cache_capacity,
    auto_pipeline,
    auto_pipeline_limit,
    cancel_on_timeout,
    on_query,
    dialer,
  }
}

///|
/// Configuration for a multi-peer `PeerClient` with failover and optional hedging.
pub struct PeerConfig {
  peers : Array[@peer.Peer]
  balance : @peer.Balance
  base_cooldown_ms : Int32
  max_cooldown_ms : Int32
  hedge_ms : Int32
  /// Per-peer connection template (`host` and `port` are replaced per peer).
  node : Config
}

///|
/// Create a multi-peer PostgreSQL `PeerConfig` from `peers` and a `node` connection template.
pub fn PeerConfig::PeerConfig(
  peers : Array[@peer.Peer],
  node~ : Config,
  balance~ : @peer.Balance = Order,
  base_cooldown_ms~ : Int32 = 1000,
  max_cooldown_ms~ : Int32 = 30000,
  hedge_ms~ : Int32 = 0,
) -> PeerConfig {
  { peers, balance, base_cooldown_ms, max_cooldown_ms, hedge_ms, node, }
}

///|
fn PeerConfig::for_peer(self : PeerConfig, peer : @peer.Peer) -> Config {
  { ..self.node, host: peer.host, port: peer.port, }
}
