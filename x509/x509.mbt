///|
/// An immutable root set. Create once per event loop and reuse across peers.
pub type TrustStore

///|
#borrow(path)
extern "c" fn load(path : Bytes, source : Int32) -> TrustStore = "x509_load"

///|
#borrow(store)
extern "c" fn current(store : TrustStore) -> Bool = "x509_current"

///|
#borrow(store)
extern "c" fn count(store : TrustStore) -> Int32 = "x509_count"

///|
/// Number of distinct parsed anchors. None for OS-managed policy.
pub fn TrustStore::root_count(self : TrustStore) -> Int32? {
  let n = count(self)
  if n < 0 {
    None
  } else {
    Some(n)
  }
}

///|
/// Number of entries skipped because their key type or encoding is unsupported.
#borrow(store)
pub extern "c" fn TrustStore::skipped(store : TrustStore) -> Int32 = "x509_skipped"

///|
/// A fail-closed store with no anchors, also usable for isolated tests.
pub let empty : TrustStore = load(b"\x00", 2)

///|
let cached : Ref[TrustStore?] = Ref(None)

///|
/// Native system policy on macOS and Windows. Linux snapshots the system PEM
/// bundle and refreshes it on replacement, keeping active sessions intact.
pub fn TrustStore::system() -> TrustStore? {
  if cached.val is Some(s) && current(s) {
    return Some(s)
  }
  let store = load(b"\x00", 1)
  cached.val = if count(store) == -2 { None } else { Some(store) }
  cached.val
}

///|
/// A private trust domain. Never adds the system roots implicitly.
pub fn TrustStore::from_pem_file(path : String) -> TrustStore? {
  guard path != "" && !path.contains("\u0000") else { return None }
  let store = load(@utf8.encode(path + "\u0000"), 0)
  if count(store) > 0 {
    Some(store)
  } else {
    None
  }
}

///|
#borrow(store, host, wire)
extern "c" fn check(
  store : TrustStore,
  host : Bytes,
  wire : Bytes,
  size : Int32,
) -> Bool = "x509_verify"

///|
/// Verify a leaf-first DER chain against a server DNS name or address.
pub fn TrustStore::verify(
  self : TrustStore,
  host : String,
  chain : ArrayView[Bytes],
) -> Bool {
  guard host != "" &&
    !host.contains("\u0000") &&
    chain.length() >= 1 &&
    chain.length() <= max_chain_length else {
    return false
  }
  let b = Buffer()
  let mut total = 0
  for cert in chain {
    let n = cert.length()
    guard n > 0 && n <= 65536 - total - 5 else { return false }
    b.write_byte((n >> 16).to_byte())
    b.write_byte((n >> 8).to_byte())
    b.write_byte(n.to_byte())
    b.write_bytesview(cert)
    b.write_bytesview(b"\x00\x00")
    total += n + 5
  }
  check(self, @utf8.encode(host + "\u0000"), b.to_bytes(), total)
}

///|
fn init {
  ignore(@primitives.acceleration())
}

///|
extern "c" fn chain_limit() -> Int32 = "x509_chain_limit"

///|
/// Share the C parser limit and keep the native verifier linked even
/// when the only consumer is a server-side TLS stub.
pub let max_chain_length : Int32 = chain_limit()

///|
#borrow(bundle)
extern "c" fn load_pem(bundle : Bytes) -> TrustStore = "x509_pem"

///|
/// Build a private trust store without writing the root bundle to disk.
pub fn TrustStore::from_pem(bundle : String) -> TrustStore? {
  guard bundle.length() <= 1048576 && !bundle.contains("\u0000") else {
    return None
  }
  let store = load_pem(@utf8.encode(bundle + "\u0000"))
  if count(store) > 0 {
    Some(store)
  } else {
    None
  }
}
