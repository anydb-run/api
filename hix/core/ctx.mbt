///|
priv struct ExtSeq {
  mut next : Int32
}

///|
let ext_seq : ExtSeq = { next: 0, }

///|
/// Typed key for batch-cached extractors in `Ctx` using zero-`unsafe` closures.
pub struct ExtKey[T] {
  priv id : Int32
  priv mut slot : T?
}

///|
/// Allocate a fresh typed extractor key.
pub fn[T] ExtKey::ExtKey() -> ExtKey[T] {
  let id = ext_seq.next
  ext_seq.next = id + 1
  { id, slot: None, }
}

///|
priv struct CacheLoad {
  load : () -> Unit
}

///|
priv enum CacheSlot {
  Pending(@exec.Waiter[Unit])
  Ready(() -> Unit)
  Failed(StatusError)
}

///|
/// Shared per-batch execution context passed to all concurrent RPC calls in one HTTP request.
pub struct Ctx {
  priv req : @srv.Request
  priv extra_li : Array[@wire.CallExtra]
  priv mut resp_headers : @base.Headers?
  priv mut cache : Map[Int32, CacheSlot]?
}

///|
/// Create a `Ctx` for an incoming HTTP request and decoded batch extensions.
pub fn Ctx::Ctx(
  req : @srv.Request,
  extra_li~ : Array[@wire.CallExtra] = [],
  resp_headers? : @base.Headers,
) -> Ctx {
  { req, extra_li, resp_headers, cache: None, }
}

///|
async fn Ctx::extract_raw(
  self : Ctx,
  id : Int32,
  run : async (Ctx) -> CacheLoad raise StatusError,
) -> CacheLoad raise StatusError {
  let cache = match self.cache {
    Some(m) => m
    None => {
      let m : Map[Int32, CacheSlot] = Map([])
      self.cache = Some(m)
      m
    }
  }
  for ;; {
    match cache.get(id) {
      Some(Ready(load)) => return { load, }
      Some(Failed(err)) => raise err
      Some(Pending(waiter)) => {
        waiter.wait() catch {
          _ => raise Status(Internal, b"")
        }
        continue
      }
      None => break
    }
  }
  let waiter : @exec.Waiter[Unit] = @exec.Waiter()
  cache[id] = Pending(waiter)
  let mut settled = false
  defer (if !settled {
    cache.remove(id)
    waiter.resolve(())
  })
  try {
    let cl = run(self)
    settled = true
    cache[id] = Ready(cl.load)
    waiter.resolve(())
    cl
  } catch {
    Status(st, payload) => {
      let err = Status(st, payload)
      settled = true
      cache[id] = Failed(err)
      waiter.resolve(())
      raise err
    }
  }
}

///|
/// Extract a batch-cached value for `key`, running `loader` at most once per batch.
/// Concurrent sub-calls awaiting the first extraction share both success values and errors;
/// if the active loader is cancelled before settling, a waiting caller retries `loader`.
pub async fn[T] Ctx::extract(
  self : Ctx,
  key : ExtKey[T],
  loader : async (Ctx) -> T raise StatusError,
) -> T raise StatusError {
  let cl = self.extract_raw(key.id, async fn(
    ctx,
  ) -> CacheLoad raise StatusError {
    let val = loader(ctx)
    { load: () => key.slot = Some(val), }
  })
  key.slot = None
  (cl.load)()
  let out = key.slot.unwrap()
  key.slot = None
  out
}

///|
/// Trait implemented by types that can be extracted once per batch via `Ext[T]`.
pub(open) trait Extract {
  fn ext_key() -> ExtKey[Self]
  async fn from_ctx(Ctx) -> Self raise StatusError
}

///|
/// Extracted value wrapper injected into RPC handlers declaring `@core.Ext[T]`.
#derive(Eq, Debug)
pub(all) struct Ext[T](T)

///|
/// Return the inner extracted value.
pub fn[T] Ext::inner(self : Ext[T]) -> T {
  self.0
}

///|
/// Extract a batch-cached value of type `T : Extract` from `ctx`.
pub async fn[T : Extract] Ctx::extract_val(self : Ctx) -> T raise StatusError {
  self.extract(T::ext_key(), T::from_ctx)
}

///|
/// Extract an `Ext[T]` wrapper for `T : Extract` from `ctx`.
pub async fn[T : Extract] Ctx::extract_ext(
  self : Ctx,
) -> Ext[T] raise StatusError {
  Ext(self.extract_val())
}

///|
/// Return the underlying HTTP request.
pub fn Ctx::request(self : Ctx) -> @srv.Request {
  self.req
}

///|
/// Look up a request extension payload by its wire `kind` byte.
pub fn Ctx::extra(self : Ctx, kind : Byte) -> Bytes? {
  for item in self.extra_li {
    if item.kind == kind {
      return Some(item.data)
    }
  }
  None
}

///|
/// Return the raw CAPTCHA answer bytes attached to this batch, if any.
pub fn Ctx::captcha_answer(self : Ctx) -> Bytes? {
  self.extra(@wire.EXTRA_CAPTCHA_ANSWER)
}

///|
/// Return the resolved client IP address (via `@mw.RealIp` if mounted, else peer IP).
pub fn Ctx::real_ip(self : Ctx) -> String {
  @mw.real_ip_of(self.req)
}

///|
/// Return the request `Host`.
pub fn Ctx::host(self : Ctx) -> String {
  self.req.host
}

///|
/// Return the incoming HTTP request headers.
pub fn Ctx::headers(self : Ctx) -> @base.Headers {
  self.req.headers
}

///|
/// Return the mutable per-request attribute map populated by HTTP middlewares.
pub fn Ctx::attrs(self : Ctx) -> @base.AttrMap {
  self.req.attrs
}

///|
/// Look up a runtime environment binding string for this request.
pub fn Ctx::env_get(self : Ctx, key : String) -> String? {
  self.req.env_get(key)
}

///|
/// Return the response headers that will be sent once the write-head barrier releases.
pub fn Ctx::resp_headers(self : Ctx) -> @base.Headers {
  match self.resp_headers {
    Some(h) => h
    None => {
      let h = @base.Headers()
      self.resp_headers = Some(h)
      h
    }
  }
}

///|
fn Ctx::finalize_resp_headers(self : Ctx) -> @base.Headers {
  match self.resp_headers {
    None => {
      let h = @base.Headers()
      h.set("Content-Type", "application/octet-stream")
      self.resp_headers = Some(h)
      h
    }
    Some(h) => {
      if !h.has("content-type") {
        h.set("Content-Type", "application/octet-stream")
      }
      h
    }
  }
}

///|
/// Response header writer handle injected into RPC endpoints that declare `SetHeader`.
pub struct SetHeader {
  priv ctx : Ctx
}

///|
/// Create a `SetHeader` handle bound to `ctx`.
pub fn SetHeader::SetHeader(ctx : Ctx) -> SetHeader {
  { ctx, }
}

///|
/// Set (replace) a response header before the response head is sent.
pub fn SetHeader::set(self : SetHeader, name : String, value : String) -> Unit {
  self.ctx.resp_headers().set(name, value)
}

///|
/// Append a response header (e.g., `Set-Cookie`) before the response head is sent.
pub fn SetHeader::append(
  self : SetHeader,
  name : String,
  value : String,
) -> Unit {
  self.ctx.resp_headers().append(name, value)
}

///|
/// Response cookie writer handle injected into RPC endpoints that declare `SetCookie`.
pub struct SetCookie {
  priv ctx : Ctx
}

///|
/// Create a `SetCookie` handle bound to `ctx`.
pub fn SetCookie::SetCookie(ctx : Ctx) -> SetCookie {
  { ctx, }
}

///|
/// Append a `Set-Cookie` header formatted from `attr`.
pub fn SetCookie::set(self : SetCookie, attr : @base.CookieAttr) -> Unit {
  self.ctx.resp_headers().append("Set-Cookie", attr.to_header_value())
}

///|
/// Append a long-lived (`Max-Age=34560000`, `HttpOnly`, `Secure`, `SameSite=Lax`) `Set-Cookie`.
pub fn SetCookie::set_max(
  self : SetCookie,
  name : String,
  value : String,
  domain? : String,
) -> Unit {
  let attr : @base.CookieAttr = {
    ..CookieAttr(name, value),
    domain,
    max_age: Some(34560000),
  }
  self.set(attr)
}

///|
/// Append a deletion `Set-Cookie` (`Max-Age=0`) for `name`.
pub fn SetCookie::del(
  self : SetCookie,
  name : String,
  domain? : String,
) -> Unit {
  let attr : @base.CookieAttr = {
    ..CookieAttr(name, ""),
    domain,
    max_age: Some(0),
  }
  self.set(attr)
}

///|
/// Resolved client IP extractor value (populated by `@mw.RealIp` middleware or peer IP).
#derive(Eq, Debug)
pub struct ClientIp {
  val : String
}

///|
/// Return the resolved client IP string.
pub fn ClientIp::to_string(self : ClientIp) -> String {
  self.val
}

///|
let client_ip_ext_key : ExtKey[ClientIp] = ExtKey()

///|
/// Extract `ClientIp` from `ctx` (uses `@mw.real_ip_of(ctx.req)`).
pub fn extract_client_ip(ctx : Ctx) -> ClientIp {
  { val: @mw.real_ip_of(ctx.req), }
}

///|
pub impl Extract for ClientIp with fn ext_key() {
  client_ip_ext_key
}

///|
pub impl Extract for ClientIp with fn from_ctx(ctx) {
  extract_client_ip(ctx)
}
