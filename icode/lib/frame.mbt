///|
#unsafe_cycle_free
priv struct Node {
  mut payload : Int32
  field_n : Int32
  mut child : Int32
}

///|
fn varint_len(v : UInt64) -> Int32 {
  (63 - (v | 1UL).clz()) / 7 + 1
}

///|
fn varint_put(out : ByteBuf, v : UInt64) -> Unit {
  let mut val = v
  while val >= 0x80UL {
    out.push((val & 0x7FUL).to_byte() | b'\x80')
    val = val >> 7
  }
  out.push(val.to_byte())
}

///|
fn Node::write(self : Node, put : (UInt64) -> Unit) -> Unit {
  let flag = (if self.payload > 0 { 2UL } else { 0UL }) |
    (if self.child > 0 { 1UL } else { 0UL })
  put((self.field_n.to_uint64() << 2) | flag)
  if self.payload > 0 {
    put(self.payload.to_uint64())
  }
  if self.child > 0 {
    put(self.child.to_uint64())
  }
}

///|
/// Reusable encoder output holding payload bytes, scratch escape bytes, and struct metadata.
#unsafe_cycle_free
pub struct Out {
  priv buf : ByteBuf
  priv esc : ByteBuf
  priv plane : ByteBuf
  priv meta : Array[Node]
  priv mut meta_len : Int32
}

///|
/// Creates a reusable encoder output buffer.
pub fn Out::new() -> Out {
  {
    buf: ByteBuf::new(),
    esc: ByteBuf::new(),
    plane: ByteBuf::new(),
    meta: [],
    meta_len: 0,
  }
}

///|
/// Clears the output buffer and metadata stack for reuse.
pub fn Out::clear(self : Out) -> Unit {
  self.buf.clear()
  self.meta.clear()
  self.meta_len = 0
}

///|
/// Opens a preorder struct metadata node for `field_n` live fields.
pub fn Out::node(self : Out, field_n : Int32) -> Int32 {
  let i = self.meta.length()
  self.meta.push({ payload: self.buf.len, field_n, child: self.meta_len, })
  i
}

///|
/// Closes the struct metadata node opened at index `i`.
pub fn Out::node_end(self : Out, i : Int32) -> Unit {
  let node = self.meta[i]
  node.payload = self.buf.len - node.payload
  node.child = self.meta_len - node.child
  node.write(v => self.meta_len = self.meta_len + varint_len(v))
}

///|
/// Appends struct metadata and reverse-varint trailer, then returns the encoded `Bytes`.
pub fn Out::finish(self : Out) -> Bytes {
  if self.meta_len == 0 {
    self.buf.push(b'\x00')
    return self.buf.to_bytes()
  }
  self.buf.reserve(self.meta_len + varint_len(self.meta_len.to_uint64()))
  for node in self.meta {
    node.write(v => varint_put(self.buf, v))
  }
  let mark = self.buf.len
  varint_put(self.buf, self.meta_len.to_uint64())
  self.buf.reverse_range(mark, self.buf.len)
  self.buf.to_bytes()
}

///|
/// Decoder input bounded independently by payload and descendant metadata at every struct node.
#unsafe_cycle_free
pub struct In {
  priv raw : Bytes
  priv data : FixedArray[Byte]
  priv scratch : IntScratch
  priv mut buf_pos : Int32
  priv buf_end : Int32
  priv mut meta_pos : Int32
  priv meta_end : Int32
  priv cap : Int32
}

///|
fn varint_read_rev(
  data : FixedArray[Byte],
  buf_pos : Int32,
  end_ref : Ref[Int32],
  eof_err : IcodeError,
  bad_err : IcodeError,
) -> UInt64 raise IcodeError {
  let mut v = 0UL
  let mut shift = 0
  while shift < 64 {
    if end_ref.val <= buf_pos {
      raise eof_err
    }
    end_ref.val -= 1
    let b = data.unsafe_get(end_ref.val)
    if (shift == 63 && b > b'\x01') || (shift != 0 && b == b'\x00') {
      raise bad_err
    }
    v = v | ((b & b'\x7F').to_uint64() << shift)
    if b < b'\x80' {
      return v
    }
    shift += 7
  }
  raise bad_err
}

///|
fn varint_read_fwd(
  data : FixedArray[Byte],
  pos_ref : Ref[Int32],
  end : Int32,
  eof_err : IcodeError,
  bad_err : IcodeError,
) -> UInt64 raise IcodeError {
  let mut v = 0UL
  let mut shift = 0
  while shift < 64 {
    if pos_ref.val >= end {
      raise eof_err
    }
    let b = data.unsafe_get(pos_ref.val)
    pos_ref.val += 1
    if (shift == 63 && b > b'\x01') || (shift != 0 && b == b'\x00') {
      raise bad_err
    }
    v = v | ((b & b'\x7F').to_uint64() << shift)
    if b < b'\x80' {
      return v
    }
    shift += 7
  }
  raise bad_err
}

///|
fn varint_get(
  data : FixedArray[Byte],
  pos_ref : Ref[Int32],
  end : Int32,
  eof_err : IcodeError,
  bad_err : IcodeError,
) -> Int32 raise IcodeError {
  let v = varint_read_fwd(data, pos_ref, end, eof_err, bad_err)
  if v > 2147483647UL {
    raise bad_err
  }
  v.to_int()
}

///|
/// Parses an icode frame header/trailer and enforces `max_len`.
pub fn In::frame(raw : Bytes, max_len : Int32) -> In raise IcodeError {
  if max_len < 0 || max_len > MAX_LEN {
    raise Len
  }
  let data = raw.to_fixedarray()
  let end_ref : Ref[Int32] = { val: data.length(), }
  let len_u64 = varint_read_rev(data, 0, end_ref, Eof, Meta)
  let raw_end = end_ref.val
  if len_u64 > raw_end.to_uint64() {
    raise Meta
  }
  let len = len_u64.to_int()
  let start = raw_end - len
  {
    raw,
    data,
    scratch: IntScratch::new(),
    buf_pos: 0,
    buf_end: start,
    meta_pos: start,
    meta_end: raw_end,
    cap: max_len,
  }
}

///|
/// Checks that `n` does not exceed the per-column decode limit.
pub fn In::check_len(self : In, n : Int32) -> Unit raise IcodeError {
  if n < 0 || n > self.cap {
    raise Len
  }
}

///|
/// Verifies both payload and metadata slices of this scope were completely consumed.
pub fn In::finish(self : In) -> Unit raise IcodeError {
  if self.buf_pos != self.buf_end || self.meta_pos != self.meta_end {
    raise Trailing
  }
}

///|
/// Takes `n` bytes from the payload cursor, returning `(offset, len)` into `self.data`.
fn In::take(self : In, n : Int32) -> Int32 raise IcodeError {
  if n < 0 || n > self.buf_end - self.buf_pos {
    raise Eof
  }
  let off = self.buf_pos
  self.buf_pos += n
  off
}

///|
/// Reads a single byte from the payload cursor.
fn In::byte(self : In) -> Byte raise IcodeError {
  if self.buf_pos >= self.buf_end {
    raise Eof
  }
  let b = self.data.unsafe_get(self.buf_pos)
  self.buf_pos += 1
  b
}

///|
/// Peeks the next unread payload byte if available.
fn In::peek_byte(self : In) -> Byte? {
  if self.buf_pos < self.buf_end {
    Some(self.data.unsafe_get(self.buf_pos))
  } else {
    None
  }
}

///|
/// Verifies unknown trailing columns at struct node boundaries when `written <= known`.
pub fn In::finish_node(
  self : In,
  written : Int32,
  known : Int32,
) -> Unit raise IcodeError {
  if written <= known {
    self.finish()
  }
}

///|
/// Reads one compact struct node header, validates `required` prefix, and returns `(sub_in, field_n)`.
pub fn In::node(self : In, required : Int32) -> (In, Int32) raise IcodeError {
  let mpos : Ref[Int32] = { val: self.meta_pos, }
  let hdr = varint_read_fwd(self.data, mpos, self.meta_end, Meta, Meta)
  let field_n_u64 = hdr >> 2
  if field_n_u64 > 2147483647UL {
    raise Meta
  }
  let field_n = field_n_u64.to_int()
  let len = if (hdr & 2UL) != 0UL {
    let v = varint_get(self.data, mpos, self.meta_end, Meta, Meta)
    if v == 0 {
      raise Meta
    }
    v
  } else {
    0
  }
  let child = if (hdr & 1UL) != 0UL {
    let v = varint_get(self.data, mpos, self.meta_end, Meta, Meta)
    if v == 0 {
      raise Meta
    }
    v
  } else {
    0
  }
  self.meta_pos = mpos.val
  if child > self.meta_end - self.meta_pos {
    raise Meta
  }
  let child_start = self.meta_pos
  let child_end = child_start + child
  self.meta_pos = child_end
  if field_n < required {
    raise Eof
  }
  let buf_off = self.take(len)
  (
    {
      raw: self.raw,
      data: self.data,
      scratch: self.scratch,
      buf_pos: buf_off,
      buf_end: buf_off + len,
      meta_pos: child_start,
      meta_end: child_end,
      cap: self.cap,
    },
    field_n,
  )
}
