///|
/// Connection URL parser and convenience constructors for `Config` / `PeerConfig`,
/// backed by `@uri.Uri::parse`.

///|
fn pg_url_config(u : @uri.Uri) -> Config raise PgError {
  if u.scheme != "postgres" && u.scheme != "postgresql" {
    raise Protocol("invalid PostgreSQL URL scheme")
  }
  let database = if u.path == "" {
    u.username.unwrap_or("postgres")
  } else {
    u.path
  }
  let mut tls = @net.TlsMode::Off
  let mut tls_config = @net.TlsConfig::default()
  let mut tls_optional = false
  let mut sslmode_disable = false
  if u.query_get("sslmode") is Some(mode) {
    match mode {
      "disable" => {
        tls = Off
        sslmode_disable = true
      }
      "require" => {
        tls = StartTls
        tls_config = { ..tls_config, verify: false, }
      }
      "prefer" | "allow" => {
        tls = StartTls
        tls_config = { ..tls_config, verify: false, }
        tls_optional = true
      }
      "verify-ca" | "verify-full" => {
        tls = StartTls
        tls_config = { ..tls_config, verify: true, }
      }
      _ => raise Protocol("invalid PostgreSQL sslmode: \{mode}")
    }
  }
  if u.query_get("sslrootcert") is Some(ca) && !ca.is_empty() {
    tls_config = { ..tls_config, ca_pem_path: Some(ca), }
  }
  if u.query_get("sslnegotiation") is Some(neg) {
    match neg {
      "direct" => {
        if sslmode_disable {
          raise Protocol("sslnegotiation=direct conflicts with sslmode=disable")
        }
        tls = On
      }
      "postgres" => ()
      _ => raise Protocol("invalid PostgreSQL sslnegotiation: \{neg}")
    }
  }
  let application_name = u.query_get("application_name")
  let connect_timeout_ms = match u.query_get("connect_timeout") {
    Some(_) =>
      match u.query_int("connect_timeout") {
        Some(secs) =>
          if secs < 0 || secs > 2_147_483 {
            raise Protocol("invalid PostgreSQL connect_timeout: \{secs}")
          } else {
            secs * 1000
          }
        None => raise Protocol("invalid PostgreSQL connect_timeout")
      }
    None => 5000
  }
  let auto_pipeline = match u.query_get("auto_pipeline") {
    Some(_) =>
      match u.query_bool("auto_pipeline") {
        Some(b) => b
        None => raise Protocol("invalid PostgreSQL auto_pipeline")
      }
    None => true
  }
  Config(
    u.host(),
    port=u.port(default=5432),
    database~,
    username=u.username,
    password=u.password,
    tls~,
    tls_config~,
    tls_optional~,
    connect_timeout_ms~,
    application_name~,
    auto_pipeline~,
  )
}

///|
/// Parse a single-host PostgreSQL connection URL (`postgres://[user[:pass]@]host[:port]/db?sslmode=...`).
pub fn Config::from_url(url : StringView) -> Config raise PgError {
  let u = @uri.Uri::parse(url) catch { err => raise Protocol(err.message()) }
  if u.hosts.length() > 1 {
    raise Protocol("multiple hosts in URL; use PeerConfig::from_url")
  }
  pg_url_config(u)
}

///|
/// Parse PostgreSQL peers from a multi-host URL or a list of URLs with matching settings.
pub fn PeerConfig::from_url(
  url : StringView,
  balance~ : @peer.Balance = Order,
  base_cooldown_ms~ : Int32 = 1000,
  max_cooldown_ms~ : Int32 = 30000,
  hedge_ms~ : Int32 = 0,
  query_timeout_ms~ : Int32 = 0,
  stmt_cache_capacity~ : Int32 = 128,
  auto_pipeline_limit~ : Int32 = @conn.WRITE_COALESCE_LIMIT,
  cancel_on_timeout~ : Bool = false,
  on_query~ : ((String, Int64, Bool) -> Unit)? = None,
  dialer~ : &@net.Dialer? = None,
) -> PeerConfig raise PgError {
  let u = @uri.Uri::parse_peers(url) catch {
    err => raise Protocol(err.message())
  }
  let base = pg_url_config(u)
  let peers = u.hosts.map(hp => @peer.Peer(hp.host, hp.port.unwrap_or(5432)))
  let node : Config = {
    ..base,
    query_timeout_ms,
    stmt_cache_capacity,
    auto_pipeline_limit,
    cancel_on_timeout,
    on_query,
    dialer,
  }
  PeerConfig(
    peers,
    node~,
    balance~,
    base_cooldown_ms~,
    max_cooldown_ms~,
    hedge_ms~,
  )
}

///|
/// Build a `PeerConfig` from host strings (`"10.0.0.1"`, `"10.0.0.2:5433"`)
/// and a `node` connection template.
pub fn PeerConfig::from_hosts(
  hosts : Array[String],
  node~ : Config,
  balance~ : @peer.Balance = Order,
  base_cooldown_ms~ : Int32 = 1000,
  max_cooldown_ms~ : Int32 = 30000,
  hedge_ms~ : Int32 = 0,
) -> PeerConfig raise PgError {
  let peers = @peer.Peer::parse_many(hosts, default_port=5432) catch {
    err => raise Protocol(err.message())
  }
  PeerConfig(
    peers,
    node~,
    balance~,
    base_cooldown_ms~,
    max_cooldown_ms~,
    hedge_ms~,
  )
}
