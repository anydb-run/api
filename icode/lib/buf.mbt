///|
/// Growable byte buffer backed by `FixedArray[Byte]` for zero-copy `@simd.v128_load/store`.
#unsafe_cycle_free
priv struct ByteBuf {
  mut data : FixedArray[Byte]
  mut len : Int32
}

///|
fn ByteBuf::new(cap~ : Int32 = 0) -> ByteBuf {
  let data : FixedArray[Byte] = if cap <= 0 {
    []
  } else {
    FixedArray::make(cap, b'\x00')
  }
  { data, len: 0, }
}

///|
#inline
fn ByteBuf::clear(self : ByteBuf) -> Unit {
  self.len = 0
}

///|
#inline
fn ByteBuf::truncate(self : ByteBuf, n : Int32) -> Unit {
  if n < self.len {
    self.len = n
  }
}

///|
fn next_cap(cur : Int32, need : Int32, min_cap : Int32) -> Int32 {
  let mut cap = if cur == 0 { min_cap } else { cur }
  while cap < need {
    if cap >= 0x3FFF_FFFF {
      return need
    }
    cap = cap * 2
  }
  cap
}

///|
#inline(never)
fn ByteBuf::reserve_grow(self : ByteBuf, need : Int32) -> Unit {
  let cap = next_cap(self.data.length(), need, 64)
  let next = FixedArray::make(cap, b'\x00')
  if self.len > 0 {
    next.unsafe_blit(0, self.data, 0, self.len)
  }
  self.data = next
}

///|
#inline
fn ByteBuf::reserve(self : ByteBuf, add : Int32) -> Unit {
  let need = self.len + add
  if need > self.data.length() {
    self.reserve_grow(need)
  }
}

///|
#inline
fn ByteBuf::push(self : ByteBuf, b : Byte) -> Unit {
  let i = self.len
  if i >= self.data.length() {
    self.reserve_grow(i + 1)
  }
  self.data.unsafe_set(i, b)
  self.len = i + 1
}

///|
#inline
fn ByteBuf::push_u16_le(self : ByteBuf, v : UInt16) -> Unit {
  self.reserve(2)
  self.data.unsafe_write_uint16_le(self.len, v)
  self.len += 2
}

///|
#inline
fn ByteBuf::push_u32_le(self : ByteBuf, v : UInt32) -> Unit {
  self.reserve(4)
  self.data.unsafe_write_uint32_le(self.len, v)
  self.len += 4
}

///|
#inline
fn ByteBuf::push_u64_le(self : ByteBuf, v : UInt64) -> Unit {
  self.reserve(8)
  self.data.unsafe_write_uint64_le(self.len, v)
  self.len += 8
}

///|
#inline
fn ByteBuf::push_fixed(
  self : ByteBuf,
  src : FixedArray[Byte],
  off : Int32,
  len : Int32,
) -> Unit {
  if len <= 0 {
    return
  }
  self.reserve(len)
  self.data.unsafe_blit(self.len, src, off, len)
  self.len += len
}

///|
#inline
fn ByteBuf::push_bytes(self : ByteBuf, src : Bytes) -> Unit {
  let len = src.length()
  if len <= 0 {
    return
  }
  self.reserve(len)
  self.data.blit_from_bytes(self.len, src, 0, len)
  self.len += len
}

///|
fn ByteBuf::reverse_range(self : ByteBuf, start : Int32, end : Int32) -> Unit {
  let mut i = start
  let mut j = end - 1
  let d = self.data
  while i < j {
    let tmp = d.unsafe_get(i)
    d.unsafe_set(i, d.unsafe_get(j))
    d.unsafe_set(j, tmp)
    i += 1
    j -= 1
  }
}

///|
fn ByteBuf::to_bytes(self : ByteBuf) -> Bytes {
  Bytes::from_array(self.data[:self.len])
}

///|
/// Immutable slice over a `FixedArray[Byte]` backing buffer, optionally paired
/// with the original `Bytes` for zero-copy bytes slicing.
#unsafe_cycle_free
priv struct ByteCol {
  data : FixedArray[Byte]
  off : Int32
  src : Bytes?
}

///|
#inline
fn ByteCol::empty() -> ByteCol {
  { data: [], off: 0, src: None, }
}

///|
fn ByteCol::to_bytes(self : ByteCol, off : Int32, len : Int32) -> Bytes {
  match self.src {
    Some(b) => b[self.off + off:self.off + off + len].to_owned()
    None => Bytes::from_array(self.data[self.off + off:self.off + off + len])
  }
}

///|
#inline
fn read_u16_le(data : FixedArray[Byte], off : Int32) -> UInt16 {
  data.unsafe_get(off).to_uint16() | (data.unsafe_get(off + 1).to_uint16() << 8)
}

///|
#inline
fn read_u32_le(data : FixedArray[Byte], off : Int32) -> UInt32 {
  data.unsafe_get(off).to_uint() |
  (data.unsafe_get(off + 1).to_uint() << 8) |
  (data.unsafe_get(off + 2).to_uint() << 16) |
  (data.unsafe_get(off + 3).to_uint() << 24)
}

///|
#inline
fn read_u64_le(data : FixedArray[Byte], off : Int32) -> UInt64 {
  data.unsafe_get(off).to_uint64() |
  (data.unsafe_get(off + 1).to_uint64() << 8) |
  (data.unsafe_get(off + 2).to_uint64() << 16) |
  (data.unsafe_get(off + 3).to_uint64() << 24) |
  (data.unsafe_get(off + 4).to_uint64() << 32) |
  (data.unsafe_get(off + 5).to_uint64() << 40) |
  (data.unsafe_get(off + 6).to_uint64() << 48) |
  (data.unsafe_get(off + 7).to_uint64() << 56)
}

///|
#inline
fn write_u64_le(data : FixedArray[Byte], off : Int32, v : UInt64) -> Unit {
  data.unsafe_write_uint64_le(off, v)
}

///|
#inline
fn rotl1_u32(x : UInt32) -> UInt32 {
  (x << 1) | (x >> 31)
}

///|
#inline
fn rotl1_u64(x : UInt64) -> UInt64 {
  (x << 1) | (x >> 63)
}

///|
#inline
fn rotr1_u64(x : UInt64) -> UInt64 {
  (x >> 1) | (x << 63)
}

///|
/// Growable `FixedArray[UInt16]` backing buffer for 16-bit integer column encoders.
#unsafe_cycle_free
priv struct U16Buf {
  mut vals : FixedArray[UInt16]
  mut len : Int32
}

///|
fn U16Buf::new() -> U16Buf {
  { vals: [], len: 0, }
}

///|
#inline(never)
fn U16Buf::reserve_grow(self : U16Buf, need : Int32) -> Unit {
  let cap = next_cap(self.vals.length(), need, 16)
  let next = FixedArray::make(cap, (0 : UInt16))
  if self.len > 0 {
    next.unsafe_blit(0, self.vals, 0, self.len)
  }
  self.vals = next
}

///|
#inline
fn U16Buf::reserve(self : U16Buf, n : Int32) -> Unit {
  let need = self.len + n
  if need > self.vals.length() {
    self.reserve_grow(need)
  }
}

///|
#inline
fn U16Buf::push(self : U16Buf, v : UInt16) -> Unit {
  let i = self.len
  if i >= self.vals.length() {
    self.reserve_grow(i + 1)
  }
  self.vals.unsafe_set(i, v)
  self.len = i + 1
}

///|
#inline
fn U16Buf::clear(self : U16Buf) -> Unit {
  self.len = 0
}

///|
/// Growable `FixedArray[UInt32]` backing buffer for 32-bit integer/float column encoders.
#unsafe_cycle_free
priv struct U32Buf {
  mut vals : FixedArray[UInt32]
  mut len : Int32
}

///|
fn U32Buf::new() -> U32Buf {
  { vals: [], len: 0, }
}

///|
#inline(never)
fn U32Buf::reserve_grow(self : U32Buf, need : Int32) -> Unit {
  let cap = next_cap(self.vals.length(), need, 16)
  let next = FixedArray::make(cap, 0U)
  if self.len > 0 {
    next.unsafe_blit(0, self.vals, 0, self.len)
  }
  self.vals = next
}

///|
#inline
fn U32Buf::reserve(self : U32Buf, n : Int32) -> Unit {
  let need = self.len + n
  if need > self.vals.length() {
    self.reserve_grow(need)
  }
}

///|
#inline
fn U32Buf::push(self : U32Buf, v : UInt32) -> Unit {
  let i = self.len
  if i >= self.vals.length() {
    self.reserve_grow(i + 1)
  }
  self.vals.unsafe_set(i, v)
  self.len = i + 1
}

///|
#inline
fn U32Buf::clear(self : U32Buf) -> Unit {
  self.len = 0
}

///|
/// Growable `FixedArray[UInt64]` backing buffer for 64-bit integer/double column encoders.
#unsafe_cycle_free
priv struct U64Buf {
  mut vals : FixedArray[UInt64]
  mut len : Int32
}

///|
fn U64Buf::new() -> U64Buf {
  { vals: [], len: 0, }
}

///|
#inline(never)
fn U64Buf::reserve_grow(self : U64Buf, need : Int32) -> Unit {
  let cap = next_cap(self.vals.length(), need, 16)
  let next = FixedArray::make(cap, 0UL)
  if self.len > 0 {
    next.unsafe_blit(0, self.vals, 0, self.len)
  }
  self.vals = next
}

///|
#inline
fn U64Buf::reserve(self : U64Buf, n : Int32) -> Unit {
  let need = self.len + n
  if need > self.vals.length() {
    self.reserve_grow(need)
  }
}

///|
#inline
fn U64Buf::push(self : U64Buf, v : UInt64) -> Unit {
  let i = self.len
  if i >= self.vals.length() {
    self.reserve_grow(i + 1)
  }
  self.vals.unsafe_set(i, v)
  self.len = i + 1
}

///|
#inline
fn U64Buf::clear(self : U64Buf) -> Unit {
  self.len = 0
}
