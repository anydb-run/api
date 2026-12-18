///|
/// Common validity window of the supplied certificate chain, Unix seconds.
pub(all) struct CertInfo {
  not_before_s : Int64
  not_after_s : Int64
}

///|
#borrow(ctx, host)
extern "c" fn matches_name(ctx : ServerContext, host : Bytes) -> Bool = "tls13_matches_name"

///|
/// Check a concrete DNS name or IP address against the loaded leaf's SAN.
/// Wildcards cover one DNS label. This does not verify the trust chain.
pub fn ServerContext::matches_name(self : ServerContext, host : String) -> Bool {
  !host.contains("\u0000") && matches_name(self, cstr(host))
}

///|
#borrow(ctx)
extern "c" fn not_before(ctx : ServerContext) -> Int64 = "tls13_not_before"

///|
#borrow(ctx)
extern "c" fn not_after(ctx : ServerContext) -> Int64 = "tls13_not_after"

///|
/// Retain the expiry for renewal even when the certificate has expired.
pub fn ServerContext::cert_info(self : ServerContext) -> CertInfo? {
  let end = not_after(self)
  if end == 0L {
    None
  } else {
    Some({ not_before_s: not_before(self), not_after_s: end, })
  }
}

///|
#borrow(ctx, cert, key)
extern "c" fn install_files(
  ctx : ServerContext,
  cert : Bytes,
  key : Bytes,
) -> Bool = "tls13_load_files"

///|
/// Check the two files and replace the current identity only on success.
pub fn ServerContext::load_files(
  self : ServerContext,
  cert : String,
  key : String,
) -> Bool {
  !cert.contains("\u0000") &&
  !key.contains("\u0000") &&
  install_files(self, cstr(cert), cstr(key))
}

///|
#borrow(ctx, cert, key)
extern "c" fn same_files(
  ctx : ServerContext,
  cert : Bytes,
  key : Bytes,
) -> Bool = "tls13_same_files"

///|
/// Skip preparing a replacement when both local files are unchanged.
pub fn ServerContext::same_files(
  self : ServerContext,
  cert : String,
  key : String,
) -> Bool {
  !cert.contains("\u0000") &&
  !key.contains("\u0000") &&
  same_files(self, cstr(cert), cstr(key))
}

///|
#borrow(ctx, chain, key)
extern "c" fn install_pem(
  ctx : ServerContext,
  chain : Bytes,
  cn : Int32,
  key : Bytes,
  kn : Int32,
) -> Bool = "tls13_load_pem"

///|
/// Load an in-memory PEM certificate chain and its matching P-256 private key.
pub fn ServerContext::load_pem(
  self : ServerContext,
  chain : Bytes,
  key : Bytes,
) -> Bool {
  install_pem(self, chain, chain.length(), key, key.length())
}
