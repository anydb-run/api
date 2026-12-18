///|
/// VP8 boolean arithmetic encoder matching libwebp `VP8BitWriter` with 64-bit accumulator,
/// 4-byte SWAR bulk flush, and O(1) run-length carry.
#unsafe_cycle_free
priv struct BoolEncoder {
  buf : @buf.ByteBuf
  mut range : Int32
  mut value : UInt64
  mut run : Int32
  mut nb_bits : Int32
}

///|
fn BoolEncoder::new(cap~ : Int32 = 1024) -> BoolEncoder {
  { buf: ByteBuf(capacity=cap), range: 254, value: 0UL, run: 0, nb_bits: -32, }
}

///|
fn BoolEncoder::reset(self : BoolEncoder) -> Unit {
  self.buf.clear()
  self.range = 254
  self.value = 0UL
  self.run = 0
  self.nb_bits = -32
}

///|
#inline(never)
fn vp8_flush_byte(buf : @buf.ByteBuf, bits : Int32, run : Int32) -> Int32 {
  let byte_val = bits & 0xFF
  if byte_val != 0xFF {
    let carry = (bits & 0x100) != 0
    if carry && buf.length() > 0 {
      let last_idx = buf.length() - 1
      let d = buf.raw_data()
      d.unsafe_set(last_idx, (d.unsafe_get(last_idx).to_int() + 1).to_byte())
    }
    if run > 0 {
      let fill = if carry { b'\x00' } else { b'\xFF' }
      buf.reserve(run + 1)
      let d = buf.raw_data()
      let p = buf.length()
      d.fill(fill, start=p, end=p + run)
      d.unsafe_set(p + run, byte_val.to_byte())
      buf.set_length(p + run + 1)
    } else {
      buf.write_byte(byte_val.to_byte())
    }
    0
  } else {
    run + 1
  }
}

///|
#inline(never)
fn vp8_flush_bytes4(
  buf : @buf.ByteBuf,
  bits33 : UInt64,
  w : UInt32,
  run : Int32,
) -> Int32 {
  let carry = bits33 >> 32
  let inv = w ^ 0xFFFF_FFFFU
  let has_ff = ((inv - 0x0101_0101U) & w & 0x8080_8080U) != 0U
  if carry == 0UL && !has_ff && run == 0 {
    buf.reserve(4)
    let p = buf.length()
    buf.raw_data().unsafe_write_uint32_be(p, w)
    buf.set_length(p + 4)
    0
  } else {
    let mut r = run
    r = vp8_flush_byte(buf, (bits33 >> 24).to_int(), r)
    r = vp8_flush_byte(buf, ((w >> 16) & 0xFFU).reinterpret_as_int(), r)
    r = vp8_flush_byte(buf, ((w >> 8) & 0xFFU).reinterpret_as_int(), r)
    r = vp8_flush_byte(buf, (w & 0xFFU).reinterpret_as_int(), r)
    r
  }
}

///|
#inline(never)
fn BoolEncoder::flush(self : BoolEncoder) -> Unit {
  let s = 8 + self.nb_bits
  let bits33 = self.value >> s
  self.value = self.value - (bits33 << s)
  self.nb_bits -= 32
  self.run = vp8_flush_bytes4(self.buf, bits33, bits33.to_uint(), self.run)
}

///|
#inline(never)
fn BoolEncoder::flush8(self : BoolEncoder) -> Unit {
  let s = 32 + self.nb_bits
  let bits = (self.value >> s).to_int()
  self.value = self.value - (bits.to_uint64() << s)
  self.nb_bits -= 8
  self.run = vp8_flush_byte(self.buf, bits, self.run)
}

///|
#inline
fn BoolEncoder::renorm(self : BoolEncoder, new_r : Int32) -> Unit {
  if new_r < 127 {
    let r1 = new_r + 1
    let shift = r1.clz() - 24
    self.range = (r1 << shift) - 1
    self.value = self.value << shift
    let nb = self.nb_bits + shift
    self.nb_bits = nb
    if nb > 0 {
      self.flush()
    }
  } else {
    self.range = new_r
  }
}

///|
#inline
fn BoolEncoder::put_bit(self : BoolEncoder, bit : Int32, prob : Int32) -> Unit {
  let r = self.range
  let split = (r * prob) >> 8
  let new_r = if bit != 0 {
    self.value += (split + 1).to_uint64()
    r - (split + 1)
  } else {
    split
  }
  self.renorm(new_r)
}

///|
#inline
fn BoolEncoder::put_bit_0(self : BoolEncoder, prob : Int32) -> Unit {
  self.renorm((self.range * prob) >> 8)
}

///|
#inline
fn BoolEncoder::put_bit_1(self : BoolEncoder, prob : Int32) -> Unit {
  let r = self.range
  let split = (r * prob) >> 8
  self.value += (split + 1).to_uint64()
  self.renorm(r - (split + 1))
}

///|
#inline
fn BoolEncoder::put_bit_uniform(self : BoolEncoder, bit : Int32) -> Unit {
  let r = self.range
  let split = r >> 1
  let new_r = if bit != 0 {
    self.value += (split + 1).to_uint64()
    r - (split + 1)
  } else {
    split
  }
  if new_r < 127 {
    self.range = (new_r << 1) + 1
    self.value = self.value << 1
    let nb = self.nb_bits + 1
    self.nb_bits = nb
    if nb > 0 {
      self.flush()
    }
  } else {
    self.range = new_r
  }
}

///|
#inline
fn BoolEncoder::put_bits(self : BoolEncoder, val : Int32, n : Int32) -> Unit {
  let mut i = n - 1
  while i >= 0 {
    self.put_bit_uniform((val >> i) & 1)
    i -= 1
  }
}

///|
#inline
fn BoolEncoder::put_optional_signed(
  self : BoolEncoder,
  present : Bool,
  val : Int32,
  n : Int32,
) -> Unit {
  if !present {
    self.put_bit_uniform(0)
    return
  }
  self.put_bit_uniform(1)
  let mag = if val < 0 { -val } else { val }
  self.put_bits(mag, n)
  self.put_bit_uniform(if val < 0 { 1 } else { 0 })
}

///|
fn BoolEncoder::finish(self : BoolEncoder) -> Unit {
  while self.nb_bits > -24 {
    self.flush8()
  }
  let pad = -15 - self.nb_bits
  for _ in 0..<pad {
    self.put_bit_uniform(0)
  }
  while self.nb_bits > -24 {
    self.flush8()
  }
  self.nb_bits = -24
  self.flush8()
}
