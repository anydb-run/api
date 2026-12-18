///|
#borrow(out)
extern "c" fn c_random_bytes(out : FixedArray[Byte], len : Int32) -> Int32 = "hio_random_bytes"

///|
/// Fill `out[0..len)` with OS CSPRNG bytes. Returns `true` on success.
pub fn random_bytes(out : FixedArray[Byte], len : Int32) -> Bool {
  if len < 0 || len > out.length() {
    return false
  }
  c_random_bytes(out, len) == 0
}

///|
extern "c" fn accel() -> Int32 = "hio_accel"

///|
let backend : Int32 = accel()

///|
pub fn acceleration() -> String {
  match backend {
    1 => "aes-ni+pclmul"
    2 => "arm-aes+pmull"
    _ => "scalar"
  }
}

///|
#borrow(out, sk, pk)
extern "c" fn exchange(out : FixedArray[Byte], sk : Bytes, pk : Bytes) -> Bool = "hio_x25519"

///|
/// RFC 7748. Reject invalid lengths and an all-zero shared secret.
pub fn x25519(secret : Bytes, peer : Bytes) -> Bytes? {
  guard secret.length() == 32 && peer.length() == 32 else { return None }
  let out = FixedArray::make(32, b'\x00')
  if exchange(out, secret, peer) {
    Some(out.unsafe_reinterpret_as_bytes())
  } else {
    None
  }
}

///|
#borrow(key, iv, aad, data)
extern "c" fn crypt(
  key : Bytes,
  iv : Bytes,
  aad : Bytes,
  n : Int32,
  data : FixedArray[Byte],
  size : Int32,
  open : Bool,
  scalar : Bool,
) -> Bool = "hio_aead"

///|
/// AES-128-GCM. Use a unique 96-bit nonce for every message under a key.
pub fn seal(
  key : Bytes,
  nonce : Bytes,
  aad : Bytes,
  plaintext : BytesView,
) -> Bytes? {
  guard key.length() == 16 &&
    nonce.length() == 12 &&
    plaintext.length() <= 0x7fffffef else {
    return None
  }
  let b = FixedArray::make(plaintext.length() + 16, b'\x00')
  b.blit_from_bytesview(0, plaintext)
  ignore(
    crypt(key, nonce, aad, aad.length(), b, plaintext.length(), false, false),
  )
  Some(b.unsafe_reinterpret_as_bytes())
}

///|
/// Ciphertext includes the 16-byte authentication tag.
pub fn unseal(
  key : Bytes,
  nonce : Bytes,
  aad : Bytes,
  ciphertext : BytesView,
) -> Bytes? {
  guard key.length() == 16 && nonce.length() == 12 && ciphertext.length() >= 16 else {
    return None
  }
  let n = ciphertext.length() - 16
  let b = FixedArray::make(ciphertext.length(), b'\x00')
  b.blit_from_bytesview(0, ciphertext)
  guard crypt(key, nonce, aad, aad.length(), b, n, true, false) else {
    return None
  }
  Some(b.unsafe_reinterpret_as_bytes()[:n].to_owned())
}
