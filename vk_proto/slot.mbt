///|
/// Valkey Cluster CRC16-XMODEM hash slot calculator
/// with `{hash_tag}` extraction backed by `@crc.crc16_xmodem`.

///|
/// Total number of Valkey Cluster hash slots (`16384`).
pub const SLOT_COUNT : Int32 = 16384

///|
/// Compute the Valkey Cluster hash slot (`0..16383`) for a binary key,
/// extracting the first non-empty `{hash_tag}` if present.
pub fn key_slot_bytes(key : BytesView) -> Int32 {
  let n = key.length()
  let mut s = 0
  while s < n && key[s] != b'{' {
    s += 1
  }
  let target = if s == n {
    key
  } else {
    let mut e = s + 1
    while e < n && key[e] != b'}' {
      e += 1
    }
    if e == n || e == s + 1 {
      key
    } else {
      key[s + 1:e]
    }
  }
  (@crc.crc16_xmodem(target).to_uint() & 0x3fffU).reinterpret_as_int()
}

///|
/// Compute the Valkey Cluster hash slot (`0..16383`) for a UTF-8 string key
/// with a zero-allocation ASCII fast path.
pub fn key_slot(key : StringView) -> Int32 {
  let n = key.length()
  let mut ascii = true
  let mut open_idx = -1
  let mut close_idx = -1
  for i in 0..<n {
    let cu = key[i].to_int()
    if cu >= 0x80 {
      ascii = false
      break
    }
    if open_idx < 0 && cu == 0x7B {
      open_idx = i
    } else if open_idx >= 0 && close_idx < 0 && cu == 0x7D {
      close_idx = i
    }
  }
  if !ascii {
    return key_slot_bytes(@utf8.encode(key))
  }
  let slice = if open_idx >= 0 && close_idx > open_idx + 1 {
    key[open_idx + 1:close_idx]
  } else {
    key
  }
  (@crc.crc16_xmodem_ascii(slice).to_uint() & 0x3fffU).reinterpret_as_int()
}

///|
/// Compute the hash slot of a key argument, hashing non-string keys by the
/// same text form they are encoded with on the wire.
pub fn key_slot_arg(arg : Arg) -> Int32 {
  match arg {
    Text(s) => key_slot(s)
    Bytes(b) => key_slot_bytes(b)
    Int(i) => key_slot(i.to_string())
    Double(f) => key_slot(double_text(f))
    Bool(b) => key_slot(if b { "1" } else { "0" })
  }
}
