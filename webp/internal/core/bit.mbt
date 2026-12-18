///|
/// High-throughput VP8 boolean arithmetic decoder.
///
/// Uses a 56-bit `UInt64` shift register loaded 4 bytes at a time,
/// branchless split calculation, and `clz` normalization.
#unsafe_cycle_free
pub(all) struct BoolDecoder {
  data : Bytes
  mut pos : Int32
  end : Int32
  mut value : UInt64
  mut range : Int32 // stored as range - 1, in [127, 254]
  mut bits : Int32
  mut eof : Bool
}

///|
/// Creates a `BoolDecoder` over `data[start..start+len]`.
pub fn BoolDecoder::new_raw(
  data : Bytes,
  start : Int32,
  len : Int32,
) -> BoolDecoder {
  let d : BoolDecoder = {
    data,
    pos: start,
    end: start + len,
    value: 0UL,
    range: 254,
    bits: -8,
    eof: false,
  }
  d.refill()
  d
}

///|
/// Refills the boolean decoder shift register from `data`.
#inline(never)
pub fn BoolDecoder::refill(self : BoolDecoder) -> Unit {
  let rem = self.end - self.pos
  if rem >= 4 {
    let w = @buf.read_uint32_be(self.data, self.pos).to_uint64()
    self.value = self.value | (w << (24 - self.bits))
    self.pos += 4
    self.bits += 32
  } else if rem > 0 {
    let p = self.pos
    self.value = self.value |
      (self.data.unsafe_get(p).to_uint64() << (48 - self.bits))
    self.pos = p + 1
    self.bits += 8
  } else if !self.eof {
    self.bits += 8
    self.eof = true
  } else {
    self.bits = 0
  }
}

///|
/// Decodes one boolean symbol with probability `prob` (`0..=255`).
#inline
pub fn BoolDecoder::read_bit(self : BoolDecoder, prob : Int32) -> Int32 {
  if self.bits < 0 {
    self.refill()
  }
  let range = self.range
  let split = (range * prob) >> 8
  let bigsplit = (split + 1).to_uint64() << 56
  if self.value >= bigsplit {
    let r = range - split
    let mut val = self.value - bigsplit
    if r < 128 {
      let shift = r.clz() - 24
      val = val << shift
      self.bits -= shift
      self.range = (r << shift) - 1
    } else {
      self.range = r - 1
    }
    self.value = val
    1
  } else {
    let r = split + 1
    if r < 128 {
      let shift = r.clz() - 24
      self.value = self.value << shift
      self.bits -= shift
      self.range = (r << shift) - 1
    } else {
      self.range = split
    }
    0
  }
}

///|
/// Decodes an equiprobable (`prob = 128`) boolean flag.
#inline
pub fn BoolDecoder::read_flag(self : BoolDecoder) -> Bool {
  if self.bits < 0 {
    self.refill()
  }
  let range = self.range
  let split = range >> 1
  let bigsplit = (split + 1).to_uint64() << 56
  if self.value >= bigsplit {
    let r = range - split
    self.value = (self.value - bigsplit) << 1
    self.bits -= 1
    self.range = (r << 1) - 1
    true
  } else {
    let r = split + 1
    if r < 128 {
      self.value = self.value << 1
      self.bits -= 1
      self.range = (r << 1) - 1
    } else {
      self.range = 127
    }
    false
  }
}

///|
/// Decodes an `n`-bit unsigned literal MSB-first.
#inline
pub fn BoolDecoder::read_literal(self : BoolDecoder, n : Int32) -> Int32 {
  let mut v = 0
  let mut value = self.value
  let mut range = self.range
  let mut bits = self.bits
  for _ in 0..<n {
    if bits < 0 {
      self.value = value
      self.bits = bits
      self.refill()
      value = self.value
      bits = self.bits
    }
    let split = range >> 1
    let bigsplit = (split + 1).to_uint64() << 56
    if value >= bigsplit {
      let r = range - split
      value = (value - bigsplit) << 1
      bits -= 1
      range = (r << 1) - 1
      v = (v << 1) | 1
    } else {
      let r = split + 1
      if r < 128 {
        value = value << 1
        bits -= 1
        range = (r << 1) - 1
      } else {
        range = 127
      }
      v = v << 1
    }
  }
  self.value = value
  self.range = range
  self.bits = bits
  v
}

///|
/// Decodes a flag followed by an optional signed `n`-bit integer.
#inline
pub fn BoolDecoder::read_optional_signed(
  self : BoolDecoder,
  n : Int32,
) -> Int32 {
  if !self.read_flag() {
    return 0
  }
  let mag = self.read_literal(n)
  if self.read_flag() {
    -mag
  } else {
    mag
  }
}

///|
/// Walks a binary probability tree with a `Bytes` probability table.
#inline
pub fn BoolDecoder::read_tree(
  self : BoolDecoder,
  tree : ReadOnlyArray[Int32],
  probs : Bytes,
  prob_off : Int32,
) -> Int32 {
  let mut idx = 0
  for ;; {
    let bit = self.read_bit(probs.unsafe_get(prob_off + (idx >> 1)).to_int())
    let next = tree.unsafe_get(idx + bit)
    if next <= 0 {
      return -next
    }
    idx = next
  }
}

///|
/// Walks a binary probability tree with a mutable `FixedArray` probability table.
#inline
pub fn BoolDecoder::read_tree_fixed(
  self : BoolDecoder,
  tree : ReadOnlyArray[Int32],
  probs : FixedArray[Int32],
  prob_off : Int32,
) -> Int32 {
  let mut idx = 0
  for ;; {
    let bit = self.read_bit(probs.unsafe_get(prob_off + (idx >> 1)))
    let next = tree.unsafe_get(idx + bit)
    if next <= 0 {
      return -next
    }
    idx = next
  }
}

///|
/// LSB-first 64-bit VP8L bitstream reader.
#unsafe_cycle_free
pub(all) struct Vp8lBitReader {
  data : Bytes
  mut pos : Int32
  end : Int32
  mut buf : UInt64
  mut bits : Int32
}

///|
/// Creates a `Vp8lBitReader` over `data[start..start+len]`.
pub fn Vp8lBitReader::new_raw(
  data : Bytes,
  start : Int32,
  len : Int32,
) -> Vp8lBitReader {
  let r : Vp8lBitReader = {
    data,
    pos: start,
    end: start + len,
    buf: 0UL,
    bits: 0,
  }
  r.fill()
  r
}

///|
/// Refills the 64-bit LSB-first VP8L bit buffer.
#inline
pub fn Vp8lBitReader::fill(self : Vp8lBitReader) -> Unit {
  while self.bits <= 32 && self.pos + 4 <= self.end {
    let w = @buf.read_uint32_le(self.data, self.pos).to_uint64()
    self.buf = self.buf | (w << self.bits)
    self.pos += 4
    self.bits += 32
  }
  while self.bits <= 56 && self.pos < self.end {
    self.buf = self.buf |
      (self.data.unsafe_get(self.pos).to_uint64() << self.bits)
    self.pos += 1
    self.bits += 8
  }
}

///|
/// Reads `n` LSB-first bits, returning `-1` on EOF.
#inline
pub fn Vp8lBitReader::read_bits_status(
  self : Vp8lBitReader,
  n : Int32,
) -> Int32 {
  if n == 0 {
    return 0
  }
  if self.bits < n {
    self.fill()
    if self.bits < n {
      return -1
    }
  }
  let v = (self.buf & ((1UL << n) - 1UL)).to_int()
  self.buf = self.buf >> n
  self.bits -= n
  v
}

///|
/// Root Huffman lookup table bit width (`9`).
pub const HUFF_ROOT_BITS : Int32 = 9

///|
/// Root Huffman lookup table size (`512`).
pub const HUFF_ROOT_SIZE : Int32 = 512

///|
/// Root Huffman lookup table mask (`0x1FF`).
pub const HUFF_ROOT_MASK : Int32 = 0x1FF

///|
/// Two-level canonical Huffman lookup table (9-bit root + overflow subtable).
/// Entry format: `(len << 16) | sym` when `len > 0`; if bit 31 is set (`< 0`),
/// lower 16 bits = subtable base offset and bits `16..23` = subtable bit width.
#unsafe_cycle_free
pub(all) struct HuffTable {
  trivial_sym : Int32
  is_trivial : Bool
  table : FixedArray[Int32]
}

///|
/// Out-of-line slow path refilling a `Vp8lBitReader`.
#inline(never)
pub fn vp8l_br_fill_slow(br : Vp8lBitReader) -> Unit {
  br.fill()
}

///|
/// Ensures at least `need` bits are buffered in `br`, using fast 64-bit/32-bit reload when possible.
#inline
pub fn vp8l_br_ensure(
  br : Vp8lBitReader,
  br_data : Bytes,
  br_end : Int32,
  need : Int32,
) -> Unit {
  if br.bits < need {
    if br.bits < 56 && br.pos + 8 <= br_end {
      br.buf = br.buf | (@buf.read_uint64_le(br_data, br.pos) << br.bits)
      br.pos += (63 - br.bits) >> 3
      br.bits = br.bits | 56
    } else if br.pos + 4 <= br_end {
      br.buf = br.buf |
        (@buf.read_uint32_le(br_data, br.pos).to_uint64() << br.bits)
      br.pos += 4
      br.bits += 32
    } else {
      vp8l_br_fill_slow(br)
    }
  }
}
