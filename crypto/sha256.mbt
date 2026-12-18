///|
/// Pure MoonBit SHA-256 (FIPS 180-4), HMAC-SHA-256 (RFC 2104),
/// and PBKDF2-HMAC-SHA-256 (RFC 8018 / SCRAM-SHA-256).

///|
fn rotr32(x : UInt32, r : Int32) -> UInt32 {
  (x >> r) | (x << (32 - r))
}

///|
let sha256_k : ReadOnlyArray[UInt32] = [
  0x428a2f98U, 0x71374491U, 0xb5c0fbcfU, 0xe9b5dba5U, 0x3956c25bU, 0x59f111f1U, 0x923f82a4U,
  0xab1c5ed5U, 0xd807aa98U, 0x12835b01U, 0x243185beU, 0x550c7dc3U, 0x72be5d74U, 0x80deb1feU,
  0x9bdc06a7U, 0xc19bf174U, 0xe49b69c1U, 0xefbe4786U, 0x0fc19dc6U, 0x240ca1ccU, 0x2de92c6fU,
  0x4a7484aaU, 0x5cb0a9dcU, 0x76f988daU, 0x983e5152U, 0xa831c66dU, 0xb00327c8U, 0xbf597fc7U,
  0xc6e00bf3U, 0xd5a79147U, 0x06ca6351U, 0x14292967U, 0x27b70a85U, 0x2e1b2138U, 0x4d2c6dfcU,
  0x53380d13U, 0x650a7354U, 0x766a0abbU, 0x81c2c92eU, 0x92722c85U, 0xa2bfe8a1U, 0xa81a664bU,
  0xc24b8b70U, 0xc76c51a3U, 0xd192e819U, 0xd6990624U, 0xf40e3585U, 0x106aa070U, 0x19a4c116U,
  0x1e376c08U, 0x2748774cU, 0x34b0bcb5U, 0x391c0cb3U, 0x4ed8aa4aU, 0x5b9cca4fU, 0x682e6ff3U,
  0x748f82eeU, 0x78a5636fU, 0x84c87814U, 0x8cc70208U, 0x90befffaU, 0xa4506cebU, 0xbef9a3f7U,
  0xc67178f2U,
]

///|
fn sha256_reset_state(state : FixedArray[UInt32]) -> Unit {
  state.unsafe_set(0, 0x6a09e667U)
  state.unsafe_set(1, 0xbb67ae85U)
  state.unsafe_set(2, 0x3c6ef372U)
  state.unsafe_set(3, 0xa54ff53aU)
  state.unsafe_set(4, 0x510e527fU)
  state.unsafe_set(5, 0x9b05688cU)
  state.unsafe_set(6, 0x1f83d9abU)
  state.unsafe_set(7, 0x5be0cd19U)
}

///|
fn sha256_compress_block(
  state : FixedArray[UInt32],
  raw : Bytes,
  base : Int32,
  w : FixedArray[UInt32],
) -> Unit {
  for i in 0..<16 {
    w.unsafe_set(i, raw.unsafe_read_uint32_be(base + i * 4))
  }
  for i in 16..<64 {
    let w15 = w.unsafe_get(i - 15)
    let w2 = w.unsafe_get(i - 2)
    let s0 = rotr32(w15, 7) ^ rotr32(w15, 18) ^ (w15 >> 3)
    let s1 = rotr32(w2, 17) ^ rotr32(w2, 19) ^ (w2 >> 10)
    w.unsafe_set(i, w.unsafe_get(i - 16) + s0 + w.unsafe_get(i - 7) + s1)
  }
  let mut a = state.unsafe_get(0)
  let mut b = state.unsafe_get(1)
  let mut c = state.unsafe_get(2)
  let mut d = state.unsafe_get(3)
  let mut e = state.unsafe_get(4)
  let mut f = state.unsafe_get(5)
  let mut g = state.unsafe_get(6)
  let mut h = state.unsafe_get(7)
  for i in 0..<64 {
    let s1 = rotr32(e, 6) ^ rotr32(e, 11) ^ rotr32(e, 25)
    let ch = (e & f) ^ (e.lnot() & g)
    let temp1 = h + s1 + ch + sha256_k[i] + w.unsafe_get(i)
    let s0 = rotr32(a, 2) ^ rotr32(a, 13) ^ rotr32(a, 22)
    let maj = (a & b) ^ (a & c) ^ (b & c)
    let temp2 = s0 + maj
    h = g
    g = f
    f = e
    e = d + temp1
    d = c
    c = b
    b = a
    a = temp1 + temp2
  }
  state.unsafe_set(0, state.unsafe_get(0) + a)
  state.unsafe_set(1, state.unsafe_get(1) + b)
  state.unsafe_set(2, state.unsafe_get(2) + c)
  state.unsafe_set(3, state.unsafe_get(3) + d)
  state.unsafe_set(4, state.unsafe_get(4) + e)
  state.unsafe_set(5, state.unsafe_get(5) + f)
  state.unsafe_set(6, state.unsafe_get(6) + g)
  state.unsafe_set(7, state.unsafe_get(7) + h)
}

///|
fn sha256_feed_and_pad(
  state : FixedArray[UInt32],
  data : BytesView,
  prefix_bytes : Int32,
  scratch : FixedArray[Byte],
  w : FixedArray[UInt32],
) -> Unit {
  let raw = data.data()
  let start = data.start_offset()
  let len = data.length()
  let mut pos = 0
  while len - pos >= 64 {
    sha256_compress_block(state, raw, start + pos, w)
    pos += 64
  }
  let rem = len - pos
  let scratch_bytes = scratch.unsafe_reinterpret_as_bytes()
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
    sha256_compress_block(state, scratch_bytes, 0, w)
    idx = 0
  }
  while idx < 56 {
    scratch.unsafe_set(idx, b'\x00')
    idx += 1
  }
  let bit_len = (prefix_bytes.to_uint64() + len.to_uint64()) * 8UL
  scratch.unsafe_write_uint64_be(56, bit_len)
  sha256_compress_block(state, scratch_bytes, 0, w)
}

///|
fn sha256_state_to_fixed(
  state : FixedArray[UInt32],
  out : FixedArray[Byte],
) -> Unit {
  for i in 0..<8 {
    out.unsafe_write_uint32_be(i * 4, state.unsafe_get(i))
  }
}

///|
/// Compute the 32-byte SHA-256 digest of `data`.
pub fn sha256(data : BytesView) -> Bytes {
  let state = FixedArray::make(8, 0U)
  sha256_reset_state(state)
  let scratch = FixedArray::make(64, b'\x00')
  let w = FixedArray::make(64, 0U)
  sha256_feed_and_pad(state, data, 0, scratch, w)
  let out = FixedArray::make(32, b'\x00')
  sha256_state_to_fixed(state, out)
  out.unsafe_reinterpret_as_bytes()
}

///|
/// Compute lowercase hex-encoded SHA-256 digest of `data`.
pub fn sha256_hex(data : BytesView) -> String {
  hex_encode(sha256(data))
}

///|
fn prepare_hmac_key_pads(
  key : BytesView,
  ipad_state : FixedArray[UInt32],
  opad_state : FixedArray[UInt32],
  scratch : FixedArray[Byte],
  w : FixedArray[UInt32],
) -> Unit {
  let key_block = FixedArray::make(64, b'\x00')
  if key.length() > 64 {
    sha256_reset_state(ipad_state)
    sha256_feed_and_pad(ipad_state, key, 0, scratch, w)
    sha256_state_to_fixed(ipad_state, key_block)
  } else if key.length() > 0 {
    key_block.blit_from_bytes(0, key.data(), key.start_offset(), key.length())
  }
  for i in 0..<64 {
    scratch.unsafe_set(i, key_block.unsafe_get(i) ^ b'\x36')
  }
  sha256_reset_state(ipad_state)
  sha256_compress_block(ipad_state, scratch.unsafe_reinterpret_as_bytes(), 0, w)
  for i in 0..<64 {
    scratch.unsafe_set(i, key_block.unsafe_get(i) ^ b'\x5c')
  }
  sha256_reset_state(opad_state)
  sha256_compress_block(opad_state, scratch.unsafe_reinterpret_as_bytes(), 0, w)
}

///|
fn init_padded_32byte_hmac_block(block : FixedArray[Byte]) -> Unit {
  for i in 33..<64 {
    block.unsafe_set(i, b'\x00')
  }
  block.unsafe_set(32, b'\x80')
  block.unsafe_set(62, b'\x03')
  block.unsafe_set(63, b'\x00')
}

///|
/// Compute 32-byte HMAC-SHA-256(key, data).
pub fn hmac_sha256(key : BytesView, data : BytesView) -> Bytes {
  let st = FixedArray::make(8, 0U)
  let opad_st = FixedArray::make(8, 0U)
  let scratch = FixedArray::make(64, b'\x00')
  let w = FixedArray::make(64, 0U)
  prepare_hmac_key_pads(key, st, opad_st, scratch, w)
  sha256_feed_and_pad(st, data, 64, scratch, w)
  sha256_state_to_fixed(st, scratch)
  init_padded_32byte_hmac_block(scratch)
  sha256_compress_block(opad_st, scratch.unsafe_reinterpret_as_bytes(), 0, w)
  let out = FixedArray::make(32, b'\x00')
  sha256_state_to_fixed(opad_st, out)
  out.unsafe_reinterpret_as_bytes()
}

///|
/// Derive a key using PBKDF2-HMAC-SHA-256.
pub fn pbkdf2_hmac_sha256(
  password : BytesView,
  salt : BytesView,
  iterations : Int32,
  dk_len~ : Int32 = 32,
) -> Bytes {
  if iterations <= 0 || dk_len <= 0 {
    return b""
  }
  let ipad_mid = FixedArray::make(8, 0U)
  let opad_mid = FixedArray::make(8, 0U)
  let scratch = FixedArray::make(64, b'\x00')
  let w = FixedArray::make(64, 0U)
  prepare_hmac_key_pads(password, ipad_mid, opad_mid, scratch, w)
  let msg_block = FixedArray::make(64, b'\x00')
  init_padded_32byte_hmac_block(msg_block)
  let msg_bytes = msg_block.unsafe_reinterpret_as_bytes()
  let st = FixedArray::make(8, 0U)
  let acc = FixedArray::make(32, b'\x00')
  let salt_be_len = salt.length() + 4
  let salt_plus_idx = FixedArray::make(salt_be_len, b'\x00')
  if salt.length() > 0 {
    salt_plus_idx.blit_from_bytes(
      0,
      salt.data(),
      salt.start_offset(),
      salt.length(),
    )
  }
  let salt_plus_view = salt_plus_idx.unsafe_reinterpret_as_bytes()[:]
  let out = FixedArray::make(dk_len, b'\x00')
  let mut out_off = 0
  let blocks = (dk_len + 31) / 32
  for block_idx in 1..<=blocks {
    salt_plus_idx.unsafe_write_uint32_be(
      salt.length(),
      block_idx.reinterpret_as_uint(),
    )
    st.unsafe_blit(0, ipad_mid, 0, 8)
    sha256_feed_and_pad(st, salt_plus_view, 64, scratch, w)
    sha256_state_to_fixed(st, msg_block)
    st.unsafe_blit(0, opad_mid, 0, 8)
    sha256_compress_block(st, msg_bytes, 0, w)
    sha256_state_to_fixed(st, msg_block)
    acc.unsafe_blit(0, msg_block, 0, 32)
    for _ in 1..<iterations {
      st.unsafe_blit(0, ipad_mid, 0, 8)
      sha256_compress_block(st, msg_bytes, 0, w)
      sha256_state_to_fixed(st, msg_block)
      st.unsafe_blit(0, opad_mid, 0, 8)
      sha256_compress_block(st, msg_bytes, 0, w)
      sha256_state_to_fixed(st, msg_block)
      for j in 0..<32 {
        acc.unsafe_set(j, acc.unsafe_get(j) ^ msg_block.unsafe_get(j))
      }
    }
    let need = dk_len - out_off
    let take = if need < 32 { need } else { 32 }
    out.unsafe_blit(out_off, acc, 0, take)
    out_off += take
  }
  out.unsafe_reinterpret_as_bytes()
}
