// High-throughput growable byte buffer and little/big-endian binary read/write primitives

///|
/// Growable byte buffer backed by `FixedArray[Byte]` for zero-copy SIMD, LE/BE writes, and in-place patching.
#unsafe_cycle_free
pub struct ByteBuf {
  priv mut data : FixedArray[Byte]
  priv mut len : Int32
  priv mut cap : Int32
}

///|
/// Creates a new `ByteBuf` with optional initial `capacity` hint.
pub fn ByteBuf::ByteBuf(capacity~ : Int32 = 0) -> ByteBuf {
  let c = if capacity <= 0 { 0 } else { capacity }
  let data : FixedArray[Byte] = if c == 0 {
    []
  } else {
    FixedArray::make(c, b'\x00')
  }
  { data, len: 0, cap: c, }
}

///|
/// Returns the number of written bytes.
#inline
pub fn ByteBuf::length(self : ByteBuf) -> Int32 {
  self.len
}

///|
/// Returns the current backing capacity in bytes.
#inline
pub fn ByteBuf::capacity(self : ByteBuf) -> Int32 {
  self.cap
}

///|
/// Returns `true` when `len == 0`.
#inline
pub fn ByteBuf::is_empty(self : ByteBuf) -> Bool {
  self.len == 0
}

///|
/// Returns the underlying `FixedArray[Byte]` storage slice for direct unsafe/SIMD access.
#inline
pub fn ByteBuf::raw_data(self : ByteBuf) -> FixedArray[Byte] {
  self.data
}

///|
/// Resets written length to `0` while keeping allocated capacity for reuse.
#inline
pub fn ByteBuf::clear(self : ByteBuf) -> Unit {
  self.len = 0
}

///|
#inline(never)
fn buf_oob() -> Unit {
  abort("buf oob")
}

///|
/// Sets written byte length directly (for callers writing directly into `raw_data()`).
#inline
pub fn ByteBuf::set_length(self : ByteBuf, n : Int32) -> Unit {
  if n < 0 || n > self.cap {
    buf_oob()
  }
  self.len = n
}

///|
/// Truncates written length to `n` if `n < self.len` (clamped at `0`).
#inline
pub fn ByteBuf::truncate(self : ByteBuf, n : Int32) -> Unit {
  if n <= 0 {
    self.len = 0
  } else if n < self.len {
    self.len = n
  }
}

///|
#inline(never)
fn ByteBuf::reserve_grow(self : ByteBuf, need : Int32) -> Unit {
  let cur_cap = self.cap
  let mut cap = if cur_cap == 0 { 256 } else { cur_cap }
  while cap < need {
    if cap >= 0x3FFF_FFFF {
      cap = need
      break
    }
    cap = cap * 2
  }
  let next = FixedArray::make(cap, b'\x00')
  if self.len > 0 {
    next.unsafe_blit(0, self.data, 0, self.len)
  }
  self.data = next
  self.cap = cap
}

///|
#inline(never)
fn ByteBuf::grow_or_abort(self : ByteBuf, add : Int32) -> Unit {
  if add > 0x7FFF_FFFF - self.len {
    buf_oob()
  }
  self.reserve_grow(self.len + add)
}

///|
/// Ensures capacity for at least `add` additional bytes beyond `self.len`.
#inline
pub fn ByteBuf::reserve(self : ByteBuf, add : Int32) -> Unit {
  if add > 0 && self.cap - self.len < add {
    self.grow_or_abort(add)
  }
}

///|
/// Appends a single byte.
#inline
pub fn ByteBuf::write_byte(self : ByteBuf, b : Byte) -> Unit {
  let i = self.len
  if i >= self.cap {
    self.reserve_grow(i + 1)
  }
  self.data.unsafe_set(i, b)
  self.len = i + 1
}

///|
/// Appends a 16-bit unsigned integer in little-endian order.
#inline
pub fn ByteBuf::write_uint16_le(self : ByteBuf, v : UInt16) -> Unit {
  let p = self.len
  if self.cap - p < 2 {
    self.reserve_grow(p + 2)
  }
  self.data.unsafe_write_uint16_le(p, v)
  self.len = p + 2
}

///|
/// Appends the low 24 bits of `v` in little-endian order.
#inline
pub fn ByteBuf::write_uint24_le(self : ByteBuf, v : UInt32) -> Unit {
  let p = self.len
  if self.cap - p < 3 {
    self.reserve_grow(p + 3)
  }
  let d = self.data
  d.unsafe_set(p, v.to_byte())
  d.unsafe_set(p + 1, (v >> 8).to_byte())
  d.unsafe_set(p + 2, (v >> 16).to_byte())
  self.len = p + 3
}

///|
/// Appends a 32-bit unsigned integer in little-endian order.
#inline
pub fn ByteBuf::write_uint32_le(self : ByteBuf, v : UInt32) -> Unit {
  let p = self.len
  if self.cap - p < 4 {
    self.reserve_grow(p + 4)
  }
  self.data.unsafe_write_uint32_le(p, v)
  self.len = p + 4
}

///|
/// Appends a 64-bit unsigned integer in little-endian order.
#inline
pub fn ByteBuf::write_uint64_le(self : ByteBuf, v : UInt64) -> Unit {
  let p = self.len
  if self.cap - p < 8 {
    self.reserve_grow(p + 8)
  }
  self.data.unsafe_write_uint64_le(p, v)
  self.len = p + 8
}

///|
/// Appends a 16-bit unsigned integer in big-endian order.
#inline
pub fn ByteBuf::write_uint16_be(self : ByteBuf, v : UInt16) -> Unit {
  let p = self.len
  if self.cap - p < 2 {
    self.reserve_grow(p + 2)
  }
  self.data.unsafe_write_uint16_be(p, v)
  self.len = p + 2
}

///|
/// Appends a 32-bit unsigned integer in big-endian order.
#inline
pub fn ByteBuf::write_uint32_be(self : ByteBuf, v : UInt32) -> Unit {
  let p = self.len
  if self.cap - p < 4 {
    self.reserve_grow(p + 4)
  }
  self.data.unsafe_write_uint32_be(p, v)
  self.len = p + 4
}

///|
/// Appends a 64-bit unsigned integer in big-endian order.
#inline
pub fn ByteBuf::write_uint64_be(self : ByteBuf, v : UInt64) -> Unit {
  let p = self.len
  if self.cap - p < 8 {
    self.reserve_grow(p + 8)
  }
  self.data.unsafe_write_uint64_be(p, v)
  self.len = p + 8
}

///|
/// Overwrites a 32-bit little-endian integer at byte offset `off`.
#inline
pub fn ByteBuf::patch_uint32_le(
  self : ByteBuf,
  off : Int32,
  v : UInt32,
) -> Unit {
  if off < 0 || off > self.len - 4 {
    buf_oob()
  }
  self.data.unsafe_write_uint32_le(off, v)
}

///|
/// Overwrites a 32-bit big-endian integer at byte offset `off`.
#inline
pub fn ByteBuf::patch_uint32_be(
  self : ByteBuf,
  off : Int32,
  v : UInt32,
) -> Unit {
  if off < 0 || off > self.len - 4 {
    buf_oob()
  }
  self.data.unsafe_write_uint32_be(off, v)
}

///|
/// Resets written length to `0`, shrinking backing storage to `warm_cap` if it exceeded `max_idle_cap`.
pub fn ByteBuf::shrink_if_idle(
  self : ByteBuf,
  max_idle_cap : Int32,
  warm_cap : Int32,
) -> Unit {
  self.len = 0
  if self.cap > max_idle_cap && warm_cap > 0 {
    self.data = FixedArray::make(warm_cap, b'\x00')
    self.cap = warm_cap
  }
}

///|
#inline(never)
fn ByteBuf::write_string_utf8_tail(
  self : ByteBuf,
  raw : String,
  start_abs : Int32,
  end_abs : Int32,
) -> Unit {
  let rem = end_abs - start_abs
  if rem > 0 {
    if rem > (0x7FFF_FFFF - 1 - self.len) / 3 {
      buf_oob()
    }
    self.reserve(rem * 3 + 1)
  }
  let mut i = start_abs
  while i < end_abs {
    let cu = raw.unsafe_get(i).to_int()
    if cu < 0x80 {
      let p = self.len
      self.data.unsafe_set(p, cu.to_byte())
      self.len = p + 1
      i += 1
    } else if cu < 0x800 {
      let d = self.data
      let p = self.len
      d.unsafe_set(p, (0xC0 | (cu >> 6)).to_byte())
      d.unsafe_set(p + 1, (0x80 | (cu & 0x3F)).to_byte())
      self.len = p + 2
      i += 1
    } else if cu >= 0xD800 && cu <= 0xDBFF && i + 1 < end_abs {
      let lo = raw.unsafe_get(i + 1).to_int()
      if lo >= 0xDC00 && lo <= 0xDFFF {
        let cp = 0x10000 + ((cu - 0xD800) << 10) + (lo - 0xDC00)
        let d = self.data
        let p = self.len
        d.unsafe_set(p, (0xF0 | (cp >> 18)).to_byte())
        d.unsafe_set(p + 1, (0x80 | ((cp >> 12) & 0x3F)).to_byte())
        d.unsafe_set(p + 2, (0x80 | ((cp >> 6) & 0x3F)).to_byte())
        d.unsafe_set(p + 3, (0x80 | (cp & 0x3F)).to_byte())
        self.len = p + 4
        i += 2
      } else {
        let d = self.data
        let p = self.len
        d.unsafe_set(p, (0xE0 | (cu >> 12)).to_byte())
        d.unsafe_set(p + 1, (0x80 | ((cu >> 6) & 0x3F)).to_byte())
        d.unsafe_set(p + 2, (0x80 | (cu & 0x3F)).to_byte())
        self.len = p + 3
        i += 1
      }
    } else {
      let d = self.data
      let p = self.len
      d.unsafe_set(p, (0xE0 | (cu >> 12)).to_byte())
      d.unsafe_set(p + 1, (0x80 | ((cu >> 6) & 0x3F)).to_byte())
      d.unsafe_set(p + 2, (0x80 | (cu & 0x3F)).to_byte())
      self.len = p + 3
      i += 1
    }
  }
}

///|
/// Returns the exact UTF-8 byte length of `text` matching `ByteBuf::write_string_utf8`
/// without allocating intermediate bytes.
pub fn utf8_byte_length(text : StringView) -> Int32 {
  let raw = text.data()
  let start = text.start_offset()
  let n = text.length()
  let end = start + n
  let mut i = start
  while i < end {
    if raw.unsafe_get(i).to_int() >= 0x80 {
      let mut total = i - start
      while i < end {
        let cu = raw.unsafe_get(i).to_int()
        if cu < 0x80 {
          total += 1
          i += 1
        } else if cu < 0x800 {
          total += 2
          i += 1
        } else if cu >= 0xD800 && cu <= 0xDBFF && i + 1 < end {
          let lo = raw.unsafe_get(i + 1).to_int()
          if lo >= 0xDC00 && lo <= 0xDFFF {
            total += 4
            i += 2
          } else {
            total += 3
            i += 1
          }
        } else {
          total += 3
          i += 1
        }
      }
      return total
    }
    i += 1
  }
  n
}

///|
/// Encodes `text` directly as UTF-8 bytes into the buffer without intermediate allocations.
pub fn ByteBuf::write_string_utf8(self : ByteBuf, text : StringView) -> Unit {
  let n = text.length()
  if n <= 0 {
    return
  }
  self.reserve(n)
  let raw = text.data()
  let start = text.start_offset()
  let d = self.data
  let p = self.len
  let mut i = 0
  while i < n {
    let cu = raw.unsafe_get(start + i).to_int()
    if cu >= 0x80 {
      self.len = p + i
      self.write_string_utf8_tail(raw, start + i, start + n)
      return
    }
    d.unsafe_set(p + i, cu.to_byte())
    i += 1
  }
  self.len = p + n
}

///|
/// Writes `value` in base-10 ASCII directly into the buffer without allocations.
pub fn ByteBuf::write_ascii_int64(self : ByteBuf, value : Int64) -> Unit {
  if value == 0L {
    self.write_byte(b'0')
    return
  }
  self.reserve(20)
  let d = self.data
  let mut mag : UInt64 = if value < 0L {
    d.unsafe_set(self.len, b'-')
    self.len += 1
    0UL - value.reinterpret_as_uint64()
  } else {
    value.reinterpret_as_uint64()
  }
  let start = self.len
  let mut end = start
  while mag > 0UL {
    let digit = (mag % 10UL).to_int()
    d.unsafe_set(end, (b'0'.to_int() + digit).to_byte())
    end += 1
    mag = mag / 10UL
  }
  self.len = end
  let mut lo = start
  let mut hi = end - 1
  while lo < hi {
    let tmp = d.unsafe_get(lo)
    d.unsafe_set(lo, d.unsafe_get(hi))
    d.unsafe_set(hi, tmp)
    lo += 1
    hi -= 1
  }
}

///|
/// Appends `len` bytes from `src[off..off+len]`.
#inline
pub fn ByteBuf::write_fixedarray(
  self : ByteBuf,
  src : FixedArray[Byte],
  off : Int32,
  len : Int32,
) -> Unit {
  if len <= 0 {
    return
  }
  if off < 0 || off > src.length() || len > src.length() - off {
    buf_oob()
  }
  let p = self.len
  if self.cap - p < len {
    self.grow_or_abort(len)
  }
  self.data.unsafe_blit(p, src, off, len)
  self.len = p + len
}

///|
/// Appends a `BytesView` slice (or `Bytes` via implicit coercion).
#inline
pub fn ByteBuf::write_bytesview(self : ByteBuf, src : BytesView) -> Unit {
  let len = src.length()
  if len <= 0 {
    return
  }
  let p = self.len
  if self.cap - p < len {
    self.grow_or_abort(len)
  }
  self.data.blit_from_bytes(p, src.data(), src.start_offset(), len)
  self.len = p + len
}

///|
/// Copies written bytes `[0..len)` into an immutable `Bytes`.
pub fn ByteBuf::to_bytes(self : ByteBuf) -> Bytes {
  Bytes::from_array(self.data[:self.len])
}

///|
/// Returns a zero-copy `BytesView` over `[0..len)`.
/// Valid only while `self` is not mutated afterwards.
#inline
pub fn ByteBuf::view(self : ByteBuf) -> BytesView {
  if self.len == 0 {
    b""
  } else {
    self.data.unsafe_reinterpret_as_bytes()[:self.len]
  }
}

///|
#inline
fn check_view_range(b : BytesView, off : Int32, width : Int32) -> Int32 {
  if off < 0 || off > b.length() - width {
    buf_oob()
  }
  b.start_offset() + off
}

///|
#inline
fn check_fixed_range(b : FixedArray[Byte], off : Int32, width : Int32) -> Unit {
  if off < 0 || off > b.length() - width {
    buf_oob()
  }
}

///|
/// Reads an unsigned 16-bit little-endian integer at `b[off..off+2]`.
#inline
pub fn read_uint16_le(b : BytesView, off : Int32) -> Int32 {
  b.data().unsafe_read_uint16_le(check_view_range(b, off, 2)).to_int()
}

///|
/// Reads an unsigned 24-bit little-endian integer at `b[off..off+3]`.
#inline
pub fn read_uint24_le(b : BytesView, off : Int32) -> Int32 {
  let raw = b.data()
  let base = check_view_range(b, off, 3)
  raw.unsafe_get(base).to_int() |
  (raw.unsafe_get(base + 1).to_int() << 8) |
  (raw.unsafe_get(base + 2).to_int() << 16)
}

///|
/// Reads a 32-bit unsigned little-endian integer at `b[off..off+4]`.
#inline
pub fn read_uint32_le(b : BytesView, off : Int32) -> UInt32 {
  b.data().unsafe_read_uint32_le(check_view_range(b, off, 4))
}

///|
/// Reads a 64-bit unsigned little-endian integer at `b[off..off+8]`.
#inline
pub fn read_uint64_le(b : BytesView, off : Int32) -> UInt64 {
  b.data().unsafe_read_uint64_le(check_view_range(b, off, 8))
}

///|
/// Reads an unsigned 16-bit big-endian integer at `b[off..off+2]`.
#inline
pub fn read_uint16_be(b : BytesView, off : Int32) -> Int32 {
  b.data().unsafe_read_uint16_be(check_view_range(b, off, 2)).to_int()
}

///|
/// Reads a 32-bit unsigned big-endian integer at `b[off..off+4]`.
#inline
pub fn read_uint32_be(b : BytesView, off : Int32) -> UInt32 {
  b.data().unsafe_read_uint32_be(check_view_range(b, off, 4))
}

///|
/// Reads a 64-bit unsigned big-endian integer at `b[off..off+8]`.
#inline
pub fn read_uint64_be(b : BytesView, off : Int32) -> UInt64 {
  b.data().unsafe_read_uint64_be(check_view_range(b, off, 8))
}

///|
/// Reads a 32-bit little-endian integer from `FixedArray[Byte]` at `off`.
#inline
pub fn fixedarray_read_uint32_le(b : FixedArray[Byte], off : Int32) -> UInt32 {
  check_fixed_range(b, off, 4)
  b.unsafe_reinterpret_as_bytes().unsafe_read_uint32_le(off)
}

///|
/// Writes a 32-bit little-endian integer to `FixedArray[Byte]` at `off`.
#inline
pub fn fixedarray_write_uint32_le(
  b : FixedArray[Byte],
  off : Int32,
  v : UInt32,
) -> Unit {
  check_fixed_range(b, off, 4)
  b.unsafe_write_uint32_le(off, v)
}

///|
/// Reads a 64-bit little-endian integer from `FixedArray[Byte]` at `off`.
#inline
pub fn fixedarray_read_uint64_le(b : FixedArray[Byte], off : Int32) -> UInt64 {
  check_fixed_range(b, off, 8)
  b.unsafe_reinterpret_as_bytes().unsafe_read_uint64_le(off)
}

///|
/// Writes a 64-bit little-endian integer to `FixedArray[Byte]` at `off`.
#inline
pub fn fixedarray_write_uint64_le(
  b : FixedArray[Byte],
  off : Int32,
  v : UInt64,
) -> Unit {
  check_fixed_range(b, off, 8)
  b.unsafe_write_uint64_le(off, v)
}
