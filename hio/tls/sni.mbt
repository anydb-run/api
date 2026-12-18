///|
/// Bounds are per worker. Negative responses cannot evict working identities.
pub(all) struct CertCache {
  capacity : Int32
  negative_capacity : Int32
  negative_ttl_s : Int32
  failure_ttl_s : Int32
  max_loading : Int32
}

///|
pub fn CertCache::default() -> CertCache {
  {
    capacity: 4096,
    negative_capacity: 1024,
    negative_ttl_s: 30,
    failure_ttl_s: 3,
    max_loading: 32,
  }
}

///|
priv struct CachedCert {
  mut ctx : ServerContext
  mut info : CertInfo
  mut digest : Bytes?
  refresh : CertRefresh
  mut alarm : @heap.Handle?
}

///|
/// Entries own their refresh handles so churn never leaves obsolete timers.
priv struct NameCache {
  policy : CertCache
  certs : @lru.Lru[String, CachedCert]
  misses : @lru.Lru[String, Int64]
  pending : @singleflight.Group[String, ServerContext]
  due : @heap.IndexedHeap[(Int64, String)]
  wake : @exec.Cond
}

///|
fn NameCache::new(policy : CertCache) -> NameCache raise {
  guard policy.capacity > 0 &&
    policy.negative_capacity >= 0 &&
    policy.negative_ttl_s >= 0 &&
    policy.failure_ttl_s >= 0 &&
    policy.max_loading > 0 else {
    fail("invalid SNI cache policy")
  }
  {
    policy,
    certs: @lru.Lru(policy.capacity),
    misses: @lru.Lru(policy.negative_capacity),
    pending: @singleflight.Group(),
    due: @heap.IndexedHeap::by((a, b) => a.0 < b.0),
    wake: @exec.Cond(),
  }
}

///|
fn NameCache::disarm(self : NameCache, entry : CachedCert) -> Unit {
  if entry.alarm is Some(handle) {
    ignore(self.due.remove(handle))
    entry.alarm = None
  }
}

///|
fn NameCache::schedule(
  self : NameCache,
  host : String,
  entry : CachedCert,
  failed : Bool,
) -> Unit {
  let ms = entry.refresh.next_ms(
    entry.info.not_after_s - @time.recent_wall_sec(),
    failed,
  )
  let at = @time.recent_ms() + ms.to_int64()
  let earlier = match self.due.peek() {
    Some((_, (first, _))) => at < first
    None => true
  }
  entry.alarm = Some(self.due.push((at, host)))
  if earlier {
    self.wake.signal()
  }
}

///|
fn NameCache::insert(
  self : NameCache,
  host : String,
  ctx : ServerContext,
  info : CertInfo,
  digest : Bytes?,
  refresh : CertRefresh,
) -> Unit {
  let entry = CachedCert::{
    ctx,
    info,
    digest,
    refresh: refresh.stagger(),
    alarm: None,
  }
  if self.certs.put(host, entry) is Some((_, evicted)) {
    self.disarm(evicted)
  }
  self.schedule(host, entry, false)
}

///|
fn NameCache::reject(self : NameCache, host : String, ttl : Int32) -> Unit {
  if ttl > 0 {
    ignore(self.misses.put(host, @time.recent_ms() + ttl.to_int64() * 1000L))
  }
}

///|
/// A new context keeps a failed replacement, including a wrong SAN, isolated
/// from sessions already using the cached identity.
fn CertBundle::prepare(self : CertBundle, host : String) -> ServerContext raise {
  let ctx = ServerContext::new()
  guard (self.install)(ctx) && ctx.matches_name(host) else {
    fail("invalid certificate or name mismatch")
  }
  ctx
}

///|
async fn NameCache::load(
  self : NameCache,
  cfg : ServerTls,
  host : String,
  current : CachedCert?,
) -> ServerContext {
  if self.pending.length() >= self.policy.max_loading &&
    !self.pending.is_active(host) {
    fail("SNI loader busy")
  }
  self.pending.run(host, () => {
    let mut ttl = self.policy.failure_ttl_s
    errdefer (if current is None && !@exec.is_being_cancelled() {
      self.reject(host, ttl)
    })
    let bundle = cfg.fetch(host, current.map(e => e.info))
    guard bundle is Some(candidate) else {
      if current is Some(old) {
        return old.ctx
      }
      ttl = self.policy.negative_ttl_s
      fail("unknown server name")
    }
    if current is Some(old) {
      if candidate.same_pem(old.digest, old.info) {
        return old.ctx
      }
      if candidate.same_files is Some(check) && check(old.ctx) {
        return old.ctx
      }
    }
    let ctx = candidate.prepare(host)
    let info = ctx.cert_info().unwrap()
    match current {
      Some(old) => {
        // Refresh in place without making idle names more recent. A concurrent
        // eviction detaches the old entry and must never be undone here.
        old.ctx = ctx
        old.info = info
        old.digest = candidate.digest
      }
      None => self.insert(host, ctx, info, candidate.digest, cfg.refresh)
    }
    ctx
  })
}

///|
/// Called after a complete ClientHello. An exact cache hit needs only the
/// LRU lookup and a cached clock read. TCP and QUIC join the same load.
pub async fn CertStore::resolve(
  self : CertStore,
  host : String,
) -> ServerContext {
  guard self.names is Some(names) else { return self.context }
  let cached = names.certs.get(host)
  if cached is Some(entry) && entry.info.not_after_s > @time.recent_wall_sec() {
    return entry.ctx
  }
  guard @tls13.normalize_sni(host) is Some(key) else { fail("invalid SNI") }
  if (if key == host { cached } else { names.certs.get(key) }) is Some(entry) {
    if entry.info.not_after_s > @time.recent_wall_sec() {
      return entry.ctx
    }
    names.disarm(entry)
    ignore(names.certs.remove(key))
  }
  if names.misses.get(key) is Some(until) {
    guard until <= @time.recent_ms() else {
      fail("SNI temporarily unavailable")
    }
    ignore(names.misses.remove(key))
  }
  names.load(self.cfg, key, None)
}

///|
/// One timer per worker, with bounded refresh concurrency. Leave loader slots
/// for cold handshakes. Only resident identities have scheduled work.
async fn NameCache::watch(self : NameCache, cfg : ServerTls) -> Unit {
  let limit = (self.policy.max_loading / 4).max(1).min(8)
  let mut refreshing = 0
  @exec.with_task_group(tg => {
    for ;; {
      guard refreshing < limit && self.due.peek() is Some((_, (at, host))) else {
        self.wake.wait()
        continue
      }
      let wait = at - @time.recent_ms()
      if wait > 0L {
        ignore(@exec.with_timeout_opt(wait.to_int(), () => self.wake.wait()))
        continue
      }
      ignore(self.due.pop())
      guard self.certs.peek(host) is Some(entry) else { continue }
      entry.alarm = None
      refreshing += 1
      tg.spawn_bg(() => {
        let mut failed = true
        defer {
          refreshing -= 1
          if self.certs.peek(host) is Some(now) && physical_equal(now, entry) {
            self.schedule(host, entry, failed)
          }
          self.wake.signal()
        }
        failed = try {
          ignore(self.load(cfg, host, Some(entry)))
          false
        } catch {
          _ => true
        }
      })
    }
  })
}
