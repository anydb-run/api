///|
fn new_vp8l_bit_reader(
  data : Bytes,
  start : Int32,
  len : Int32,
) -> @core.Vp8lBitReader raise WebpError {
  if len < 0 || start < 0 || start + len > data.length() {
    raise TruncatedInput
  }
  @core.Vp8lBitReader::new_raw(data, start, len)
}

///|
#inline
fn vp8l_br_read_bits(
  br : @core.Vp8lBitReader,
  n : Int32,
) -> Int32 raise WebpError {
  let v = br.read_bits_status(n)
  if v < 0 {
    raise TruncatedInput
  }
  v
}

///|
/// LSB-first 64-bit VP8L bitstream writer into `ByteBuf`.
#unsafe_cycle_free
priv struct Vp8lBitWriter {
  buf : @buf.ByteBuf
  mut acc : UInt64
  mut used : Int32
}

///|
fn Vp8lBitWriter::new(cap~ : Int32 = 4096) -> Vp8lBitWriter {
  { buf: ByteBuf(capacity=cap), acc: 0UL, used: 0, }
}

///|
fn Vp8lBitWriter::reset(self : Vp8lBitWriter) -> Unit {
  self.buf.clear()
  self.acc = 0UL
  self.used = 0
}

///|
#inline
fn Vp8lBitWriter::put_bits(
  self : Vp8lBitWriter,
  val : UInt32,
  n : Int32,
) -> Unit {
  if n <= 0 {
    return
  }
  let mask = (1UL << n) - 1UL
  self.acc = self.acc | ((val.to_uint64() & mask) << self.used)
  self.used += n
  if self.used >= 32 {
    self.buf.write_uint32_le(self.acc.to_uint())
    self.acc = self.acc >> 32
    self.used -= 32
  }
}

///|
fn Vp8lBitWriter::finish(self : Vp8lBitWriter) -> Unit {
  while self.used > 0 {
    self.buf.write_byte(self.acc.to_byte())
    self.acc = self.acc >> 8
    self.used -= 8
  }
  self.used = 0
  self.acc = 0UL
}
