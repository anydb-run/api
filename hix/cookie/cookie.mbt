///|
/// Default device cookie name.
pub const DEFAULT_COOKIE_NAME : String = "i"

///|
/// Byte length of the random device identifier.
pub const DEVICE_ID_LEN : Int32 = 16

///|
/// Default renewal interval in seconds (rounded up to 12 days).
pub const DEFAULT_RENEW_SEC : UInt32 = 999_999U

///|
/// Browser cookie lifetime ceiling (400 days in seconds).
pub const MAX_AGE_SEC : Int32 = 34560000

///|
const VALUE_B64_LEN : Int32 = 26

///|
const SEC_PER_DAY : UInt64 = 86_400UL

///|
const MS_PER_DAY : Int64 = 86_400_000L

///|
fn renew_day_cnt(sec : UInt32) -> Int32 {
  ((sec.to_uint64() + SEC_PER_DAY - 1UL) / SEC_PER_DAY).to_int()
}

///|
fn needs_renew(issued : Int32, now_day : Int32, renew_day : Int32) -> Bool {
  let i = issued.to_int64()
  let n = now_day.to_int64()
  let r = if renew_day < 0 { 0L } else { renew_day.to_int64() }
  i > n + r || n - i >= r
}

///|
/// Device identity extracted from the `i` cookie (or freshly generated on first visit).
#derive(Eq, Debug)
pub struct DeviceId {
  priv bin : Bytes
  priv is_new : Bool
  priv renewed : Bool
}

///|
/// Return the raw 16-byte device identifier.
pub fn DeviceId::to_bytes(self : DeviceId) -> Bytes {
  self.bin
}

///|
/// Return the 22-character unpadded base64url prefix usable as a stable edge routing key.
pub fn DeviceId::to_base64(self : DeviceId) -> String {
  b64url_encode(self.bin)
}

///|
/// Return whether this device cookie was freshly generated on this request.
pub fn DeviceId::is_new(self : DeviceId) -> Bool {
  self.is_new
}

///|
/// Return whether an existing device cookie was renewed on this request.
pub fn DeviceId::is_renewed(self : DeviceId) -> Bool {
  self.renewed
}

///|
/// Authenticated user identifier (`> 0`). Unauthenticated requests fail with `NeedSignin`.
#derive(Eq, Debug)
pub struct Uid {
  val : UInt64
}

///|
/// Return the non-zero authenticated user id.
pub fn Uid::val(self : Uid) -> UInt64 {
  self.val
}

///|
/// Optional user identifier allowing guest callers (`0`).
#derive(Eq, Debug)
pub struct GuestUid {
  val : UInt64
}

///|
/// Return the user id, or `0` for unauthenticated guests.
pub fn GuestUid::val(self : GuestUid) -> UInt64 {
  self.val
}

///|
priv struct CookieConfig {
  device_key : @base.AttrKey[DeviceId]
  lookup_key : @base.AttrKey[
    async (DeviceId, String, @srv.Request) -> UInt64 raise @core.StatusError,
  ]
  ext_guest_uid : @core.ExtKey[UInt64]
  ext_device : @core.ExtKey[DeviceId]
  ext_guest : @core.ExtKey[GuestUid]
  ext_uid : @core.ExtKey[Uid]
}

///|
let cookie_cfg : CookieConfig = {
  device_key: AttrKey(),
  lookup_key: AttrKey(),
  ext_guest_uid: ExtKey(),
  ext_device: ExtKey(),
  ext_guest: ExtKey(),
  ext_uid: ExtKey(),
}

///|
fn generated_device() -> DeviceId {
  { bin: @crypto.random_bytes(DEVICE_ID_LEN), is_new: true, renewed: false, }
}

///|
fn b64url_char(v : Int32) -> Char {
  let n = v & 63
  if n < 26 {
    (65 + n).to_byte().to_char()
  } else if n < 52 {
    (71 + n).to_byte().to_char()
  } else if n < 62 {
    (n - 4).to_byte().to_char()
  } else if n == 62 {
    '-'
  } else {
    '_'
  }
}

///|
fn b64url_val(c : Int32) -> Int32 {
  if c >= 65 && c <= 90 {
    c - 65
  } else if c >= 97 && c <= 122 {
    c - 71
  } else if c >= 48 && c <= 57 {
    c + 4
  } else if c == 45 {
    62
  } else if c == 95 {
    63
  } else {
    -1
  }
}

///|
fn encode_cookie_val(id_bytes : Bytes, day : Int32) -> String {
  let d = if day < 0 {
    0
  } else if day > 0x00FF_FFFF {
    0x00FF_FFFF
  } else {
    day
  }
  let sb = StringBuilder(capacity=VALUE_B64_LEN)
  sb.write_string(b64url_encode(id_bytes))
  sb.write_char(b64url_char(d >> 18))
  sb.write_char(b64url_char(d >> 12))
  sb.write_char(b64url_char(d >> 6))
  sb.write_char(b64url_char(d))
  sb.to_string()
}

///|
fn decode_cookie_val(raw : StringView) -> (Bytes, Int32)? {
  if raw.length() != VALUE_B64_LEN {
    return None
  }
  let id_bytes = match b64url_decode(raw[:22]) {
    Some(b) if b.length() == DEVICE_ID_LEN => b
    _ => return None
  }
  let d0 = b64url_val(raw.unsafe_get(22).to_int())
  let d1 = b64url_val(raw.unsafe_get(23).to_int())
  let d2 = b64url_val(raw.unsafe_get(24).to_int())
  let d3 = b64url_val(raw.unsafe_get(25).to_int())
  if (d0 | d1 | d2 | d3) < 0 {
    return None
  }
  let day = (d0 << 18) | (d1 << 12) | (d2 << 6) | d3
  Some((id_bytes, day))
}

///|
fn device_from_headers(
  headers : @base.Headers,
  name : StringView,
  renew_days : Int32,
  today : Int32,
) -> DeviceId {
  let mut found : DeviceId? = None
  for pair in headers.entries() {
    if @base.ascii_eq_ignore_case(pair.0, "cookie") {
      @base.cookie_iter_in_header(pair.1, name, val => {
        if decode_cookie_val(val) is Some((bin, issue_day)) {
          found = Some({
            bin,
            is_new: false,
            renewed: needs_renew(issue_day, today, renew_days),
          })
          true
        } else {
          false
        }
      })
      if found is Some(dev) {
        return dev
      }
    }
  }
  generated_device()
}

///|
/// Device cookie (`i`) middleware issuing/renewing a 26-char `HttpOnly` cookie
/// and optionally providing an async session-to-uid lookup hook.
pub struct CookieI {
  priv name : String
  priv domain : CookieDomain
  priv secure : Bool
  priv trusted_forwarded_host : Bool
  priv renew_days : Int32
  priv uid_lookup : (async (DeviceId, String, @srv.Request) -> UInt64 raise @core.StatusError)?
  priv now_ms_fn : () -> Int64
}

///|
/// Create a `CookieI` middleware with default settings (`name="i"`, `host_only`, `renew_days=12`).
/// For automatic eTLD+1 domain sharing across subdomains, pass `.with_domain(@cookie_psl.auto_tld())`.
pub fn CookieI::CookieI() -> CookieI {
  {
    name: DEFAULT_COOKIE_NAME,
    domain: CookieDomain::host_only(),
    secure: true,
    trusted_forwarded_host: false,
    renew_days: renew_day_cnt(DEFAULT_RENEW_SEC),
    uid_lookup: None,
    now_ms_fn: () => @time.recent_wall_ms(),
  }
}

///|
/// Create a `CookieI` middleware with default cookie settings and a lazy async `(DeviceId, host) -> UInt64` uid resolver.
pub fn CookieI::uid(
  lookup : async (DeviceId, String) -> UInt64 raise @core.StatusError,
) -> CookieI {
  CookieI().with_uid_lookup(lookup)
}

///|
/// Create a `CookieI` middleware with default cookie settings and a lazy async `(DeviceId, host, Request) -> UInt64` uid resolver.
pub fn CookieI::uid_head(
  lookup : async (DeviceId, String, @srv.Request) -> UInt64 raise @core.StatusError,
) -> CookieI {
  CookieI().with_uid_head(lookup)
}

///|
/// Override the cookie name (default `"i"`), validating RFC 9110 token syntax.
pub fn CookieI::with_name(
  self : CookieI,
  name : String,
) -> CookieI raise CookieError {
  if !@base.is_token(name) {
    raise BadName
  }
  { ..self, name, }
}

///|
/// Set the cookie `Domain` policy.
pub fn CookieI::with_domain(self : CookieI, domain : CookieDomain) -> CookieI {
  { ..self, domain, }
}

///|
/// Set whether the `Secure` attribute is emitted.
pub fn CookieI::with_secure(self : CookieI, secure : Bool) -> CookieI {
  { ..self, secure, }
}

///|
/// Set whether custom/PSL domain policies trust a single `X-Forwarded-Host` header (default `false`).
pub fn CookieI::with_trusted_forwarded_host(
  self : CookieI,
  trusted_forwarded_host : Bool,
) -> CookieI {
  { ..self, trusted_forwarded_host, }
}

///|
/// Set the renewal interval in seconds (rounded up to whole days; `0` renews on every request).
pub fn CookieI::with_renew_sec(self : CookieI, sec : UInt32) -> CookieI {
  { ..self, renew_days: renew_day_cnt(sec), }
}

///|
/// Set the renewal interval in days (default `12`).
pub fn CookieI::with_renew_days(self : CookieI, renew_days : Int32) -> CookieI {
  { ..self, renew_days, }
}

///|
/// Attach an async `(DeviceId, host) -> UInt64` session resolver (`0` = guest).
pub fn CookieI::with_uid_lookup(
  self : CookieI,
  lookup : async (DeviceId, String) -> UInt64 raise @core.StatusError,
) -> CookieI {
  { ..self, uid_lookup: Some((dev, host, _req) => lookup(dev, host)), }
}

///|
/// Attach an async `(DeviceId, host, Request) -> UInt64` session resolver (`0` = guest).
pub fn CookieI::with_uid_head(
  self : CookieI,
  lookup : async (DeviceId, String, @srv.Request) -> UInt64 raise @core.StatusError,
) -> CookieI {
  { ..self, uid_lookup: Some(lookup), }
}

///|
/// Override the wall clock source (useful for deterministic renewal tests).
pub fn CookieI::with_clock(self : CookieI, now_ms_fn : () -> Int64) -> CookieI {
  { ..self, now_ms_fn, }
}

///|
pub impl @srv.Layer for CookieI with fn wrap(self, next) {
  @srv.FnService((req, sink) => {
    let today = ((self.now_ms_fn)() / MS_PER_DAY).to_int()
    let dev = device_from_headers(
      req.headers,
      self.name,
      self.renew_days,
      today,
    )
    req.attrs.set(cookie_cfg.device_key, dev)
    match self.uid_lookup {
      Some(lookup) => req.attrs.set(cookie_cfg.lookup_key, lookup)
      None => req.attrs.remove(cookie_cfg.lookup_key)
    }
    if dev.is_new || dev.renewed {
      let val = encode_cookie_val(dev.bin, today)
      let domain = self.domain.resolve(
        req,
        trusted_forwarded_host=self.trusted_forwarded_host,
      )
      let attr : @base.CookieAttr = {
        ..CookieAttr(self.name, val),
        domain,
        max_age: Some(MAX_AGE_SEC),
        secure: self.secure,
      }
      let set_cookie_val = attr.to_header_value()
      let wrapped = @srv.HeadHookSink(sink, (_, headers) => {
        headers.append("Set-Cookie", set_cookie_val)
      })
      next.handle(req, wrapped)
    } else {
      next.handle(req, sink)
    }
  })
}

///|
pub extend CookieI with @srv.Layer::{wrap}

///|
/// Extract the `DeviceId` for the current batch (cached per request; generates a fresh id if `CookieI` is not mounted).
pub fn extract_device(ctx : @core.Ctx) -> DeviceId {
  match ctx.attrs().get(cookie_cfg.device_key) {
    Some(dev) => dev
    None => {
      let dev = generated_device()
      ctx.attrs().set(cookie_cfg.device_key, dev)
      dev
    }
  }
}

///|
/// Extract the `GuestUid` (`0` when unauthenticated), cached once per batch across `Uid` and `GuestUid`.
pub async fn extract_guest_uid(
  ctx : @core.Ctx,
) -> GuestUid raise @core.StatusError {
  let raw_uid = ctx.extract(cookie_cfg.ext_guest_uid, c => {
    let lookup = match c.attrs().get(cookie_cfg.lookup_key) {
      Some(f) => f
      None => raise Status(Internal, b"")
    }
    let host = match request_host(c.request()) {
      Some(h) => h
      None => raise Status(ArgsInvalid, b"")
    }
    let dev = extract_device(c)
    lookup(dev, host, c.request())
  })
  { val: raw_uid, }
}

///|
/// Extract an authenticated `Uid`, failing the call with `NeedSignin` if the lookup returns `0`.
pub async fn extract_uid(ctx : @core.Ctx) -> Uid raise @core.StatusError {
  let guest = extract_guest_uid(ctx)
  if guest.val == 0UL {
    raise Status(NeedSignin, b"")
  }
  { val: guest.val, }
}

///|
pub impl @core.Extract for DeviceId with fn ext_key() {
  cookie_cfg.ext_device
}

///|
pub impl @core.Extract for DeviceId with fn from_ctx(ctx) {
  extract_device(ctx)
}

///|
pub impl @core.Extract for GuestUid with fn ext_key() {
  cookie_cfg.ext_guest
}

///|
pub impl @core.Extract for GuestUid with fn from_ctx(ctx) {
  extract_guest_uid(ctx)
}

///|
pub impl @core.Extract for Uid with fn ext_key() {
  cookie_cfg.ext_uid
}

///|
pub impl @core.Extract for Uid with fn from_ctx(ctx) {
  extract_uid(ctx)
}
