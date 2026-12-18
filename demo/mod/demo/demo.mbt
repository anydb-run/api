///|
/// Business errors of the `demo` module.
pub suberror DemoErr {
  /// Input string was empty after trimming.
  EmptyTitle
  /// Requested item was not found.
  NotFound
}

///|
/// Per-request UID lookup counter attribute key populated by `demo/mw`.
pub let uid_lookup_key : @base.AttrKey[Ref[UInt32]] = @base.AttrKey()

///|
/// Echo `msg` and the sum of `nums`.
pub fn echo(msg : String, nums : Array[UInt32]) -> (String, UInt32) {
  let mut sum = 0U
  for n in nums {
    sum += n
  }
  (msg, sum)
}

///|
/// Report the device cookie base64 id and resolved client IP.
pub fn who(
  device : @core.Ext[@cookie.DeviceId],
  ip : @core.Ext[@core.ClientIp],
) -> (String, String) {
  (device.inner().to_base64(), ip.inner().to_string())
}

///|
/// Extract optional guest user id (`0` when unauthenticated).
pub fn guest_info(uid : @core.Ext[@cookie.GuestUid]) -> UInt64 {
  uid.inner().val()
}

///|
/// Extract authenticated user id (fails with `NeedSignin` when guest).
pub fn user_info(uid : @core.Ext[@cookie.Uid]) -> UInt64 {
  uid.inner().val()
}

///|
/// Return how many times `CookieI`'s UID resolver ran in this HTTP batch.
pub fn uid_lookup_count(ctx : @core.Ctx) -> UInt32 {
  match ctx.attrs().get(uid_lookup_key) {
    Some(r) => r.val
    None => 0U
  }
}

///|
/// Store a session cookie in the response head and greet `name`.
pub fn login(cookie : @core.SetCookie, name : String) -> String {
  cookie.set_max("sid", name)
  "hello, " + name
}

///|
/// Stream `steps` counter values, sleeping `ms` between items.
pub async fn progress(
  tx : @core.StreamTx[UInt32],
  steps : UInt32,
  ms : UInt32,
) -> Unit {
  for idx in 0U..<steps {
    if !tx.send(idx) {
      break
    }
    if ms > 0U {
      @exec.sleep(ms.reinterpret_as_int())
    }
  }
}

///|
/// Validate `title`, raising `DemoErr` on invalid inputs.
pub fn check_title(title : String) -> String raise DemoErr {
  let trimmed = title.trim().to_owned()
  if trimmed.is_empty() {
    raise EmptyTitle
  }
  if trimmed == "missing" {
    raise NotFound
  }
  trimmed
}

///|
/// Perform a captcha-protected action.
pub fn secret_action(
  _cap : @core.Ext[@captcha.Captcha],
  tag : String,
) -> String raise DemoErr {
  let trimmed = tag.trim().to_owned()
  if trimmed.is_empty() {
    raise EmptyTitle
  }
  "ok:" + trimmed
}
