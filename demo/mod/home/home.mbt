///|
pub const STATE_FOUND : Byte = b'\x00'

///|
pub const STATE_NOT_CONFIGURED : Byte = b'\x01'

///|
pub const STATE_UNAVAILABLE : Byte = b'\x02'

///|
/// Query PostgreSQL and Valkey versions concurrently, returning `(pg_state, pg_ver, vk_state, vk_ver)`.
pub async fn versions(
  ctx : @core.Ctx,
  timeout_ms : UInt32,
) -> (Byte, String, Byte, String) {
  let limit = timeout_ms.clamp(min=1U, max=5000U).reinterpret_as_int()
  let ((pg_st, pg_ver), (vk_st, vk_ver)) = @exec.join2(
    () => {
      version(ctx.env_get("PG_URL"), limit, url => {
        @pg.with_url(url, db => db.read_only().query_scalar("SELECT version()"))
      })
    },
    () => {
      version(ctx.env_get("VK_URL"), limit, url => {
        @vk.with_url(url, db => Some(@vk.server_version(db)))
      })
    },
  )
  (pg_st, pg_ver, vk_st, vk_ver)
}

///|
/// Keep failures local to each query and driver errors out of the response.
async fn version(
  url : String?,
  limit : Int32,
  query : async (String) -> String?,
) -> (Byte, String) {
  guard url is Some(url) && !url.trim().is_empty() else {
    return (STATE_NOT_CONFIGURED, "")
  }
  try {
    match @exec.with_timeout(limit, () => query(url)) {
      Some(value) if !value.is_empty() => (STATE_FOUND, value)
      _ => (STATE_UNAVAILABLE, "")
    }
  } catch {
    _ => (STATE_UNAVAILABLE, "")
  }
}
