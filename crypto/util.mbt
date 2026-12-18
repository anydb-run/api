///|
let hex_digits : String = "0123456789abcdef"

///|
/// Constant-time byte slice comparison.
pub fn constant_time_eq(a : BytesView, b : BytesView) -> Bool {
  if a.length() != b.length() {
    return false
  }
  let mut diff : Byte = 0
  for i in 0..<a.length() {
    diff = diff | (a[i] ^ b[i])
  }
  diff == 0
}

///|
/// Encode bytes to lowercase hexadecimal string.
pub fn hex_encode(data : BytesView) -> String {
  let sb = StringBuilder(capacity=data.length() * 2)
  for b in data {
    let v = b.to_int()
    sb.write_char(hex_digits[v >> 4].to_int().unsafe_to_char())
    sb.write_char(hex_digits[v & 0x0f].to_int().unsafe_to_char())
  }
  sb.to_string()
}

///|
let b64url_alphabet : FixedArray[Byte] = [
  b'A', b'B', b'C', b'D', b'E', b'F', b'G', b'H', b'I', b'J', b'K', b'L', b'M', b'N',
  b'O', b'P', b'Q', b'R', b'S', b'T', b'U', b'V', b'W', b'X', b'Y', b'Z', b'a', b'b',
  b'c', b'd', b'e', b'f', b'g', b'h', b'i', b'j', b'k', b'l', b'm', b'n', b'o', b'p',
  b'q', b'r', b's', b't', b'u', b'v', b'w', b'x', b'y', b'z', b'0', b'1', b'2', b'3',
  b'4', b'5', b'6', b'7', b'8', b'9', b'-', b'_',
]

///|
let b64url_decode_lut : FixedArray[Int32] = {
  let t = FixedArray::make(128, -1)
  for i in 0..<26 {
    t[65 + i] = i
    t[97 + i] = i + 26
  }
  for i in 0..<10 {
    t[48 + i] = i + 52
  }
  t[45] = 62
  t[95] = 63
  t
}

///|
#inline
fn b64url_val(ch : UInt16) -> Int32 {
  let c = ch.to_int()
  if c >= 128 {
    -1
  } else {
    b64url_decode_lut.unsafe_get(c)
  }
}

///|
#inline
fn hex_nibble(ch : UInt16) -> Int32 {
  let c = ch.to_int()
  if c >= 48 && c <= 57 {
    c - 48
  } else if c >= 97 && c <= 102 {
    c - 87
  } else if c >= 65 && c <= 70 {
    c - 55
  } else {
    -1
  }
}

///|
/// Decode an even-length lowercase or uppercase ASCII hexadecimal string to bytes.
pub fn hex_decode(text : StringView) -> Bytes raise CryptoError {
  let len = text.length()
  if (len & 1) != 0 {
    raise InvalidHex("odd hex string length")
  }
  if len == 0 {
    return b""
  }
  let out_len = len >> 1
  let out = FixedArray::make(out_len, b'\x00')
  for i in 0..<out_len {
    let hi = hex_nibble(text.unsafe_get(i * 2))
    let lo = hex_nibble(text.unsafe_get(i * 2 + 1))
    if (hi | lo) < 0 {
      raise InvalidHex("invalid hex character")
    }
    out.unsafe_set(i, ((hi << 4) | lo).to_byte())
  }
  out.unsafe_reinterpret_as_bytes()
}

///|
/// Encode bytes to standard Base64 with padding.
pub fn base64_encode(data : BytesView) -> String {
  @base64.encode(data)
}

///|
/// Decode standard Base64 string to bytes.
pub fn base64_decode(text : StringView) -> Bytes raise CryptoError {
  @base64.decode(text) catch {
    _ => raise InvalidBase64("invalid base64")
  }
}

///|
/// Encode `data` bytes as unpadded URL-safe Base64 (RFC 4648 §5).
pub fn base64url_encode(data : BytesView) -> String {
  let len = data.length()
  if len == 0 {
    return ""
  }
  let full_triples = len / 3
  let rem = len - full_triples * 3
  let tail_chars = if rem == 0 { 0 } else if rem == 1 { 2 } else { 3 }
  let out_chars = full_triples * 4 + tail_chars
  let out = FixedArray::make(out_chars * 2, b'\x00')
  let alph = b64url_alphabet
  let mut i = 0
  let mut o = 0
  while i + 3 <= len {
    let b0 = data.unsafe_get(i).to_int()
    let b1 = data.unsafe_get(i + 1).to_int()
    let b2 = data.unsafe_get(i + 2).to_int()
    let n = (b0 << 16) | (b1 << 8) | b2
    let c0 = alph.unsafe_get((n >> 18) & 0x3F).to_uint64()
    let c1 = alph.unsafe_get((n >> 12) & 0x3F).to_uint64()
    let c2 = alph.unsafe_get((n >> 6) & 0x3F).to_uint64()
    let c3 = alph.unsafe_get(n & 0x3F).to_uint64()
    out.unsafe_write_uint64_le(o, c0 | (c1 << 16) | (c2 << 32) | (c3 << 48))
    i += 3
    o += 8
  }
  if rem == 1 {
    let b0 = data.unsafe_get(i).to_int()
    out.unsafe_set(o, alph.unsafe_get((b0 >> 2) & 0x3F))
    out.unsafe_set(o + 2, alph.unsafe_get((b0 << 4) & 0x3F))
  } else if rem == 2 {
    let b0 = data.unsafe_get(i).to_int()
    let b1 = data.unsafe_get(i + 1).to_int()
    let n = (b0 << 8) | b1
    out.unsafe_set(o, alph.unsafe_get((n >> 10) & 0x3F))
    out.unsafe_set(o + 2, alph.unsafe_get((n >> 4) & 0x3F))
    out.unsafe_set(o + 4, alph.unsafe_get((n << 2) & 0x3F))
  }
  out.unsafe_reinterpret_as_bytes().to_unchecked_string()
}

///|
/// Decode an unpadded URL-safe Base64 ASCII string (RFC 4648 §5).
pub fn base64url_decode(text : StringView) -> Bytes raise CryptoError {
  let len = text.length()
  if len == 0 {
    return b""
  }
  let quads = len / 4
  let rem = len - quads * 4
  if rem == 1 {
    raise InvalidBase64("invalid base64url length")
  }
  let tail_bytes = if rem == 0 { 0 } else if rem == 2 { 1 } else { 2 }
  let out = FixedArray::make(quads * 3 + tail_bytes, b'\x00')
  let mut i = 0
  let mut o = 0
  while i + 4 <= len {
    let v0 = b64url_val(text.unsafe_get(i))
    let v1 = b64url_val(text.unsafe_get(i + 1))
    let v2 = b64url_val(text.unsafe_get(i + 2))
    let v3 = b64url_val(text.unsafe_get(i + 3))
    if (v0 | v1 | v2 | v3) < 0 {
      raise InvalidBase64("invalid base64url character")
    }
    let n = (v0 << 18) | (v1 << 12) | (v2 << 6) | v3
    out.unsafe_set(o, ((n >> 16) & 0xFF).to_byte())
    out.unsafe_set(o + 1, ((n >> 8) & 0xFF).to_byte())
    out.unsafe_set(o + 2, (n & 0xFF).to_byte())
    i += 4
    o += 3
  }
  if rem == 2 {
    let v0 = b64url_val(text.unsafe_get(i))
    let v1 = b64url_val(text.unsafe_get(i + 1))
    if (v0 | v1) < 0 || (v1 & 0x0F) != 0 {
      raise InvalidBase64("invalid base64url tail")
    }
    out.unsafe_set(o, ((v0 << 2) | (v1 >> 4)).to_byte())
  } else if rem == 3 {
    let v0 = b64url_val(text.unsafe_get(i))
    let v1 = b64url_val(text.unsafe_get(i + 1))
    let v2 = b64url_val(text.unsafe_get(i + 2))
    if (v0 | v1 | v2) < 0 || (v2 & 0x03) != 0 {
      raise InvalidBase64("invalid base64url tail")
    }
    let n = (v0 << 10) | (v1 << 4) | (v2 >> 2)
    out.unsafe_set(o, ((n >> 8) & 0xFF).to_byte())
    out.unsafe_set(o + 1, (n & 0xFF).to_byte())
  }
  out.unsafe_reinterpret_as_bytes()
}
