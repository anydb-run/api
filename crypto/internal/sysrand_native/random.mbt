///|
/// Return whether this backend provides a cryptographic RNG.
pub fn is_csprng() -> Bool {
  true
}

///|
/// Return `len` OS random bytes via `anydb/api/crypto/native`.
pub fn random_bytes(len : Int32) -> Bytes {
  let buf = FixedArray::make(len, b'\x00')
  if !@native.random_bytes(buf, len) {
    abort("failed to read OS random bytes")
  }
  buf.unsafe_reinterpret_as_bytes()
}
