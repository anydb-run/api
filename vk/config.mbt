///|
/// Connection and protocol configuration for a single-node Valkey `Client`.
pub struct Config {
  host : String
  port : Int32
  username : String?
  password : String?
  database : Int32?
  client_name : String?
  tls : @net.TlsMode
  tls_config : @net.TlsConfig
  connect_timeout_ms : Int32
  cmd_timeout_ms : Int32
  auto_pipeline : Bool
  auto_pipeline_limit : Int32
  on_cmd : ((String, Int64, Bool) -> Unit)?
  dialer : &@net.Dialer?
}

///|
/// Construct a `Config` for connecting to a Valkey server at `host` and `port`.
pub fn Config::Config(
  host : String,
  port~ : Int32 = 6379,
  username~ : String? = None,
  password~ : String? = None,
  database~ : Int32? = None,
  client_name~ : String? = None,
  tls~ : @net.TlsMode = Off,
  tls_config~ : @net.TlsConfig = @net.TlsConfig::default(),
  connect_timeout_ms~ : Int32 = 5000,
  cmd_timeout_ms~ : Int32 = 0,
  auto_pipeline~ : Bool = true,
  auto_pipeline_limit~ : Int32 = @conn.WRITE_COALESCE_LIMIT,
  on_cmd~ : ((String, Int64, Bool) -> Unit)? = None,
  dialer~ : &@net.Dialer? = None,
) -> Config {
  {
    host,
    port,
    username,
    password,
    database,
    client_name,
    tls,
    tls_config,
    connect_timeout_ms,
    cmd_timeout_ms,
    auto_pipeline,
    auto_pipeline_limit,
    on_cmd,
    dialer,
  }
}

///|
/// Default Valkey connection template (`host` and `port` are replaced by multi-node configs).
pub fn Config::default() -> Config {
  Config("")
}

///|
/// Connection, balancing, and failover configuration for a `PeerClient`.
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
/// Construct a `PeerConfig` for a set of symmetric Valkey peers.
pub fn PeerConfig::PeerConfig(
  peers : Array[@peer.Peer],
  node~ : Config = Config::default(),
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
