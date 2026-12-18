///|
priv struct PrngState {
  mut s : UInt64
}

///|
let fallback_prng : PrngState = { s: 0x9e3779b97f4a7c15UL, }

///|
fn next_u64() -> UInt64 {
  let mut x = fallback_prng.s
  x = x ^ (x >> 12)
  x = x ^ (x << 25)
  x = x ^ (x >> 27)
  fallback_prng.s = x
  x * 0x2545F4914F6CDD1DUL
}

///|
/// Return whether this backend provides a cryptographic RNG.
pub fn is_csprng() -> Bool {
  false
}

///|
/// Return `len` pseudo-random fallback bytes when no host CSPRNG hook is installed.
pub fn random_bytes(len : Int32) -> Bytes {
  let buf = FixedArray::make(len, b'\x00')
  let mut i = 0
  while i < len {
    let mut v = next_u64()
    for _ in 0..<8 {
      if i >= len {
        break
      }
      buf[i] = (v & 0xffUL).to_byte()
      v = v >> 8
      i += 1
    }
  }
  buf.unsafe_reinterpret_as_bytes()
}
