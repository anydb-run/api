///|
/// Pure MoonBit SHA-1 (RFC 3174 / FIPS 180-4) used for local Valkey `EVALSHA` script hashing.

///|
fn sha1_rotl32(x : UInt32, r : Int32) -> UInt32 {
  (x << r) | (x >> (32 - r))
}

///|
fn sha1_compress_block(
  state : FixedArray[UInt32],
  raw : Bytes,
  base : Int32,
  w : FixedArray[UInt32],
) -> Unit {
  for i in 0..<16 {
    w.unsafe_set(i, raw.unsafe_read_uint32_be(base + i * 4))
  }
  for i in 16..<80 {
    w.unsafe_set(
      i,
      sha1_rotl32(
        w.unsafe_get(i - 3) ^
        w.unsafe_get(i - 8) ^
        w.unsafe_get(i - 14) ^
        w.unsafe_get(i - 16),
        1,
      ),
    )
  }
  let mut a = state.unsafe_get(0)
  let mut b = state.unsafe_get(1)
  let mut c = state.unsafe_get(2)
  let mut d = state.unsafe_get(3)
  let mut e = state.unsafe_get(4)
  for i in 0..<80 {
    let (f, k) : (UInt32, UInt32) = if i < 20 {
      ((b & c) | (b.lnot() & d), 0x5a827999U)
    } else if i < 40 {
      (b ^ c ^ d, 0x6ed9eba1U)
    } else if i < 60 {
      ((b & c) | (b & d) | (c & d), 0x8f1bbcdcU)
    } else {
      (b ^ c ^ d, 0xca62c1d6U)
    }
    let temp = sha1_rotl32(a, 5) + f + e + k + w.unsafe_get(i)
    e = d
    d = c
    c = sha1_rotl32(b, 30)
    b = a
    a = temp
  }
  state.unsafe_set(0, state.unsafe_get(0) + a)
  state.unsafe_set(1, state.unsafe_get(1) + b)
  state.unsafe_set(2, state.unsafe_get(2) + c)
  state.unsafe_set(3, state.unsafe_get(3) + d)
  state.unsafe_set(4, state.unsafe_get(4) + e)
}

///|
/// Compute the 20-byte SHA-1 digest of `data`.
pub fn sha1(data : BytesView) -> Bytes {
  let state : FixedArray[UInt32] = [
    0x67452301U, 0xefcdab89U, 0x98badcfeU, 0x10325476U, 0xc3d2e1f0U,
  ]
  let scratch = FixedArray::make(64, b'\x00')
  let scratch_bytes = scratch.unsafe_reinterpret_as_bytes()
  let w = FixedArray::make(80, 0U)
  let raw = data.data()
  let start = data.start_offset()
  let len = data.length()
  let mut pos = 0
  while len - pos >= 64 {
    sha1_compress_block(state, raw, start + pos, w)
    pos += 64
  }
  let rem = len - pos
  if rem > 0 {
    scratch.blit_from_bytes(0, raw, start + pos, rem)
  }
  scratch.unsafe_set(rem, b'\x80')
  let mut idx = rem + 1
  if rem >= 56 {
    while idx < 64 {
      scratch.unsafe_set(idx, b'\x00')
      idx += 1
    }
    sha1_compress_block(state, scratch_bytes, 0, w)
    idx = 0
  }
  while idx < 56 {
    scratch.unsafe_set(idx, b'\x00')
    idx += 1
  }
  scratch.unsafe_write_uint64_be(56, len.to_uint64() * 8UL)
  sha1_compress_block(state, scratch_bytes, 0, w)
  let out = FixedArray::make(20, b'\x00')
  for i in 0..<5 {
    out.unsafe_write_uint32_be(i * 4, state.unsafe_get(i))
  }
  out.unsafe_reinterpret_as_bytes()
}

///|
/// Compute lowercase hex-encoded SHA-1 digest of `data`.
pub fn sha1_hex(data : BytesView) -> String {
  hex_encode(sha1(data))
}
