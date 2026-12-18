///|
/// One writer owns the returned bytes until the transport write completes.
/// Keep this buffer per H2 connection (under its lock) or per H3 stream.
pub struct FrameBuf {
  priv mut bytes : FixedArray[Byte]
}

///|
pub fn FrameBuf::new() -> FrameBuf {
  { bytes: [], }
}

///|
/// Do not retain an unusually large header block in a long-lived stream.
pub fn FrameBuf::reserve(self : FrameBuf, need : Int32) -> FixedArray[Byte] {
  if need > 16384 + 9 {
    return FixedArray::make(need, b'\x00')
  }
  if need > self.bytes.length() {
    let cap = need.max(256).max(self.bytes.length() * 2).min(16384 + 9)
    self.bytes = FixedArray::make(cap, b'\x00')
  }
  self.bytes
}
