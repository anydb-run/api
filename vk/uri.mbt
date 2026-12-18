///|
/// Connection URL parsers and host/seed constructors for `vk`,
/// backed by `@uri.Uri::parse`.

///|
fn parse_vk_peers(
  hosts : Array[String],
  default_port : Int32,
) -> Array[@peer.Peer] raise VkError {
  @peer.Peer::parse_many(hosts, default_port~) catch {
    err => raise Protocol(err.message())
  }
}

///|
/// Parse a Valkey / Redis connection URL
/// (`valkey://` / `valkeys://` / `redis://` / `rediss://`).
pub fn Config::from_url(
  url : StringView,
  on_cmd~ : ((String, Int64, Bool) -> Unit)? = None,
) -> Config raise VkError {
  let u = @uri.Uri::parse(url) catch { err => raise Protocol(err.message()) }
  vk_url_config(u, on_cmd~)
}

///|
fn vk_url_config(
  u : @uri.Uri,
  on_cmd~ : ((String, Int64, Bool) -> Unit)? = None,
) -> Config raise VkError {
  let tls = match u.scheme {
    "valkeys" | "rediss" => @net.TlsMode::On
    "valkey" | "redis" => Off
    _ => raise Protocol("invalid Valkey/Redis URL scheme")
  }
  let database : Int32? = if u.path == "" {
    None
  } else {
    let db = @string.parse_int(u.path) catch {
      _ => raise Protocol("invalid Valkey database index in URL")
    }
    if db < 0 {
      raise Protocol("invalid Valkey database index in URL: \{db}")
    }
    Some(db)
  }
  let mut tls_config = @net.TlsConfig::default()
  if u.query_bool("tls_verify") is Some(verify) {
    tls_config = { ..tls_config, verify, }
  }
  let client_name = u.query_get("client_name")
  let connect_timeout_ms = match u.query_int("connect_timeout") {
    Some(secs) =>
      if secs < 0 || secs > 2_147_483 {
        raise Protocol("invalid Valkey connect_timeout: \{secs}")
      } else {
        secs * 1000
      }
    None => 5000
  }
  let cmd_timeout_ms = match u.query_int("cmd_timeout") {
    Some(secs) =>
      if secs < 0 || secs > 2_147_483 {
        raise Protocol("invalid Valkey cmd_timeout: \{secs}")
      } else {
        secs * 1000
      }
    None => 0
  }
  let auto_pipeline = u.query_bool("auto_pipeline").unwrap_or(true)
  Config(
    u.host(),
    port=u.port(default=6379),
    username=u.username,
    password=u.password,
    database~,
    client_name~,
    tls~,
    tls_config~,
    connect_timeout_ms~,
    cmd_timeout_ms~,
    auto_pipeline~,
    on_cmd~,
  )
}

///|
/// Parse Valkey or Redis peers from a multi-host URL or a list of URLs with matching settings.
pub fn PeerConfig::from_url(url : StringView) -> PeerConfig raise VkError {
  let u = @uri.Uri::parse_peers(url) catch {
    err => raise Protocol(err.message())
  }
  let node = vk_url_config(u)
  PeerConfig(
    u.hosts.map(h => @peer.Peer(h.host, h.port.unwrap_or(6379))),
    node~,
  )
}

///|
/// Build a `PeerConfig` from `"host"` / `"host:port"` strings and an optional `node` template.
pub fn PeerConfig::from_hosts(
  hosts : Array[String],
  node~ : Config = Config::default(),
  balance~ : @peer.Balance = Order,
  base_cooldown_ms~ : Int32 = 1000,
  max_cooldown_ms~ : Int32 = 30000,
  hedge_ms~ : Int32 = 0,
) -> PeerConfig raise VkError {
  PeerConfig(
    parse_vk_peers(hosts, 6379),
    node~,
    balance~,
    base_cooldown_ms~,
    max_cooldown_ms~,
    hedge_ms~,
  )
}

///|
/// Build a `ClusterConfig` from seed `"host"` / `"host:port"` strings and an optional `node` template.
pub fn ClusterConfig::from_seeds(
  seeds : Array[String],
  node~ : Config = Config::default(),
  max_redirections~ : Int32 = 5,
  read_mode~ : ClusterReadMode = PrimaryOnly,
  on_redirect~ : ((Bool, Int32, String) -> Unit)? = None,
) -> ClusterConfig raise VkError {
  ClusterConfig(
    parse_vk_peers(seeds, 6379),
    node~,
    max_redirections~,
    read_mode~,
    on_redirect~,
  )
}

///|
/// Build a `SentinelConfig` from sentinel `"host"` / `"host:port"` strings and an optional `node` template.
pub fn SentinelConfig::from_sentinels(
  sentinels : Array[String],
  master_name~ : String,
  role~ : SentinelRole = Primary,
  sentinel_username~ : String? = None,
  sentinel_password~ : String? = None,
  fallback_to_primary~ : Bool = false,
  node~ : Config = Config::default(),
) -> SentinelConfig raise VkError {
  SentinelConfig(
    parse_vk_peers(sentinels, 26379),
    master_name~,
    role~,
    sentinel_username~,
    sentinel_password~,
    fallback_to_primary~,
    node~,
  )
}
