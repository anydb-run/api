///|
/// Amortized O(N) sliding streaming read buffer with bounded idle memory
/// and zero-copy binary / ASCII integer readers.
#unsafe_cycle_free
pub struct ReadBuf {
  // raw is either the immutable transport read or a view of data.
  // An empty data array means writes must first allocate private storage.
  priv mut raw : Bytes
  priv mut data : FixedArray[Byte]
  priv mut start : Int32
  priv mut end : Int32
  priv warm_cap : Int32
  priv max_idle_cap : Int32
}

///|
/// Creates a new `ReadBuf` with `warm_capacity` initial allocation and `max_idle_capacity` shrink threshold.
pub fn ReadBuf::ReadBuf(
  warm_capacity~ : Int32 = 16384,
  max_idle_capacity~ : Int32 = 65536,
) -> ReadBuf {
  let w = if warm_capacity <= 0 { 4096 } else { warm_capacity }
  let m = if max_idle_capacity < w { w * 4 } else { max_idle_capacity }
  let data = FixedArray::make(w, b'\x00')
  {
    raw: data.unsafe_reinterpret_as_bytes(),
    data,
    start: 0,
    end: 0,
    warm_cap: w,
    max_idle_cap: m,
  }
}

///|
/// Returns the number of unread bytes currently in the buffer.
#inline
pub fn ReadBuf::length(self : ReadBuf) -> Int32 {
  self.end - self.start
}

///|
/// Returns `true` when there are no unread bytes in the buffer.
#inline
pub fn ReadBuf::is_empty(self : ReadBuf) -> Bool {
  self.start == self.end
}

///|
/// Returns the current backing storage capacity in bytes.
#inline
pub fn ReadBuf::capacity(self : ReadBuf) -> Int32 {
  self.raw.length()
}

///|
/// Resets read/write cursors to `0`, shrinking backing storage if it exceeded `max_idle_capacity`.
pub fn ReadBuf::clear(self : ReadBuf) -> Unit {
  self.start = 0
  self.end = 0
  if self.data.length() == 0 {
    self.raw = b""
  } else if self.data.length() > self.max_idle_cap {
    self.data = FixedArray::make(self.warm_cap, b'\x00')
    self.raw = self.data.unsafe_reinterpret_as_bytes()
  }
}

///|
/// Resets cursors to `0` and shrinks oversized backing storage if `start == end`.
pub fn ReadBuf::shrink_if_idle(self : ReadBuf) -> Unit {
  if self.start == self.end {
    self.clear()
  }
}

///|
/// Ensures at least `n` writable bytes exist after `end`, compacting or doubling only when needed.
fn ReadBuf::ensure_writable(self : ReadBuf, n : Int32) -> Unit {
  if n <= 0 {
    return
  }
  if self.start == self.end {
    self.start = 0
    self.end = 0
  }
  let cur_len = self.end - self.start
  let cap = self.data.length()
  if cap - self.end < n {
    if cap - cur_len >= n && cur_len <= cap / 2 {
      if cur_len > 0 {
        self.data.unsafe_blit(0, self.data, self.start, cur_len)
      }
      self.start = 0
      self.end = cur_len
    } else {
      if n > 0x7FFF_FFFF - cur_len {
        buf_oob()
      }
      let need = cur_len + n
      let mut new_cap = if cap == 0 { self.warm_cap } else { cap }
      while new_cap < need {
        if new_cap >= 0x3FFF_FFFF {
          new_cap = need
          break
        }
        new_cap = new_cap * 2
      }
      let next = FixedArray::make(new_cap, b'\x00')
      if cur_len > 0 {
        next.blit_from_bytes(0, self.raw, self.start, cur_len)
      }
      self.data = next
      self.raw = next.unsafe_reinterpret_as_bytes()
      self.start = 0
      self.end = cur_len
    }
  }
}

///|
/// Adopt an immutable transport read when the window is empty. Fragmented
/// fields fall back to the usual contiguous buffer, copying only unread data.
pub fn ReadBuf::push_owned(self : ReadBuf, chunk : Bytes) -> Unit {
  if self.is_empty() {
    self.data = []
    self.raw = chunk
    self.start = 0
    self.end = chunk.length()
  } else {
    self.push(chunk)
  }
}

///|
/// Appends incoming bytes into the buffer.
pub fn ReadBuf::push(self : ReadBuf, chunk : BytesView) -> Unit {
  let n = chunk.length()
  if n <= 0 {
    return
  }
  self.ensure_writable(n)
  self.data.blit_from_bytesview(self.end, chunk)
  self.end += n
}

///|
/// Consumes `n` bytes from the front of the unread window, shrinking oversized idle storage.
pub fn ReadBuf::consume(self : ReadBuf, n : Int32) -> Unit {
  if n <= 0 {
    return
  }
  if n >= self.end - self.start {
    self.clear()
  } else {
    self.start += n
  }
}

///|
#inline
fn ReadBuf::check_read(self : ReadBuf, rel_off : Int32, size : Int32) -> Int32 {
  let avail = self.end - self.start
  if rel_off < 0 || rel_off > avail - size {
    buf_oob()
  }
  self.start + rel_off
}

///|
/// Returns the byte at relative offset `rel_off` from the unread cursor.
#inline
#alias("_[_]")
pub fn ReadBuf::at(self : ReadBuf, rel_off : Int32) -> Byte {
  self.raw.unsafe_get(self.check_read(rel_off, 1))
}

///|
/// Reads an unsigned 16-bit big-endian integer at relative offset `rel_off`.
#inline
pub fn ReadBuf::read_uint16_be(self : ReadBuf, rel_off : Int32) -> UInt16 {
  self.raw.unsafe_read_uint16_be(self.check_read(rel_off, 2))
}

///|
/// Reads an unsigned 32-bit big-endian integer at relative offset `rel_off`.
#inline
pub fn ReadBuf::read_uint32_be(self : ReadBuf, rel_off : Int32) -> UInt32 {
  self.raw.unsafe_read_uint32_be(self.check_read(rel_off, 4))
}

///|
/// Reads a signed 32-bit big-endian integer at relative offset `rel_off`.
#inline
pub fn ReadBuf::read_int32_be(self : ReadBuf, rel_off : Int32) -> Int32 {
  self.read_uint32_be(rel_off).reinterpret_as_int()
}

///|
/// Reads a signed 64-bit big-endian integer at relative offset `rel_off`.
#inline
pub fn ReadBuf::read_int64_be(self : ReadBuf, rel_off : Int32) -> Int64 {
  self.raw
  .unsafe_read_uint64_be(self.check_read(rel_off, 8))
  .reinterpret_as_int64()
}

///|
/// Reads an unsigned 16-bit little-endian integer at relative offset `rel_off`.
#inline
pub fn ReadBuf::read_uint16_le(self : ReadBuf, rel_off : Int32) -> UInt16 {
  self.raw.unsafe_read_uint16_le(self.check_read(rel_off, 2))
}

///|
/// Reads an unsigned 32-bit little-endian integer at relative offset `rel_off`.
#inline
pub fn ReadBuf::read_uint32_le(self : ReadBuf, rel_off : Int32) -> UInt32 {
  self.raw.unsafe_read_uint32_le(self.check_read(rel_off, 4))
}

///|
/// Reads a signed 32-bit little-endian integer at relative offset `rel_off`.
#inline
pub fn ReadBuf::read_int32_le(self : ReadBuf, rel_off : Int32) -> Int32 {
  self.read_uint32_le(rel_off).reinterpret_as_int()
}

///|
/// Reads a signed 64-bit little-endian integer at relative offset `rel_off`.
#inline
pub fn ReadBuf::read_int64_le(self : ReadBuf, rel_off : Int32) -> Int64 {
  self.raw
  .unsafe_read_uint64_le(self.check_read(rel_off, 8))
  .reinterpret_as_int64()
}

///|
fn parse_ascii_i64_bytes(raw : Bytes, base : Int32, len : Int32) -> Int64? {
  let mut i = 0
  let mut neg = false
  if raw.unsafe_get(base) == b'-' {
    neg = true
    i = 1
    if len == 1 {
      return None
    }
  }
  let mut acc = 0L
  while len - i >= 8 && acc >= -99_999_999L {
    let w = raw.unsafe_read_uint64_le(base + i)
    let bad = (
        w |
        (w + 0x4646_4646_4646_4646UL) |
        ((w + 0x5050_5050_5050_5050UL) ^ 0x8080_8080_8080_8080UL)
      ) &
      0x8080_8080_8080_8080UL
    if bad != 0UL {
      break
    }
    let v = w - 0x3030_3030_3030_3030UL
    let lo1 = (v & 0x00FF_00FF_00FF_00FFUL) * 10UL +
      ((v >> 8) & 0x00FF_00FF_00FF_00FFUL)
    let lo2 = (lo1 & 0x0000_FFFF_0000_FFFFUL) * 100UL +
      ((lo1 >> 16) & 0x0000_FFFF_0000_FFFFUL)
    let chunk8 = ((lo2 & 0xFFFF_FFFFUL) * 10000UL + (lo2 >> 32)).reinterpret_as_int64()
    acc = acc * 100_000_000L - chunk8
    i += 8
  }
  let min_div_10 = -922337203685477580L
  let max_last = if neg { 8L } else { 7L }
  while i < len {
    let b = raw.unsafe_get(base + i)
    if b < b'0' || b > b'9' {
      return None
    }
    let digit = (b.to_int() - b'0'.to_int()).to_int64()
    if acc < min_div_10 || (acc == min_div_10 && digit > max_last) {
      return None
    }
    acc = acc * 10L - digit
    i += 1
  }
  if neg {
    Some(acc)
  } else {
    Some(-acc)
  }
}

///|
/// Parses a base-10 signed ASCII integer directly from `view` without allocating.
pub fn parse_ascii_int64(view : BytesView) -> Int64? {
  let len = view.length()
  if len <= 0 {
    return None
  }
  parse_ascii_i64_bytes(view.data(), view.start_offset(), len)
}

///|
/// Parses a base-10 signed ASCII integer directly from `rel_off..rel_off+len` without allocating.
pub fn ReadBuf::parse_ascii_int64(
  self : ReadBuf,
  rel_off : Int32,
  len : Int32,
) -> Int64? {
  let avail = self.end - self.start
  if rel_off < 0 || len <= 0 || rel_off > avail || len > avail - rel_off {
    return None
  }
  parse_ascii_i64_bytes(self.raw, self.start + rel_off, len)
}

///|
/// Decodes `len` UTF-8 bytes starting at `rel_off` directly without intermediate `Bytes` copy.
pub fn ReadBuf::decode_utf8(
  self : ReadBuf,
  rel_off : Int32,
  len : Int32,
) -> String {
  let avail = self.end - self.start
  if rel_off < 0 || len <= 0 || rel_off > avail {
    return ""
  }
  let take = if len > avail - rel_off { avail - rel_off } else { len }
  let p = self.start + rel_off
  @utf8.decode_lossy(self.raw[p:p + take])
}

///|
/// Returns immutable bytes, sharing storage only for a complete owned read.
pub fn ReadBuf::slice_bytes(
  self : ReadBuf,
  rel_off : Int32,
  len : Int32,
) -> Bytes {
  let avail = self.end - self.start
  if rel_off < 0 || len <= 0 || rel_off > avail {
    return b""
  }
  let take = if len > avail - rel_off { avail - rel_off } else { len }
  let p = self.start + rel_off
  if self.data.length() == 0 {
    self.raw[p:p + take].to_owned()
  } else {
    Bytes::from_array(self.data[p:p + take])
  }
}

///|
/// Returns an immutable snapshot of all unread bytes.
pub fn ReadBuf::to_bytes(self : ReadBuf) -> Bytes {
  self.slice_bytes(0, self.length())
}

///|
/// Finds the relative offset of the first `target` byte starting at `rel_from`.
pub fn ReadBuf::find_byte(
  self : ReadBuf,
  rel_from : Int32,
  target : Byte,
) -> Int32? {
  let avail = self.end - self.start
  let start = if rel_from < 0 { 0 } else { rel_from }
  if start >= avail {
    return None
  }
  let pos = @simd.find_byte_raw(self.raw, self.start + start, self.end, target)
  if pos < 0 {
    None
  } else {
    Some(pos - self.start)
  }
}

///|
/// Finds the relative offset of `\r\n` starting at `rel_from`.
pub fn ReadBuf::find_crlf(self : ReadBuf, rel_from : Int32) -> Int32? {
  let avail = self.end - self.start
  let start = if rel_from < 0 { 0 } else { rel_from }
  if avail < 2 || start > avail - 2 {
    return None
  }
  let pos = @simd.find_crlf_raw(self.raw, self.start + start, self.end)
  if pos < 0 {
    None
  } else {
    Some(pos - self.start)
  }
}

///|
/// Finds the relative offset of `\r\n\r\n` starting at `rel_from`.
pub fn ReadBuf::find_crlf2(self : ReadBuf, rel_from : Int32) -> Int32? {
  let avail = self.end - self.start
  let start = if rel_from < 0 { 0 } else { rel_from }
  if avail < 4 || start > avail - 4 {
    return None
  }
  let pos = @simd.find_crlf2_raw(self.raw, self.start + start, self.end)
  if pos < 0 {
    None
  } else {
    Some(pos - self.start)
  }
}

///|
/// Finds the relative offset of `target` in `[rel_from, rel_end)`.
pub fn ReadBuf::find_byte_in(
  self : ReadBuf,
  rel_from : Int32,
  rel_end : Int32,
  target : Byte,
) -> Int32? {
  let start = if rel_from < 0 { 0 } else { rel_from }
  let avail = self.end - self.start
  let end_rel = if rel_end > avail { avail } else { rel_end }
  if start >= end_rel {
    return None
  }
  let pos = @simd.find_byte_raw(
    self.raw,
    self.start + start,
    self.start + end_rel,
    target,
  )
  if pos < 0 {
    None
  } else {
    Some(pos - self.start)
  }
}

///|
/// Finds the relative offset of `\r\n` in `[rel_from, rel_end)`.
pub fn ReadBuf::find_crlf_in(
  self : ReadBuf,
  rel_from : Int32,
  rel_end : Int32,
) -> Int32? {
  let start = if rel_from < 0 { 0 } else { rel_from }
  let avail = self.end - self.start
  let end_rel = if rel_end > avail { avail } else { rel_end }
  if end_rel - start < 2 {
    return None
  }
  let pos = @simd.find_crlf_raw(
    self.raw,
    self.start + start,
    self.start + end_rel,
  )
  if pos < 0 {
    None
  } else {
    Some(pos - self.start)
  }
}

///|
/// Returns `true` when all bytes in `rel_off..rel_off+len` are pure ASCII (`< 0x80`).
pub fn ReadBuf::is_all_ascii(
  self : ReadBuf,
  rel_off : Int32,
  len : Int32,
) -> Bool {
  if len <= 0 {
    return true
  }
  let avail = self.end - self.start
  let start = if rel_off < 0 { 0 } else { rel_off }
  if start > avail || len > avail - start {
    return false
  }
  @simd.is_all_ascii_raw(self.raw, self.start + start, self.start + start + len)
}

///|
/// Returns `true` when `rel_off..rel_off+len` contains a forbidden control byte
/// (`< 0x20` or `0x7f`), optionally allowing HTAB (`'\t'`) when `allow_tab` is `true`.
pub fn ReadBuf::has_bad_ctl(
  self : ReadBuf,
  rel_off : Int32,
  len : Int32,
  allow_tab~ : Bool = true,
) -> Bool {
  if len <= 0 {
    return false
  }
  let avail = self.end - self.start
  let start = if rel_off < 0 { 0 } else { rel_off }
  if start > avail || len > avail - start {
    return false
  }
  @simd.has_bad_ctl_raw(
    self.raw,
    self.start + start,
    self.start + start + len,
    allow_tab~,
  )
}

///|
/// Scans `rel_off..rel_off+len` in one pass for disallowed control bytes (allowing
/// HTAB) and non-ASCII bytes (`>= 0x80`).
pub fn ReadBuf::scan_field_value(
  self : ReadBuf,
  rel_off : Int32,
  len : Int32,
) -> @simd.FieldValueScan {
  if len <= 0 {
    return { bad_ctl: false, non_ascii: false, }
  }
  let avail = self.end - self.start
  let start = if rel_off < 0 { 0 } else { rel_off }
  if start > avail || len > avail - start {
    return { bad_ctl: false, non_ascii: false, }
  }
  let (bad_ctl, non_ascii) = @simd.scan_field_value_raw(
    self.raw,
    self.start + start,
    self.start + start + len,
  )
  { bad_ctl, non_ascii, }
}

///|
fn fixed_widen_bytes_to_utf16_string(
  src : Bytes,
  base : Int32,
  len : Int32,
) -> String {
  if len <= 0 {
    return ""
  }
  if len > 0x3FFF_FFFF {
    abort("string byte length overflow")
  }
  let out = FixedArray::make(len * 2, b'\x00')
  let mut i = 0
  while i + 4 <= len {
    let w = src.unsafe_read_uint32_le(base + i).to_uint64()
    let u = (w & 0xFFUL) |
      ((w & 0xFF00UL) << 8) |
      ((w & 0x00FF_0000UL) << 16) |
      ((w & 0xFF00_0000UL) << 24)
    out.unsafe_write_uint64_le(i * 2, u)
    i += 4
  }
  while i < len {
    out.unsafe_set(i * 2, src.unsafe_get(base + i))
    i += 1
  }
  out.unsafe_reinterpret_as_bytes().to_unchecked_string()
}

///|
/// Widens ISO-8859-1 / ASCII bytes `0x00..0xFF` directly into a UTF-16 `String`.
pub fn bytes_latin1_to_string(src : BytesView) -> String {
  let len = src.length()
  if len <= 0 {
    return ""
  }
  fixed_widen_bytes_to_utf16_string(src.data(), src.start_offset(), len)
}

///|
/// Packs low 8 bits of each UTF-16 code unit in `text` into raw bytes.
pub fn string_latin1_to_bytes(text : StringView) -> Bytes {
  let len = text.length()
  if len <= 0 {
    return b""
  }
  let out = FixedArray::make(len, b'\x00')
  for i in 0..<len {
    out.unsafe_set(i, (text.unsafe_get(i).to_int() & 0xFF).to_byte())
  }
  out.unsafe_reinterpret_as_bytes()
}

///|
/// Decodes `len` already-verified ASCII bytes starting at `rel_off` directly into a UTF-16 `String`.
pub fn ReadBuf::ascii_to_string(
  self : ReadBuf,
  rel_off : Int32,
  len : Int32,
) -> String {
  let avail = self.end - self.start
  if rel_off < 0 || len <= 0 || rel_off > avail || len > avail - rel_off {
    return ""
  }
  fixed_widen_bytes_to_utf16_string(self.raw, self.start + rel_off, len)
}

///|
/// Returns a zero-copy `BytesView` over `rel_off..rel_off+len`.
/// Valid only while `self` is not mutated afterwards.
#inline
pub fn ReadBuf::bytes_view(
  self : ReadBuf,
  rel_off : Int32,
  len : Int32,
) -> BytesView {
  let avail = self.end - self.start
  if rel_off < 0 || len <= 0 || rel_off > avail {
    return b""
  }
  let take = if len > avail - rel_off { avail - rel_off } else { len }
  let p = self.start + rel_off
  self.raw[p:p + take]
}

///|
/// Zero-alloc case-insensitive comparison against a lowercase ASCII byte literal `lower_lit`.
#inline
pub fn ReadBuf::equals_ascii_ignore_case(
  self : ReadBuf,
  rel_off : Int32,
  len : Int32,
  lower_lit : Bytes,
) -> Bool {
  let avail = self.end - self.start
  if rel_off < 0 ||
    len != lower_lit.length() ||
    rel_off > avail ||
    len > avail - rel_off {
    return false
  }
  @simd.eq_ascii_ignore_case_raw(
    self.raw,
    self.start + rel_off,
    lower_lit,
    0,
    len,
  )
}
