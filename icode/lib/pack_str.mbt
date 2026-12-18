///|
const STR_RAW : Byte = b'\x00'

///|
const STR_DICT : Byte = b'\x01'

///|
const DICT_MAX : Int32 = 256

///|
const STR_SLOTS : Int32 = 512

///|
const HASH_MIX : UInt64 = 0x9E37_79B9_7F4A_7C15UL

///|
priv enum StrEncState {
  Empty
  Const
  Dict
  Raw
}

///|
fn hash_bytes(data : FixedArray[Byte], off : Int32, len : Int32) -> UInt64 {
  let mut h = len.to_uint64() * HASH_MIX
  let mut i = 0
  while i + 8 <= len {
    let w = read_u64_le(data, off + i)
    h = (h ^ w) * HASH_MIX
    h = (h << 23) | (h >> 41)
    i += 8
  }
  while i < len {
    h = (h ^ data.unsafe_get(off + i).to_uint64()) * HASH_MIX
    i += 1
  }
  h ^ (h >> 33)
}

///|
#inline
fn bytes_eq_slice(
  a : FixedArray[Byte],
  aoff : Int32,
  b : FixedArray[Byte],
  boff : Int32,
  len : Int32,
) -> Bool {
  let mut i = 0
  while i + 8 <= len {
    if read_u64_le(a, aoff + i) != read_u64_le(b, boff + i) {
      return false
    }
    i += 8
  }
  while i < len {
    if a.unsafe_get(aoff + i) != b.unsafe_get(boff + i) {
      return false
    }
    i += 1
  }
  true
}

///|
#inline
fn hash_str(s : String) -> UInt64 {
  let len = s.length()
  if len == 0 {
    return HASH_MIX
  }
  let a = s.unsafe_get(0).to_uint64()
  let m = s.unsafe_get(len >> 1).to_uint64()
  let z = s.unsafe_get(len - 1).to_uint64()
  let h = (len.to_uint64() ^ (a << 16) ^ (m << 32) ^ (z << 48)) * HASH_MIX
  h ^ (h >> 33)
}

///|
#inline
fn encode_str_to_buf(s : String, dst : ByteBuf) -> Unit {
  let len = s.length()
  if len == 0 {
    return
  }
  let base_off = dst.len
  dst.reserve(len)
  if @simd.simd_utf16_ascii_copy(s, dst.data, base_off) {
    dst.len = base_off + len
    return
  }
  let utf8 = @utf8.encode(s)
  dst.push_bytes(utf8)
}

///|
/// Columnar adaptive dictionary string encoder.
#unsafe_cycle_free
pub struct StrEnc {
  priv mut state : StrEncState
  priv mut const_count : Int32
  priv mut const_str : String
  priv scratch_buf : ByteBuf
  priv arena : ByteBuf
  priv span_off : Array[Int32]
  priv span_len : Array[Int32]
  priv dict_strs : Array[String]
  priv mut slots : FixedArray[Int32]
  priv used_slots : Array[Int32]
  priv idx : ByteBuf
  priv len_enc : LenEnc
  priv raw_buf : ByteBuf
}

///|
/// Creates a new `StrEnc`.
pub fn StrEnc::new() -> StrEnc {
  {
    state: Empty,
    const_count: 0,
    const_str: "",
    scratch_buf: ByteBuf::new(),
    arena: ByteBuf::new(),
    span_off: [],
    span_len: [],
    dict_strs: [],
    slots: [],
    used_slots: [],
    idx: ByteBuf::new(),
    len_enc: LenEnc::new(),
    raw_buf: ByteBuf::new(),
  }
}

///|
/// Hints capacity for `n` additional strings.
pub fn StrEnc::reserve(self : StrEnc, n : Int32) -> Unit {
  match self.state {
    Raw => self.len_enc.reserve(n)
    Dict => self.idx.reserve(n)
    _ => ()
  }
}

///|
fn StrEnc::clear_dict(self : StrEnc) -> Unit {
  if !self.slots.is_empty() {
    for s in self.used_slots {
      self.slots.unsafe_set(s, -1)
    }
  }
  self.used_slots.clear()
  self.arena.clear()
  self.span_off.clear()
  self.span_len.clear()
  self.dict_strs.clear()
  self.idx.clear()
}

///|
fn StrEnc::dict_to_raw(
  self : StrEnc,
  b_data : FixedArray[Byte],
  b_off : Int32,
  b_len : Int32,
) -> Unit {
  let n = self.idx.len
  let mut raw_byte_n = b_len
  for i in 0..<n {
    let id = self.idx.data.unsafe_get(i).to_int()
    raw_byte_n += self.span_len.unsafe_get(id)
  }
  self.len_enc.reserve(n + 1)
  self.raw_buf.clear()
  self.raw_buf.reserve(raw_byte_n)
  for i in 0..<n {
    let id = self.idx.data.unsafe_get(i).to_int()
    let off = self.span_off.unsafe_get(id)
    let len = self.span_len.unsafe_get(id)
    self.len_enc.push(len)
    self.raw_buf.push_fixed(self.arena.data, off, len)
  }
  self.len_enc.push(b_len)
  self.raw_buf.push_fixed(b_data, b_off, b_len)
  self.clear_dict()
  self.state = Raw
}

///|
fn StrEnc::dict_insert_str(self : StrEnc, s : String) -> Unit {
  let mask = STR_SLOTS - 1
  let h = hash_str(s)
  let mut pos = (h >> 55).to_int() & mask
  while true {
    let slot_id = self.slots.unsafe_get(pos)
    if slot_id == -1 {
      let id = self.span_off.length()
      if id == DICT_MAX || (self.idx.len == 63 && id >= 62) {
        self.scratch_buf.clear()
        encode_str_to_buf(s, self.scratch_buf)
        self.dict_to_raw(self.scratch_buf.data, 0, self.scratch_buf.len)
        return
      }
      let off = self.arena.len
      encode_str_to_buf(s, self.arena)
      self.span_off.push(off)
      self.span_len.push(self.arena.len - off)
      self.dict_strs.push(s)
      self.slots.unsafe_set(pos, id)
      self.used_slots.push(pos)
      self.idx.push(id.to_byte())
      return
    }
    if self.dict_strs.unsafe_get(slot_id) == s {
      self.idx.push(slot_id.to_byte())
      return
    }
    pos = (pos + 1) & mask
  }
}

///|
fn StrEnc::const_to_dict(self : StrEnc, s : String) -> Unit {
  let n = self.const_count
  self.clear_dict()
  if self.slots.is_empty() {
    self.slots = FixedArray::make(STR_SLOTS, -1)
  }
  self.idx.reserve(n + 1)
  for _ in 0..<n {
    self.idx.push(b'\x00')
  }
  encode_str_to_buf(self.const_str, self.arena)
  self.span_off.push(0)
  self.span_len.push(self.arena.len)
  self.dict_strs.push(self.const_str)
  let mask = STR_SLOTS - 1
  let h0 = hash_str(self.const_str)
  let p0 = (h0 >> 55).to_int() & mask
  self.slots.unsafe_set(p0, 0)
  self.used_slots.push(p0)
  self.state = Dict
  self.dict_insert_str(s)
}

///|
/// Encodes a single `String`.
#inline
pub fn StrEnc::encode(self : StrEnc, s : String) -> Unit {
  match self.state {
    Raw => {
      let start = self.raw_buf.len
      encode_str_to_buf(s, self.raw_buf)
      self.len_enc.push(self.raw_buf.len - start)
    }
    Empty => {
      self.const_str = s
      self.const_count = 1
      self.state = Const
    }
    Const =>
      if s == self.const_str {
        self.const_count += 1
      } else {
        self.const_to_dict(s)
      }
    Dict => self.dict_insert_str(s)
  }
}

///|
/// Appends encoded string column bytes into `out` and resets state.
pub fn StrEnc::collect(self : StrEnc, out : Out) -> Unit {
  match self.state {
    Empty => return
    Const => {
      self.scratch_buf.clear()
      encode_str_to_buf(self.const_str, self.scratch_buf)
      let n = self.const_count
      let len = self.scratch_buf.len
      let lhs = len.to_uint64() + 3UL
      let rhs = n.to_uint64() * (len.to_uint64() + 1UL)
      if n >= SMALL && lhs < rhs {
        out.buf.push(STR_DICT)
        out.buf.push(b'\x00')
        self.len_enc.reserve(1)
        self.len_enc.push(len)
        self.len_enc.collect(out)
        out.buf.push_fixed(self.scratch_buf.data, 0, len)
      } else {
        out.buf.push(STR_RAW)
        self.len_enc.reserve(n)
        for _ in 0..<n {
          self.len_enc.push(len)
        }
        self.len_enc.collect(out)
        out.buf.reserve(n * len)
        for _ in 0..<n {
          out.buf.push_fixed(self.scratch_buf.data, 0, len)
        }
      }
    }
    Dict => {
      let n = self.idx.len
      let k = self.span_off.length()
      let ent = self.arena.len + k
      let bit_w = 32 - (k - 1).clz()
      let idx_est = n / 8 * bit_w + div_ceil((n & 7) * bit_w, 8)
      let lhs = (ent + idx_est + 2).to_uint64()
      let mut raw_byte_n = 0UL
      for i in 0..<n {
        let id = self.idx.data.unsafe_get(i).to_int()
        raw_byte_n += self.span_len.unsafe_get(id).to_uint64()
      }
      let use_dict = n >= SMALL && lhs < raw_byte_n + n.to_uint64()
      if use_dict {
        out.buf.push(STR_DICT)
        out.buf.push((k - 1).to_byte())
        self.len_enc.reserve(k)
        for len in self.span_len {
          self.len_enc.push(len)
        }
        self.len_enc.collect(out)
        out.buf.push_fixed(self.arena.data, 0, self.arena.len)
        if k > 1 {
          pack_byte_with_range(
            self.idx.data,
            0,
            n,
            b'\x00',
            (k - 1).to_byte(),
            out.buf,
            out.esc,
          )
        }
      } else {
        out.buf.push(STR_RAW)
        self.len_enc.reserve(n)
        for i in 0..<n {
          let id = self.idx.data.unsafe_get(i).to_int()
          self.len_enc.push(self.span_len.unsafe_get(id))
        }
        self.len_enc.collect(out)
        out.buf.reserve(raw_byte_n.to_int())
        for i in 0..<n {
          let id = self.idx.data.unsafe_get(i).to_int()
          out.buf.push_fixed(
            self.arena.data,
            self.span_off.unsafe_get(id),
            self.span_len.unsafe_get(id),
          )
        }
      }
      self.clear_dict()
    }
    Raw => {
      out.buf.push(STR_RAW)
      self.len_enc.collect(out)
      out.buf.push_fixed(self.raw_buf.data, 0, self.raw_buf.len)
      self.raw_buf.clear()
    }
  }
  self.state = Empty
  self.const_count = 0
  self.const_str = ""
}

///|
priv enum StrDecMode {
  Raw
  Dict
  Single
}

///|
fn check_utf8_boundaries(
  inp : In,
  off : Int32,
  total : Int32,
  len_dec : LenDec,
  n : Int32,
) -> Bool raise IcodeError {
  if @simd.simd_is_ascii(inp.data, off, total) {
    return true
  }
  try @utf8.decode(inp.raw[off:off + total]) catch {
    _ => raise Utf8
  } noraise {
    _ => ()
  }
  let mut end = 0
  let large_cur : Ref[Int32] = { val: 0, }
  for i in 0..<n {
    end += len_dec.at(i, large_cur)
    if end < total {
      let b = inp.data.unsafe_get(off + end)
      if (b & b'\xC0') == b'\x80' {
        raise Utf8
      }
    }
  }
  false
}

///|
fn decode_utf8_slice(
  raw : Bytes,
  off : Int32,
  len : Int32,
) -> String raise IcodeError {
  if len == 0 {
    return ""
  }
  try @utf8.decode(raw[off:off + len]) catch {
    _ => raise Utf8
  } noraise {
    s => s
  }
}

///|
/// Columnar adaptive dictionary string decoder.
#unsafe_cycle_free
pub struct StrDec {
  priv mut mode : StrDecMode
  priv mut is_ascii : Bool
  priv mut ascii_utf16 : Bytes
  priv len_dec : LenDec
  priv mut raw_bytes : Bytes
  priv mut raw_pos : Int32
  priv idx_buf : ByteBuf
  priv mut idx_col : ByteCol
  priv mut idx_pos : Int32
  priv mut single_str : String
  priv entries : Array[String]
}

///|
/// Creates a new `StrDec`.
pub fn StrDec::new() -> StrDec {
  {
    mode: Raw,
    is_ascii: false,
    ascii_utf16: b"",
    len_dec: LenDec::new(),
    raw_bytes: b"",
    raw_pos: 0,
    idx_buf: ByteBuf::new(),
    idx_col: ByteCol::empty(),
    idx_pos: 0,
    single_str: "",
    entries: [],
  }
}

///|
/// Reads `n` strings worth of columns from `inp`.
pub fn StrDec::populate(
  self : StrDec,
  inp : In,
  n : Int32,
) -> Unit raise IcodeError {
  if n == 0 {
    self.mode = Raw
    self.is_ascii = false
    self.ascii_utf16 = b""
    return
  }
  let mode_b = inp.byte()
  if mode_b == STR_RAW {
    self.mode = Raw
    self.len_dec.populate(inp, n)
    let total = self.len_dec.sum()
    let off = inp.take(total)
    let ascii = check_utf8_boundaries(inp, off, total, self.len_dec, n)
    if ascii && total <= 0x3FFF_FFFF {
      match @simd.simd_ascii_to_utf16le(inp.data, off, total) {
        Some(u16) => {
          self.is_ascii = true
          self.ascii_utf16 = u16
          self.raw_pos = 0
          return
        }
        None => ()
      }
    }
    self.is_ascii = false
    self.ascii_utf16 = b""
    self.raw_bytes = inp.raw
    self.raw_pos = off
    return
  }
  if mode_b == STR_DICT {
    self.is_ascii = false
    self.ascii_utf16 = b""
    let k = inp.byte().to_int() + 1
    if k > n {
      raise Packing
    }
    self.len_dec.populate(inp, k)
    let total = self.len_dec.sum()
    let raw_off = inp.take(total)
    if k == 1 {
      if total.to_uint64() * n.to_uint64() > inp.cap.to_uint64() {
        raise Len
      }
      self.single_str = if total == 0 {
        ""
      } else if total <= 0x3FFF_FFFF &&
        @simd.simd_is_ascii(inp.data, raw_off, total) {
        match @simd.simd_ascii_to_utf16le(inp.data, raw_off, total) {
          Some(u16) => u16.to_unchecked_string()
          None => decode_utf8_slice(inp.raw, raw_off, total)
        }
      } else {
        decode_utf8_slice(inp.raw, raw_off, total)
      }
      self.mode = Single
      return
    }
    let ascii = @simd.simd_is_ascii(inp.data, raw_off, total)
    let u16 = if ascii && total <= 0x3FFF_FFFF {
      @simd.simd_ascii_to_utf16le(inp.data, raw_off, total)
    } else {
      None
    }
    self.entries.clear()
    let dict_slots = FixedArray::make(STR_SLOTS, -1)
    let span_off = FixedArray::make(k, 0)
    let span_len = FixedArray::make(k, 0)
    let mut cur = raw_off
    let mut longest = 0
    for id in 0..<k {
      let len = self.len_dec.next()
      if len > longest {
        longest = len
      }
      let mask = STR_SLOTS - 1
      let h = hash_bytes(inp.data, cur, len)
      let mut pos = (h >> 55).to_int() & mask
      while dict_slots.unsafe_get(pos) != -1 {
        let prev = dict_slots.unsafe_get(pos)
        if span_len.unsafe_get(prev) == len &&
          bytes_eq_slice(
            inp.data,
            span_off.unsafe_get(prev),
            inp.data,
            cur,
            len,
          ) {
          raise Packing
        }
        pos = (pos + 1) & mask
      }
      dict_slots.unsafe_set(pos, id)
      span_off.unsafe_set(id, cur)
      span_len.unsafe_set(id, len)
      self.entries.push(
        match u16 {
          Some(buf) =>
            if len == 0 {
              ""
            } else {
              buf.to_unchecked_string(offset=(cur - raw_off) * 2, len=len * 2)
            }
          None => decode_utf8_slice(inp.raw, cur, len)
        },
      )
      cur += len
    }
    self.mode = Dict
    let (idx_col, bound) = unpack_byte(inp, n, self.idx_buf)
    self.idx_col = idx_col
    self.idx_pos = 0
    let fits = longest.to_uint64() * n.to_uint64() <= inp.cap.to_uint64()
    let bounded = k == DICT_MAX ||
      (match bound {
        Some(m) => m.to_int() < k
        None => false
      })
    let mut left = inp.cap
    let mut next_id = 0
    for pos in 0..<n {
      let i = idx_col.data.unsafe_get(idx_col.off + pos).to_int()
      if i > next_id || i >= k {
        raise Packing
      }
      if !fits {
        let elen = span_len.unsafe_get(i)
        if elen > left {
          raise Len
        }
        left -= elen
      }
      if i == next_id {
        next_id += 1
        if next_id == k &&
          bounded &&
          (
            fits ||
            longest.to_uint64() * (n - pos - 1).to_uint64() <= left.to_uint64()
          ) {
          return
        }
      }
    }
    if next_id != k {
      raise Packing
    }
    return
  }
  raise Packing
}

///|
/// Validates decoded strings (already validated in `populate`).
pub fn StrDec::validate(self : StrDec) -> Unit {
  ignore(self)
}

///|
/// Decodes the next string from the populated column.
#inline
pub fn StrDec::decode(self : StrDec) -> String {
  match self.mode {
    Single => self.single_str
    Dict => {
      let id = self.idx_col.data
        .unsafe_get(self.idx_col.off + self.idx_pos)
        .to_int()
      self.idx_pos += 1
      self.entries.unsafe_get(id)
    }
    Raw => {
      let len = self.len_dec.next()
      let start = self.raw_pos
      self.raw_pos = start + len
      if len == 0 {
        ""
      } else if self.is_ascii {
        self.ascii_utf16.to_unchecked_string(offset=start * 2, len=len * 2)
      } else {
        try! @utf8.decode(self.raw_bytes[start:start + len])
      }
    }
  }
}
