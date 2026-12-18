///|
/// Encode `src` bytes as unpadded URL-safe Base64 (RFC 4648 §5).
pub fn b64url_encode(src : BytesView) -> String {
  @crypto.base64url_encode(src)
}

///|
/// Decode an unpadded URL-safe Base64 ASCII string, returning `None` if malformed.
pub fn b64url_decode(src : StringView) -> Bytes? {
  Some(@crypto.base64url_decode(src)) catch {
    _ => None
  }
}
