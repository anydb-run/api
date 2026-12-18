///|
/// Bounded async PostgreSQL connection pool allowing independent concurrent
/// long-lived transactions (`with_tx`) without head-of-line blocking on a single socket.

///|
/// Configuration for a bounded PostgreSQL connection `Pool`.
pub struct PoolConfig {
  conn_config : Config
  max_size : Int32
  acquire_timeout_ms : Int32
}

///|
/// Create a `PoolConfig` with bounded size (clamped to at least 1) and acquire timeout.
pub fn PoolConfig::PoolConfig(
  conn_config : Config,
  max_size~ : Int32 = 8,
  acquire_timeout_ms~ : Int32 = 5000,
) -> PoolConfig {
  {
    conn_config,
    max_size: if max_size <= 0 {
      1
    } else {
      max_size
    },
    acquire_timeout_ms,
  }
}

///|
/// Bounded async PostgreSQL connection pool.
pub struct Pool {
  priv inner : @conn.BoundedPool[Client]
}

///|
/// Create a new connection pool using `conf` with a shared SCRAM salted-password cache.
pub fn Pool::Pool(conf : PoolConfig) -> Pool {
  let scram_cache = @scram.SaltedCache()
  let inner = @conn.BoundedPool(
    max_size=conf.max_size,
    acquire_timeout_ms=conf.acquire_timeout_ms,
    open=() => {
      Client::connect_cached(conf.conn_config, scram_cache=Some(scram_cache))
    },
    is_healthy=c => {
      !c.is_closed() && c.is_idle() && c.transaction_status() == b'I'
    },
    close_conn=c => c.close(),
    closed_error=() => Closed,
    timeout_error=Some(() => Timeout),
  )
  { inner, }
}

///|
/// Return `true` if the pool has been closed.
pub fn Pool::is_closed(self : Pool) -> Bool {
  self.inner.is_closed()
}

///|
/// Return the number of idle connections currently cached in the pool.
pub fn Pool::idle_count(self : Pool) -> Int32 {
  self.inner.idle_count()
}

///|
/// Return the total number of live connections managed by the pool.
pub fn Pool::total_count(self : Pool) -> Int32 {
  self.inner.total_count()
}

///|
/// Close the pool and all underlying connections.
pub fn Pool::close(self : Pool) -> Unit {
  self.inner.close()
}

///|
/// Borrow a checked-out `Client`, run `f(client)`, and return it cleanly
/// (closing and discarding it if still dirty/in-transaction or closed).
pub async fn[T] Pool::with_conn(self : Pool, f : async (Client) -> T) -> T {
  self.inner.with_conn(f)
}

///|
/// Run `f` inside an isolated transaction on a dedicated pooled connection.
pub async fn[T] Pool::with_tx(self : Pool, f : async (Tx) -> T) -> T {
  self.with_conn(c => c.with_tx(f))
}

///|
/// Scoped helper that creates a `Pool`, runs `f(pool)`, and guarantees `pool.close()`.
pub async fn[T] with_pool(conf : PoolConfig, f : async (Pool) -> T) -> T {
  let pool = Pool(conf)
  defer pool.close()
  f(pool)
}

///|
pub impl Executor for Pool with fn query(self, sql, params?) {
  self.with_conn(c => Executor::query(c, sql, params?)) catch {
    err => raise as_pg_error(err)
  }
}

///|
pub impl Executor for Pool with fn simple_query(self, sql) {
  self.with_conn(c => Executor::simple_query(c, sql)) catch {
    err => raise as_pg_error(err)
  }
}

///|
/// Execute a query on a pooled connection and decode the first column of the first row.
pub async fn[T : @pg_proto.FromSql] Pool::query_scalar(
  self : Pool,
  sql : String,
  params~ : Array[&@pg_proto.ToParam] = [],
) -> T? raise PgError {
  Executor::query(self, sql, params~).scalar()
}

///|
pub extend Pool with Executor::{query, query_one, exec, simple_query}
