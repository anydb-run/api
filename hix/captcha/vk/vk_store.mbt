///|
/// Redis / Valkey-backed `@cap_core.Store` for stateless multi-instance and Cloudflare Workers deployments.
pub struct VkCaptchaStore[E] {
  priv exec : E
  priv prefix : String
}

///|
/// Create a `VkCaptchaStore` using `exec` (e.g., `@vk.VkClient` or `@vk.VkPeerClient`)
/// and an optional key prefix (default `"cap:"`).
pub fn[E] VkCaptchaStore::VkCaptchaStore(
  exec : E,
  prefix~ : String = "cap:",
) -> VkCaptchaStore[E] {
  { exec, prefix, }
}

///|
fn[E] VkCaptchaStore::key_for(self : VkCaptchaStore[E], seed : Bytes) -> String {
  self.prefix + @crypto.hex_encode(seed)
}

///|
pub impl[E : @vk_client.Executor] @cap_core.Store for VkCaptchaStore[E] with fn put(
  self,
  seed,
  ttl_s~,
) {
  let key = self.key_for(seed)
  let _ = @vk_client.set_ok(self.exec, key, "1", ex=Some(ttl_s.to_int64())) catch {
    err => raise StoreError(err.message())
  }
}

///|
pub impl[E : @vk_client.Executor] @cap_core.Store for VkCaptchaStore[E] with fn del(
  self,
  seed,
) {
  let key = self.key_for(seed)
  @vk_client.del_one(self.exec, key) catch {
    err => raise StoreError(err.message())
  }
}
