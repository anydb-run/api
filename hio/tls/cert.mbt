///|
pub using @tls13 {type CertInfo}

///|
/// An ordered PEM chain (leaf first) and the matching private key.
pub struct CertBundle {
  priv install : (ServerContext) -> Bool
  priv same_files : ((ServerContext) -> Bool)?
  priv digest : Bytes?
}

///|
#borrow(chain, key)
extern "c" fn pem_digest(
  chain : Bytes,
  cn : Int32,
  key : Bytes,
  kn : Int32,
) -> Bytes = "hio_pem_digest"

///|
/// Delay installation until the loader has completed within its deadline.
pub fn CertBundle::pem(chain : Bytes, key : Bytes) -> CertBundle {
  {
    install: ctx => ctx.load_pem(chain, key),
    same_files: None,
    digest: Some(pem_digest(chain, chain.length(), key, key.length())),
  }
}

///|
pub fn CertBundle::files(cert : String, key : String) -> CertBundle {
  {
    install: ctx => ctx.load_files(cert, key),
    same_files: Some(ctx => ctx.same_files(cert, key)),
    digest: None,
  }
}

///|
fn CertBundle::same_pem(
  self : CertBundle,
  digest : Bytes?,
  info : CertInfo,
) -> Bool {
  digest is Some(_) &&
  self.digest == digest &&
  info.not_after_s > @time.recent_wall_sec()
}

///|
/// The host is normalized DNS SNI, or "" for an explicit single certificate.
/// None means unknown on a cold lookup and unchanged on refresh.
pub(open) trait CertLoader {
  async fn load(Self, String, CertInfo?) -> CertBundle?
}

///|
/// Times are in seconds except for the asynchronous load timeout.
pub(all) struct CertRefresh {
  check_interval_s : Int32
  renew_before_s : Int32
  retry_s : Int32
  load_timeout_ms : Int32
}

///|
pub fn CertRefresh::default() -> CertRefresh {
  {
    check_interval_s: 3600,
    renew_before_s: 86400,
    retry_s: 300,
    load_timeout_ms: 30000,
  }
}

///|
priv struct FileLoader {
  bundle : CertBundle
}

///|
impl CertLoader for FileLoader with fn load(self, _, _) {
  Some(self.bundle)
}

///|
/// Select a certificate source once per worker. A cache enables SNI routing.
pub(all) struct ServerTls {
  loader : &CertLoader
  cache : CertCache?
  refresh : CertRefresh
  allow_ktls : Bool
  force_software_tls : Bool
}

///|
/// Resolve SNI lazily without enumerating the source at startup.
pub fn ServerTls::new(
  loader : &CertLoader,
  cache~ : CertCache = CertCache::default(),
  refresh~ : CertRefresh = CertRefresh::default(),
  allow_ktls~ : Bool = true,
  force_software_tls~ : Bool = false,
) -> ServerTls {
  { loader, cache: Some(cache), refresh, allow_ktls, force_software_tls, }
}

///|
/// One certificate loaded before readiness, including for clients without SNI.
pub fn ServerTls::single(
  loader : &CertLoader,
  refresh~ : CertRefresh = CertRefresh::default(),
  allow_ktls~ : Bool = true,
  force_software_tls~ : Bool = false,
) -> ServerTls {
  { loader, cache: None, refresh, allow_ktls, force_software_tls, }
}

///|
/// Local files are checked once per minute by default, outside the handshake.
pub fn ServerTls::files(
  cert : String,
  key : String,
  refresh~ : CertRefresh = { ..CertRefresh::default(), check_interval_s: 60, },
  allow_ktls~ : Bool = true,
  force_software_tls~ : Bool = false,
) -> ServerTls {
  ServerTls::single(
    FileLoader::{ bundle: CertBundle::files(cert, key), },
    refresh~,
    allow_ktls~,
    force_software_tls~,
  )
}

///|
/// Check at the renewal boundary even when it falls between normal checks.
/// Once inside that window, retry at least halfway to expiry.
fn CertRefresh::delay_ms(
  self : CertRefresh,
  remaining : Int64,
  failed : Bool,
) -> Int32 {
  let mut delay = self.check_interval_s.to_int64()
  let until_renew = remaining - self.renew_before_s.to_int64()
  if until_renew > 0L {
    delay = delay.min(until_renew)
  } else if remaining > 0L {
    delay = delay.min((remaining / 2L).max(1L))
  }
  if failed || until_renew <= 0L {
    delay = delay.min(self.retry_s.to_int64())
  }
  (delay * 1000L).to_int()
}

///|
extern "c" fn advance(span : Int32) -> Int32 = "hio_cert_advance"

///|
/// Assign each resident identity its own stable renewal boundary. With
/// identical expiry dates a shared boundary would re-synchronize workers.
fn CertRefresh::stagger(self : CertRefresh) -> CertRefresh {
  let span = (self.check_interval_s.min(self.renew_before_s) / 10).min(
    2147483647 - self.renew_before_s,
  )
  if span == 0 {
    self
  } else {
    { ..self, renew_before_s: self.renew_before_s + advance(span + 1), }
  }
}

///|
/// Spread checks by up to 10% across hosts and workers. Short deadlines
/// stay exact, and a refresh never runs later than the policy permits.
fn CertRefresh::next_ms(
  self : CertRefresh,
  remaining : Int64,
  failed : Bool,
) -> Int32 {
  let ms = self.delay_ms(remaining, failed)
  // Schedule the boundary once, without repeatedly moving closer to it.
  if ms < 10000 ||
    remaining - self.renew_before_s.to_int64() == (ms / 1000).to_int64() {
    ms
  } else {
    ms - advance(ms / 10)
  }
}

///|
/// One worker-local source of credentials for TLS and QUIC.
pub struct CertStore {
  priv context : ServerContext
  priv names : NameCache?
  priv cfg : ServerTls
  priv mut digest : Bytes?
  priv mut watching : Bool
}

///|
pub fn CertStore::context(self : CertStore) -> ServerContext {
  self.context
}

///|
async fn ServerTls::fetch(
  self : ServerTls,
  host : String,
  current : CertInfo?,
) -> CertBundle? {
  @exec.with_timeout(self.refresh.load_timeout_ms, () => {
    self.loader.load(host, current)
  })
}

///|
async fn CertStore::reload(self : CertStore) -> Unit {
  let current = self.context.cert_info()
  let bundle = self.cfg.fetch("", current)
  let ok = match bundle {
    None => current is Some(_)
    Some(candidate) => {
      if current is Some(info) && candidate.same_pem(self.digest, info) {
        return
      }
      let installed = (candidate.install)(self.context)
      if installed {
        self.digest = candidate.digest
      }
      installed
    }
  }
  guard ok else {
    fail("missing or invalid TLS certificate chain or private key")
  }
}

///|
/// Prepare credentials before making a listener ready.
pub async fn CertStore::open(cfg : ServerTls) -> CertStore {
  let refresh = cfg.refresh
  guard refresh.check_interval_s > 0 &&
    refresh.check_interval_s <= 2147483 &&
    refresh.renew_before_s > 0 &&
    refresh.retry_s > 0 &&
    refresh.load_timeout_ms > 0 else {
    fail("invalid certificate refresh policy")
  }
  if cfg.cache is Some(policy) {
    return {
      context: ServerContext::sni(),
      names: Some(NameCache::new(policy)),
      cfg,
      digest: None,
      watching: false,
    }
  }
  let store = CertStore::{
    context: ServerContext::new(),
    names: None,
    cfg,
    digest: None,
    watching: false,
  }
  store.reload()
  store
}

///|
/// Run in the listener's task group. Never evict working credentials on an
/// unsuccessful refresh. The handshake itself enforces the validity period.
pub async fn CertStore::watch(self : CertStore) -> Unit {
  guard !self.watching else { fail("certificate watcher already running") }
  self.watching = true
  defer {
    self.watching = false
  }
  if self.names is Some(names) {
    return names.watch(self.cfg)
  }
  let refresh = self.cfg.refresh.stagger()
  let mut failed = false
  for ;; {
    let info = self.context.cert_info().unwrap()
    let remaining = info.not_after_s - @time.recent_wall_sec()
    @exec.sleep(refresh.next_ms(remaining, failed))
    failed = try {
      self.reload()
      false
    } catch {
      _ => true
    }
  }
}

///|
priv struct DirectoryLoader {
  root : String
}

///|
impl CertLoader for DirectoryLoader with fn load(self, host, _) {
  // The dns- prefix also avoids Windows device names such as CON.
  guard @tls13.normalize_sni(host) is Some(key) else { return None }
  let dir = "\{self.root}/dns-\{key}"
  Some(CertBundle::files("\{dir}/fullchain.pem", "\{dir}/key.pem"))
}

///|
/// Load local credentials from root/dns-<lowercase SNI> on demand.
pub fn ServerTls::directory(
  root : String,
  cache~ : CertCache = CertCache::default(),
  refresh~ : CertRefresh = { ..CertRefresh::default(), check_interval_s: 60, },
  allow_ktls~ : Bool = true,
  force_software_tls~ : Bool = false,
) -> ServerTls {
  ServerTls::new(
    DirectoryLoader::{ root, },
    cache~,
    refresh~,
    allow_ktls~,
    force_software_tls~,
  )
}
