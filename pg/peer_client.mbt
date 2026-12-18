///|
/// High-availability symmetric-peer PostgreSQL client with conservative retry.

///|
/// Multi-peer PostgreSQL client with automatic failover across symmetric endpoints.
pub struct PeerClient {
  priv mgr : @peer.PeerManager[Client]
}

///|
/// Read-only view of a `PeerClient` that retries idempotent read queries on transport loss.
pub struct ReadOnly {
  priv mgr : @peer.PeerManager[Client]
}

///|
/// Connect to the highest-priority healthy peer in `conf`.
pub async fn PeerClient::connect(conf : PeerConfig) -> PeerClient raise PgError {
  let peer_conf = @peer.PeerConfig(
    conf.peers,
    balance=conf.balance,
    base_cooldown_ms=conf.base_cooldown_ms,
    max_cooldown_ms=conf.max_cooldown_ms,
    connect_timeout_ms=conf.node.connect_timeout_ms,
    hedge_ms=conf.hedge_ms,
  )
  let scram_cache = @scram.SaltedCache()
  let mgr = @peer.PeerManager::connect(
    peer_conf,
    is_closed=(c : Client) => c.is_closed(),
    close_conn=(c : Client) => c.close(),
    p => Client::connect_cached(conf.for_peer(p), scram_cache=Some(scram_cache)),
  ) catch {
    err => raise as_pg_error(err)
  }
  { mgr, }
}

///|
/// Scoped helper that connects a `PeerClient`, runs `f`, and closes it cleanly.
pub async fn[T] with_peer(conf : PeerConfig, f : async (PeerClient) -> T) -> T {
  let client = PeerClient::connect(conf)
  defer client.close()
  f(client)
}

///|
/// Run a callback with a PostgreSQL connection URL, including multi-host URLs.
/// The peer client is closed on both success and failure.
pub async fn[T] with_url(url : StringView, f : async (PeerClient) -> T) -> T {
  with_peer(PeerConfig::from_url(url), f)
}

///|
/// Return the currently selected active peer, if connected.
pub fn PeerClient::active_peer(self : PeerClient) -> @peer.Peer? {
  self.mgr.active_peer()
}

///|
/// Return `true` when the peer client has been closed.
pub fn PeerClient::is_closed(self : PeerClient) -> Bool {
  self.mgr.is_closed()
}

///|
/// Re-evaluate peer health and reconnect to an available peer.
pub async fn PeerClient::reconnect(self : PeerClient) -> Unit raise PgError {
  self.mgr.reconnect() catch {
    err => raise as_pg_error(err)
  }
}

///|
/// Close the peer client and its active underlying connection.
pub fn PeerClient::close(self : PeerClient) -> Unit {
  self.mgr.close()
}

///|
/// Return a read-only view whose read methods (`query`, `query_one`, `query_scalar`, `simple_query`)
/// automatically fail over and retry once on transport loss (`exec` does not retry).
pub fn PeerClient::read_only(self : PeerClient) -> ReadOnly {
  { mgr: self.mgr, }
}

///|
async fn[T] run_pg_peer(
  mgr : @peer.PeerManager[Client],
  retry~ : Bool,
  f : async (Client) -> T raise PgError,
) -> T raise PgError {
  mgr.run_with_retry(retry~, is_pg_failover_err, c => f(c)) catch {
    err => raise as_pg_error(err)
  }
}

///|
/// Send a lightweight `Sync` ping on the active peer, failing over on transport error.
pub async fn PeerClient::ping(self : PeerClient) -> Unit raise PgError {
  run_pg_peer(self.mgr, retry=true, c => c.ping())
}

///|
/// Execute a query and decode the first column of the first row.
pub async fn[T : @pg_proto.FromSql] PeerClient::query_scalar(
  self : PeerClient,
  sql : String,
  params~ : Array[&@pg_proto.ToParam] = [],
) -> T? raise PgError {
  Executor::query(self, sql, params~).scalar()
}

///|
/// Execute a read-only query (retrying on transport loss) and decode the first column of the first row.
pub async fn[T : @pg_proto.FromSql] ReadOnly::query_scalar(
  self : ReadOnly,
  sql : String,
  params~ : Array[&@pg_proto.ToParam] = [],
) -> T? raise PgError {
  Executor::query(self, sql, params~).scalar()
}

///|
/// Run `f` inside a transaction on the active peer without automatic retry.
pub async fn[T] PeerClient::with_tx(
  self : PeerClient,
  f : async (Tx) -> T,
) -> T {
  self.mgr.run_with_retry(retry=false, is_pg_failover_err, c => c.with_tx(f)) catch {
    @peer.PeerClosed
    | @peer.NoAvailablePeer(_)
    | @peer.InvalidPeerConfig(_) as e => raise as_pg_error(e)
    err => raise err
  }
}

///|
pub impl Executor for PeerClient with fn query(self, sql, params?) {
  run_pg_peer(self.mgr, retry=false, c => {
    c.query(sql, params=params.unwrap_or([]))
  })
}

///|
pub impl Executor for PeerClient with fn simple_query(self, sql) {
  run_pg_peer(self.mgr, retry=false, c => c.simple_query(sql))
}

///|
pub impl Executor for ReadOnly with fn query(self, sql, params?) {
  run_pg_peer(self.mgr, retry=true, c => {
    c.query(sql, params=params.unwrap_or([]))
  })
}

///|
/// `exec` is not retried: writes are not assumed to be idempotent.
pub impl Executor for ReadOnly with fn exec(self, sql, params?) {
  run_pg_peer(self.mgr, retry=false, c => {
    c.exec(sql, params=params.unwrap_or([]))
  })
}

///|
pub impl Executor for ReadOnly with fn simple_query(self, sql) {
  run_pg_peer(self.mgr, retry=true, c => c.simple_query(sql))
}

///|
pub extend PeerClient with Executor::{query, query_one, exec, simple_query}

///|
pub extend ReadOnly with Executor::{query, query_one, exec, simple_query}
