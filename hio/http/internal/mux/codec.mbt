///|
/// One immutable binary trie for HPACK and QPACK. A negative edge is a leaf.
let trie : FixedArray[Int32] = {
  let tree = FixedArray::make(1024, 0)
  let mut next = 2
  for sym in 0..<257 {
    let mut node = 0
    for bit = widths[sym] - 1; bit >= 0; bit = bit - 1 {
      let edge = node + ((codes[sym] >> bit) & 1)
      if bit == 0 {
        tree[edge] = -1 - sym
      } else {
        if tree[edge] == 0 {
          tree[edge] = next
          next += 2
        }
        node = tree[edge]
      }
    }
  }
  tree
}

///|
fn unhuffman(src : BytesView) -> Bytes raise {
  let buf = Buffer()
  let mut node = 0
  let mut pad = 0
  let mut ones = true
  for b in src {
    for bit = 7; bit >= 0; bit = bit - 1 {
      let n = (b.to_int() >> bit) & 1
      node = trie[node + n]
      if node < 0 {
        guard node != -257 else { fail("unexpected Huffman EOS") }
        buf.write_byte((-1 - node).to_byte())
        node = 0
        pad = 0
        ones = true
      } else {
        pad += 1
        ones = ones && n == 1
      }
    }
  }
  guard pad <= 7 && ones else { fail("invalid Huffman padding") }
  buf.to_bytes()
}

///|
priv struct Cursor {
  src : BytesView
  mut pos : Int32
}

///|
fn Cursor::integer(self : Cursor, bits : Int32) -> Int32 raise {
  guard self.pos < self.src.length() else { fail("missing integer") }
  let mask = (1 << bits) - 1
  let mut v = self.src[self.pos].to_int() & mask
  self.pos += 1
  if v < mask {
    return v
  }
  for shift = 0; shift <= 21 && self.pos < self.src.length(); shift = shift + 7 {
    let b = self.src[self.pos].to_int()
    self.pos += 1
    v += (b & 127) << shift
    if b < 128 {
      return v
    }
  }
  fail("invalid header integer")
}

///|
fn Cursor::string(self : Cursor, bits : Int32) -> String raise {
  guard self.pos < self.src.length() else { fail("missing string") }
  let h = (self.src[self.pos].to_int() & (1 << bits)) != 0
  let n = self.integer(bits)
  let start = self.pos
  guard n <= self.src.length() - start else { fail("truncated string") }
  self.pos += n
  let raw = self.src[start:self.pos]
  if h {
    @utf8.decode(unhuffman(raw))
  } else {
    @utf8.decode(raw)
  }
}

///|
/// HPACK starts at 4096 before SETTINGS is acknowledged. HTTP/3 advertises
/// zero dynamic capacity, so no blocked field sections or cross-stream waits.
pub struct Decoder {
  priv q : Bool
  priv dynamic : Array[(String, String, Int32)]
  priv mut size : Int32
  priv mut capacity : Int32
}

///|
pub fn Decoder::new(h3~ : Bool) -> Decoder {
  { q: h3, dynamic: [], size: 0, capacity: if h3 { 0 } else { 4096 }, }
}

///|
fn Decoder::evict(self : Decoder, room : Int32) -> Unit {
  while self.size > room && self.dynamic.length() > 0 {
    self.size -= self.dynamic[0].2
    ignore(self.dynamic.remove(0))
  }
}

///|
fn Decoder::lookup(self : Decoder, idx : Int32) -> (String, String) raise {
  if self.q {
    guard idx < qpack.length() else { fail("bad QPACK index") }
    return qpack[idx]
  }
  guard idx > 0 else { fail("zero HPACK index") }
  if idx <= hpack.length() {
    return hpack[idx - 1]
  }
  let i = self.dynamic.length() - (idx - hpack.length())
  guard i >= 0 else { fail("bad HPACK index") }
  let (k, v, _) = self.dynamic[i]
  (k, v)
}

///|
pub fn Decoder::decode(
  self : Decoder,
  src : BytesView,
  limit : Int32,
  count : Int32,
) -> Array[(String, String)] raise {
  guard src.length() <= limit else { fail("header limit") }
  let c = Cursor::{ src, pos: 0, }
  if self.q {
    guard c.integer(8) == 0 && c.integer(7) == 0 else {
      fail("dynamic QPACK disabled")
    }
  }
  let fields = []
  let mut left = limit
  while c.pos < src.length() {
    let tag = src[c.pos].to_int()
    let insert = !self.q && tag >= 64 && tag < 128
    let (k, v) = if self.q {
      if tag >= 192 {
        self.lookup(c.integer(6))
      } else if tag >= 80 && tag < 128 && (tag & 16) != 0 {
        let (name, _) = self.lookup(c.integer(4))
        (name, c.string(7))
      } else if tag >= 32 && tag < 64 {
        let name = c.string(3)
        (name, c.string(7))
      } else {
        fail("invalid QPACK representation")
      }
    } else if tag >= 128 {
      self.lookup(c.integer(7))
    } else if tag >= 32 && tag < 64 {
      let cap = c.integer(5)
      guard fields.is_empty() && cap <= 4096 else {
        fail("invalid HPACK size update")
      }
      self.capacity = cap
      self.evict(cap)
      continue
    } else {
      let idx = c.integer(if insert { 6 } else { 4 })
      let name = if idx == 0 { c.string(7) } else { self.lookup(idx).0 }
      (name, c.string(7))
    }
    let size = @utf8.encode(k).length() + @utf8.encode(v).length() + 32
    guard size <= left && fields.length() < count else {
      fail("decoded header limit")
    }
    left -= size
    if insert {
      self.evict(self.capacity - size)
      if size <= self.capacity {
        self.size += size
        self.dynamic.push((k, v, size))
      }
    }
    fields.push((k, v))
  }
  fields
}

///|
fn ascii_lower_if_needed(s : String) -> String {
  for i in 0..<s.length() {
    let c = s.unsafe_get(i).to_int()
    if c >= 65 && c <= 90 {
      return s.to_lower()
    }
  }
  s
}

///|
fn put_str(out : @buf.ByteBuf, s : String, bits : Int32, tag : Int32) -> Unit {
  let mask = (1 << bits) - 1
  let mut n = @buf.utf8_byte_length(s)
  if n < mask {
    out.write_byte((tag | n).to_byte())
  } else {
    out.write_byte((tag | mask).to_byte())
    n -= mask
    while n >= 128 {
      out.write_byte(((n & 127) | 128).to_byte())
      n = n >> 7
    }
    out.write_byte(n.to_byte())
  }
  out.write_string_utf8(s)
}

///|
fn encode(
  status : Int32,
  headers : @base.Headers,
  q : Bool,
) -> Bytes raise @srv.HttpError {
  let out = @buf.ByteBuf::ByteBuf(capacity=256)
  if q {
    out.write_bytesview(b"\x00\x00")
  }
  if status == 200 {
    out.write_byte(if q { b'\xd9' } else { b'\x88' })
  } else {
    // Static name reference to :status (QPACK 25, HPACK 8).
    out.write_bytesview(if q { b"\x5f\x0a" } else { b"\x08" })
    put_str(out, status.to_string(), 7, 0)
  }
  for (key, v) in headers.entries() {
    let k = ascii_lower_if_needed(key)
    if forbidden(k) || k == "te" {
      continue
    }
    guard @base.is_token(k) && !@base.has_ctl_or_crlf(v) else {
      raise IoError("invalid response header")
    }
    if q {
      put_str(out, k, 3, 32)
    } else {
      out.write_byte(b'\x00')
      put_str(out, k, 7, 0)
    }
    put_str(out, v, 7, 0)
  }
  out.to_bytes()
}
