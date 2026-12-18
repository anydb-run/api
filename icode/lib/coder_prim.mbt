///|
/// Zero-byte encoder for `Unit`.
#unsafe_cycle_free
pub struct UnitEnc {}

///|
/// Creates a `UnitEnc`.
pub fn UnitEnc::new() -> UnitEnc {
  UnitEnc::{ }
}

///|
/// Reserves space for `n` `Unit` values.
#inline
pub fn UnitEnc::reserve(self : UnitEnc, n : Int32) -> Unit {
  ignore((self, n))
}

///|
/// Encodes a `Unit` value.
#inline
pub fn UnitEnc::encode(self : UnitEnc, v : Unit) -> Unit {
  ignore((self, v))
}

///|
/// Flushes `UnitEnc` into `out` (no-op).
pub fn UnitEnc::collect(self : UnitEnc, out : Out) -> Unit {
  ignore((self, out))
}

///|
/// Zero-byte decoder for `Unit`.
#unsafe_cycle_free
pub struct UnitDec {}

///|
/// Creates a `UnitDec`.
pub fn UnitDec::new() -> UnitDec {
  UnitDec::{ }
}

///|
/// Populates `n` `Unit` values from `inp`.
pub fn UnitDec::populate(self : UnitDec, inp : In, n : Int32) -> Unit {
  ignore((self, inp, n))
}

///|
/// Validates `UnitDec` (no-op).
pub fn UnitDec::validate(self : UnitDec) -> Unit {
  ignore(self)
}

///|
/// Decodes the next `Unit` value.
#inline
pub fn UnitDec::decode(self : UnitDec) -> Unit {
  ignore(self)
}

///|
pub impl Encode for Unit with fn icode_enc() {
  let e = UnitEnc::new()
  AnyEnc::new(reserve=n => e.reserve(n), encode=v => e.encode(v), collect=o => {
    e.collect(o)
  })
}

///|
pub impl Decode for Unit with fn icode_dec() {
  let d = UnitDec::new()
  AnyDec::new(
    populate=(inp, n) => d.populate(inp, n),
    validate=() => d.validate(),
    decode=() => d.decode(),
  )
}

///|
/// Columnar bit-packed `Bool` encoder.
#unsafe_cycle_free
pub struct BoolEnc {
  priv buf : ByteBuf
}

///|
/// Creates a `BoolEnc`.
pub fn BoolEnc::new() -> BoolEnc {
  { buf: ByteBuf::new(), }
}

///|
/// Reserves capacity for `n` booleans.
#inline
pub fn BoolEnc::reserve(self : BoolEnc, n : Int32) -> Unit {
  self.buf.reserve(n)
}

///|
/// Encodes a single `Bool`.
#inline
pub fn BoolEnc::encode(self : BoolEnc, v : Bool) -> Unit {
  self.buf.push(if v { b'\x01' } else { b'\x00' })
}

///|
/// Flushes bit-packed boolean bytes into `out`.
pub fn BoolEnc::collect(self : BoolEnc, out : Out) -> Unit {
  pack_bool(self.buf.data, 0, self.buf.len, out.buf)
  self.buf.clear()
}

///|
/// Columnar validated `Bool` decoder.
#unsafe_cycle_free
pub struct BoolDec {
  priv buf : ByteBuf
  priv mut col : ByteCol
  priv mut pos : Int32
}

///|
/// Creates a `BoolDec`.
pub fn BoolDec::new() -> BoolDec {
  { buf: ByteBuf::new(), col: ByteCol::empty(), pos: 0, }
}

///|
/// Reads `n` boolean bits from `inp` and checks `0`/`1` bit patterns.
pub fn BoolDec::populate(
  self : BoolDec,
  inp : In,
  n : Int32,
) -> Unit raise IcodeError {
  let (col, bound) = unpack_byte(inp, n, self.buf)
  self.col = col
  self.pos = 0
  if n != 0 {
    let may_gt1 = match bound {
      Some(m) => m > b'\x01'
      None => true
    }
    if may_gt1 && @simd.simd_minmax(col.data, col.off, n).1 > b'\x01' {
      raise BitPattern
    }
  }
}

///|
/// Reads `n` boolean tags from `inp` and returns the number of `true` entries.
pub fn BoolDec::populate_count(
  self : BoolDec,
  inp : In,
  n : Int32,
) -> Int32 raise IcodeError {
  let (col, count) = unpack_bool_count(inp, n, self.buf)
  self.col = col
  self.pos = 0
  count
}

///|
/// Validates decoded booleans (checked during `populate`).
pub fn BoolDec::validate(self : BoolDec) -> Unit {
  ignore(self)
}

///|
/// Decodes the next `Bool`.
#inline
pub fn BoolDec::decode(self : BoolDec) -> Bool {
  let b = self.col.data.unsafe_get(self.col.off + self.pos)
  self.pos += 1
  b != b'\x00'
}

///|
pub impl Encode for Bool with fn icode_enc() {
  let e = BoolEnc::new()
  AnyEnc::new(reserve=n => e.reserve(n), encode=v => e.encode(v), collect=o => {
    e.collect(o)
  })
}

///|
pub impl Decode for Bool with fn icode_dec() {
  let d = BoolDec::new()
  AnyDec::new(
    populate=(inp, n) => d.populate(inp, n),
    validate=() => d.validate(),
    decode=() => d.decode(),
  )
}

///|
/// Columnar `Byte` encoder.
#unsafe_cycle_free
pub struct ByteEnc {
  priv buf : ByteBuf
}

///|
/// Creates a `ByteEnc`.
pub fn ByteEnc::new() -> ByteEnc {
  { buf: ByteBuf::new(), }
}

///|
/// Reserves capacity for `n` bytes.
#inline
pub fn ByteEnc::reserve(self : ByteEnc, n : Int32) -> Unit {
  self.buf.reserve(n)
}

///|
/// Encodes a single `Byte`.
#inline
pub fn ByteEnc::encode(self : ByteEnc, v : Byte) -> Unit {
  self.buf.push(v)
}

///|
/// Flushes packed bytes into `out`.
pub fn ByteEnc::collect(self : ByteEnc, out : Out) -> Unit {
  pack_byte(self.buf.data, 0, self.buf.len, out.buf, out.esc)
  self.buf.clear()
}

///|
/// Columnar `Byte` decoder.
#unsafe_cycle_free
pub struct ByteDec {
  priv buf : ByteBuf
  priv mut col : ByteCol
  priv mut pos : Int32
}

///|
/// Creates a `ByteDec`.
pub fn ByteDec::new() -> ByteDec {
  { buf: ByteBuf::new(), col: ByteCol::empty(), pos: 0, }
}

///|
/// Reads `n` packed bytes from `inp`.
pub fn ByteDec::populate(
  self : ByteDec,
  inp : In,
  n : Int32,
) -> Unit raise IcodeError {
  let (col, _) = unpack_byte(inp, n, self.buf)
  self.col = col
  self.pos = 0
}

///|
/// Validates `ByteDec` (no-op).
pub fn ByteDec::validate(self : ByteDec) -> Unit {
  ignore(self)
}

///|
/// Decodes the next `Byte`.
#inline
pub fn ByteDec::decode(self : ByteDec) -> Byte {
  let b = self.col.data.unsafe_get(self.col.off + self.pos)
  self.pos += 1
  b
}

///|
pub impl Encode for Byte with fn icode_enc() {
  let e = ByteEnc::new()
  AnyEnc::new(reserve=n => e.reserve(n), encode=v => e.encode(v), collect=o => {
    e.collect(o)
  })
}

///|
pub impl Decode for Byte with fn icode_dec() {
  let d = ByteDec::new()
  AnyDec::new(
    populate=(inp, n) => d.populate(inp, n),
    validate=() => d.validate(),
    decode=() => d.decode(),
  )
}

///|
/// Columnar `UInt16` encoder.
#unsafe_cycle_free
pub struct UInt16Enc {
  priv buf : U16Buf
}

///|
/// Creates a `UInt16Enc`.
pub fn UInt16Enc::new() -> UInt16Enc {
  { buf: U16Buf::new(), }
}

///|
/// Reserves capacity for `n` `UInt16` values.
#inline
pub fn UInt16Enc::reserve(self : UInt16Enc, n : Int32) -> Unit {
  self.buf.reserve(n)
}

///|
/// Encodes a single `UInt16`.
#inline
pub fn UInt16Enc::encode(self : UInt16Enc, v : UInt16) -> Unit {
  self.buf.push(v)
}

///|
/// Flushes planar-packed `UInt16` bytes into `out`.
pub fn UInt16Enc::collect(self : UInt16Enc, out : Out) -> Unit {
  pack_u16_slice(
    self.buf.vals,
    self.buf.len,
    false,
    out.buf,
    out.esc,
    out.plane,
  )
  self.buf.clear()
}

///|
/// Columnar `UInt16` decoder.
#unsafe_cycle_free
pub struct UInt16Dec {
  priv mut vals : FixedArray[UInt16]
  priv mut pos : Int32
}

///|
/// Creates a `UInt16Dec`.
pub fn UInt16Dec::new() -> UInt16Dec {
  { vals: [], pos: 0, }
}

///|
/// Reads `n` `UInt16` values from `inp`.
pub fn UInt16Dec::populate(
  self : UInt16Dec,
  inp : In,
  n : Int32,
) -> Unit raise IcodeError {
  if self.vals.length() < n {
    self.vals = FixedArray::make(n, (0 : UInt16))
  }
  unpack_u16_slice(inp, n, self.vals, inp.scratch)
  self.pos = 0
}

///|
/// Validates `UInt16Dec` (no-op).
pub fn UInt16Dec::validate(self : UInt16Dec) -> Unit {
  ignore(self)
}

///|
/// Decodes the next `UInt16`.
#inline
pub fn UInt16Dec::decode(self : UInt16Dec) -> UInt16 {
  let v = self.vals.unsafe_get(self.pos)
  self.pos += 1
  v
}

///|
pub impl Encode for UInt16 with fn icode_enc() {
  let e = UInt16Enc::new()
  AnyEnc::new(reserve=n => e.reserve(n), encode=v => e.encode(v), collect=o => {
    e.collect(o)
  })
}

///|
pub impl Decode for UInt16 with fn icode_dec() {
  let d = UInt16Dec::new()
  AnyDec::new(
    populate=(inp, n) => d.populate(inp, n),
    validate=() => d.validate(),
    decode=() => d.decode(),
  )
}

///|
/// Columnar signed `Int16` encoder.
#unsafe_cycle_free
pub struct Int16Enc {
  priv buf : U16Buf
}

///|
/// Creates an `Int16Enc`.
pub fn Int16Enc::new() -> Int16Enc {
  { buf: U16Buf::new(), }
}

///|
/// Reserves capacity for `n` `Int16` values.
#inline
pub fn Int16Enc::reserve(self : Int16Enc, n : Int32) -> Unit {
  self.buf.reserve(n)
}

///|
/// Encodes a single `Int16`.
#inline
pub fn Int16Enc::encode(self : Int16Enc, v : Int16) -> Unit {
  self.buf.push(v.reinterpret_as_uint16())
}

///|
/// Flushes planar-packed `Int16` bytes into `out`.
pub fn Int16Enc::collect(self : Int16Enc, out : Out) -> Unit {
  pack_u16_slice(self.buf.vals, self.buf.len, true, out.buf, out.esc, out.plane)
  self.buf.clear()
}

///|
/// Columnar signed `Int16` decoder.
#unsafe_cycle_free
pub struct Int16Dec {
  priv mut vals : FixedArray[UInt16]
  priv mut pos : Int32
}

///|
/// Creates an `Int16Dec`.
pub fn Int16Dec::new() -> Int16Dec {
  { vals: [], pos: 0, }
}

///|
/// Reads `n` `Int16` values from `inp`.
pub fn Int16Dec::populate(
  self : Int16Dec,
  inp : In,
  n : Int32,
) -> Unit raise IcodeError {
  if self.vals.length() < n {
    self.vals = FixedArray::make(n, (0 : UInt16))
  }
  unpack_u16_slice(inp, n, self.vals, inp.scratch)
  self.pos = 0
}

///|
/// Validates `Int16Dec` (no-op).
pub fn Int16Dec::validate(self : Int16Dec) -> Unit {
  ignore(self)
}

///|
/// Decodes the next `Int16`.
#inline
pub fn Int16Dec::decode(self : Int16Dec) -> Int16 {
  let u = self.vals.unsafe_get(self.pos)
  self.pos += 1
  Int16::reinterpret_from_uint16(u)
}

///|
pub impl Encode for Int16 with fn icode_enc() {
  let e = Int16Enc::new()
  AnyEnc::new(reserve=n => e.reserve(n), encode=v => e.encode(v), collect=o => {
    e.collect(o)
  })
}

///|
pub impl Decode for Int16 with fn icode_dec() {
  let d = Int16Dec::new()
  AnyDec::new(
    populate=(inp, n) => d.populate(inp, n),
    validate=() => d.validate(),
    decode=() => d.decode(),
  )
}

///|
/// Columnar `UInt32` encoder.
#unsafe_cycle_free
pub struct UIntEnc {
  priv buf : U32Buf
}

///|
/// Creates a `UIntEnc`.
pub fn UIntEnc::new() -> UIntEnc {
  { buf: U32Buf::new(), }
}

///|
/// Reserves capacity for `n` `UInt32` values.
#inline
pub fn UIntEnc::reserve(self : UIntEnc, n : Int32) -> Unit {
  self.buf.reserve(n)
}

///|
/// Encodes a single `UInt32`.
#inline
pub fn UIntEnc::encode(self : UIntEnc, v : UInt32) -> Unit {
  self.buf.push(v)
}

///|
/// Flushes planar-packed `UInt32` bytes into `out`.
pub fn UIntEnc::collect(self : UIntEnc, out : Out) -> Unit {
  pack_u32_slice(
    self.buf.vals,
    self.buf.len,
    false,
    out.buf,
    out.esc,
    out.plane,
  )
  self.buf.clear()
}

///|
/// Columnar `UInt32` decoder.
#unsafe_cycle_free
pub struct UIntDec {
  priv mut vals : FixedArray[UInt32]
  priv mut pos : Int32
}

///|
/// Creates a `UIntDec`.
pub fn UIntDec::new() -> UIntDec {
  { vals: [], pos: 0, }
}

///|
/// Reads `n` `UInt32` values from `inp`.
pub fn UIntDec::populate(
  self : UIntDec,
  inp : In,
  n : Int32,
) -> Unit raise IcodeError {
  if self.vals.length() < n {
    self.vals = FixedArray::make(n, 0U)
  }
  unpack_u32_slice(inp, n, self.vals, inp.scratch)
  self.pos = 0
}

///|
/// Validates `UIntDec` (no-op).
pub fn UIntDec::validate(self : UIntDec) -> Unit {
  ignore(self)
}

///|
/// Decodes the next `UInt32`.
#inline
pub fn UIntDec::decode(self : UIntDec) -> UInt32 {
  let v = self.vals.unsafe_get(self.pos)
  self.pos += 1
  v
}

///|
pub impl Encode for UInt32 with fn icode_enc() {
  let e = UIntEnc::new()
  AnyEnc::new(reserve=n => e.reserve(n), encode=v => e.encode(v), collect=o => {
    e.collect(o)
  })
}

///|
pub impl Decode for UInt32 with fn icode_dec() {
  let d = UIntDec::new()
  AnyDec::new(
    populate=(inp, n) => d.populate(inp, n),
    validate=() => d.validate(),
    decode=() => d.decode(),
  )
}

///|
/// Columnar signed `Int32` encoder.
#unsafe_cycle_free
pub struct IntEnc {
  priv buf : U32Buf
}

///|
/// Creates an `IntEnc`.
pub fn IntEnc::new() -> IntEnc {
  { buf: U32Buf::new(), }
}

///|
/// Reserves capacity for `n` `Int32` values.
#inline
pub fn IntEnc::reserve(self : IntEnc, n : Int32) -> Unit {
  self.buf.reserve(n)
}

///|
/// Encodes a single `Int32`.
#inline
pub fn IntEnc::encode(self : IntEnc, v : Int32) -> Unit {
  self.buf.push(v.reinterpret_as_uint())
}

///|
/// Flushes planar-packed `Int32` bytes into `out`.
pub fn IntEnc::collect(self : IntEnc, out : Out) -> Unit {
  pack_u32_slice(self.buf.vals, self.buf.len, true, out.buf, out.esc, out.plane)
  self.buf.clear()
}

///|
/// Columnar signed `Int32` decoder.
#unsafe_cycle_free
pub struct IntDec {
  priv mut vals : FixedArray[UInt32]
  priv mut pos : Int32
}

///|
/// Creates an `IntDec`.
pub fn IntDec::new() -> IntDec {
  { vals: [], pos: 0, }
}

///|
/// Reads `n` `Int32` values from `inp`.
pub fn IntDec::populate(
  self : IntDec,
  inp : In,
  n : Int32,
) -> Unit raise IcodeError {
  if self.vals.length() < n {
    self.vals = FixedArray::make(n, 0U)
  }
  unpack_u32_slice(inp, n, self.vals, inp.scratch)
  self.pos = 0
}

///|
/// Validates `IntDec` (no-op).
pub fn IntDec::validate(self : IntDec) -> Unit {
  ignore(self)
}

///|
/// Decodes the next `Int32`.
#inline
pub fn IntDec::decode(self : IntDec) -> Int32 {
  let v = self.vals.unsafe_get(self.pos)
  self.pos += 1
  v.reinterpret_as_int()
}

///|
pub impl Encode for Int32 with fn icode_enc() {
  let e = IntEnc::new()
  AnyEnc::new(reserve=n => e.reserve(n), encode=v => e.encode(v), collect=o => {
    e.collect(o)
  })
}

///|
pub impl Decode for Int32 with fn icode_dec() {
  let d = IntDec::new()
  AnyDec::new(
    populate=(inp, n) => d.populate(inp, n),
    validate=() => d.validate(),
    decode=() => d.decode(),
  )
}

///|
/// Columnar `UInt64` encoder.
#unsafe_cycle_free
pub struct UInt64Enc {
  priv buf : U64Buf
}

///|
/// Creates a `UInt64Enc`.
pub fn UInt64Enc::new() -> UInt64Enc {
  { buf: U64Buf::new(), }
}

///|
/// Reserves capacity for `n` `UInt64` values.
#inline
pub fn UInt64Enc::reserve(self : UInt64Enc, n : Int32) -> Unit {
  self.buf.reserve(n)
}

///|
/// Encodes a single `UInt64`.
#inline
pub fn UInt64Enc::encode(self : UInt64Enc, v : UInt64) -> Unit {
  self.buf.push(v)
}

///|
/// Flushes planar-packed `UInt64` bytes into `out`.
pub fn UInt64Enc::collect(self : UInt64Enc, out : Out) -> Unit {
  pack_u64_slice(
    self.buf.vals,
    self.buf.len,
    false,
    out.buf,
    out.esc,
    out.plane,
  )
  self.buf.clear()
}

///|
/// Columnar `UInt64` decoder.
#unsafe_cycle_free
pub struct UInt64Dec {
  priv mut vals : FixedArray[UInt64]
  priv mut pos : Int32
}

///|
/// Creates a `UInt64Dec`.
pub fn UInt64Dec::new() -> UInt64Dec {
  { vals: [], pos: 0, }
}

///|
/// Reads `n` `UInt64` values from `inp`.
pub fn UInt64Dec::populate(
  self : UInt64Dec,
  inp : In,
  n : Int32,
) -> Unit raise IcodeError {
  if self.vals.length() < n {
    self.vals = FixedArray::make(n, 0UL)
  }
  unpack_u64_slice(inp, n, self.vals, inp.scratch)
  self.pos = 0
}

///|
/// Validates `UInt64Dec` (no-op).
pub fn UInt64Dec::validate(self : UInt64Dec) -> Unit {
  ignore(self)
}

///|
/// Decodes the next `UInt64`.
#inline
pub fn UInt64Dec::decode(self : UInt64Dec) -> UInt64 {
  let v = self.vals.unsafe_get(self.pos)
  self.pos += 1
  v
}

///|
pub impl Encode for UInt64 with fn icode_enc() {
  let e = UInt64Enc::new()
  AnyEnc::new(reserve=n => e.reserve(n), encode=v => e.encode(v), collect=o => {
    e.collect(o)
  })
}

///|
pub impl Decode for UInt64 with fn icode_dec() {
  let d = UInt64Dec::new()
  AnyDec::new(
    populate=(inp, n) => d.populate(inp, n),
    validate=() => d.validate(),
    decode=() => d.decode(),
  )
}

///|
/// Columnar signed `Int64` encoder.
#unsafe_cycle_free
pub struct Int64Enc {
  priv buf : U64Buf
}

///|
/// Creates an `Int64Enc`.
pub fn Int64Enc::new() -> Int64Enc {
  { buf: U64Buf::new(), }
}

///|
/// Reserves capacity for `n` `Int64` values.
#inline
pub fn Int64Enc::reserve(self : Int64Enc, n : Int32) -> Unit {
  self.buf.reserve(n)
}

///|
/// Encodes a single `Int64`.
#inline
pub fn Int64Enc::encode(self : Int64Enc, v : Int64) -> Unit {
  self.buf.push(v.reinterpret_as_uint64())
}

///|
/// Flushes planar-packed `Int64` bytes into `out`.
pub fn Int64Enc::collect(self : Int64Enc, out : Out) -> Unit {
  pack_u64_slice(self.buf.vals, self.buf.len, true, out.buf, out.esc, out.plane)
  self.buf.clear()
}

///|
/// Columnar signed `Int64` decoder.
#unsafe_cycle_free
pub struct Int64Dec {
  priv mut vals : FixedArray[UInt64]
  priv mut pos : Int32
}

///|
/// Creates an `Int64Dec`.
pub fn Int64Dec::new() -> Int64Dec {
  { vals: [], pos: 0, }
}

///|
/// Reads `n` `Int64` values from `inp`.
pub fn Int64Dec::populate(
  self : Int64Dec,
  inp : In,
  n : Int32,
) -> Unit raise IcodeError {
  if self.vals.length() < n {
    self.vals = FixedArray::make(n, 0UL)
  }
  unpack_u64_slice(inp, n, self.vals, inp.scratch)
  self.pos = 0
}

///|
/// Validates `Int64Dec` (no-op).
pub fn Int64Dec::validate(self : Int64Dec) -> Unit {
  ignore(self)
}

///|
/// Decodes the next `Int64`.
#inline
pub fn Int64Dec::decode(self : Int64Dec) -> Int64 {
  let v = self.vals.unsafe_get(self.pos)
  self.pos += 1
  v.reinterpret_as_int64()
}

///|
pub impl Encode for Int64 with fn icode_enc() {
  let e = Int64Enc::new()
  AnyEnc::new(reserve=n => e.reserve(n), encode=v => e.encode(v), collect=o => {
    e.collect(o)
  })
}

///|
pub impl Decode for Int64 with fn icode_dec() {
  let d = Int64Dec::new()
  AnyDec::new(
    populate=(inp, n) => d.populate(inp, n),
    validate=() => d.validate(),
    decode=() => d.decode(),
  )
}

///|
/// Columnar `Float` encoder using sign-rotated byte planes.
#unsafe_cycle_free
pub struct FloatEnc {
  priv buf : U32Buf
}

///|
/// Creates a `FloatEnc`.
pub fn FloatEnc::new() -> FloatEnc {
  { buf: U32Buf::new(), }
}

///|
/// Reserves capacity for `n` `Float` values.
#inline
pub fn FloatEnc::reserve(self : FloatEnc, n : Int32) -> Unit {
  self.buf.reserve(n)
}

///|
/// Encodes a single `Float`.
#inline
pub fn FloatEnc::encode(self : FloatEnc, v : Float) -> Unit {
  self.buf.push(v.reinterpret_as_uint())
}

///|
/// Flushes packed `Float` planes into `out`.
pub fn FloatEnc::collect(self : FloatEnc, out : Out) -> Unit {
  pack_f32_slice(self.buf.vals, self.buf.len, out.buf, out.esc, out.plane)
  self.buf.clear()
}

///|
/// Columnar `Float` decoder.
#unsafe_cycle_free
pub struct FloatDec {
  priv mut vals : FixedArray[UInt32]
  priv mut pos : Int32
}

///|
/// Creates a `FloatDec`.
pub fn FloatDec::new() -> FloatDec {
  { vals: [], pos: 0, }
}

///|
/// Reads `n` `Float` values from `inp`.
pub fn FloatDec::populate(
  self : FloatDec,
  inp : In,
  n : Int32,
) -> Unit raise IcodeError {
  if self.vals.length() < n {
    self.vals = FixedArray::make(n, 0U)
  }
  unpack_f32_slice(inp, n, self.vals, inp.scratch)
  self.pos = 0
}

///|
/// Validates `FloatDec` (no-op).
pub fn FloatDec::validate(self : FloatDec) -> Unit {
  ignore(self)
}

///|
/// Decodes the next `Float`.
#inline
pub fn FloatDec::decode(self : FloatDec) -> Float {
  let v = self.vals.unsafe_get(self.pos)
  self.pos += 1
  Float::reinterpret_from_uint(v)
}

///|
pub impl Encode for Float with fn icode_enc() {
  let e = FloatEnc::new()
  AnyEnc::new(reserve=n => e.reserve(n), encode=v => e.encode(v), collect=o => {
    e.collect(o)
  })
}

///|
pub impl Decode for Float with fn icode_dec() {
  let d = FloatDec::new()
  AnyDec::new(
    populate=(inp, n) => d.populate(inp, n),
    validate=() => d.validate(),
    decode=() => d.decode(),
  )
}

///|
/// Columnar `Double` encoder using sign-rotated byte planes.
#unsafe_cycle_free
pub struct DoubleEnc {
  priv buf : U64Buf
}

///|
/// Creates a `DoubleEnc`.
pub fn DoubleEnc::new() -> DoubleEnc {
  { buf: U64Buf::new(), }
}

///|
/// Reserves capacity for `n` `Double` values.
#inline
pub fn DoubleEnc::reserve(self : DoubleEnc, n : Int32) -> Unit {
  self.buf.reserve(n)
}

///|
/// Encodes a single `Double`.
#inline
pub fn DoubleEnc::encode(self : DoubleEnc, v : Double) -> Unit {
  self.buf.push(v.reinterpret_as_uint64())
}

///|
/// Flushes packed `Double` planes into `out`.
pub fn DoubleEnc::collect(self : DoubleEnc, out : Out) -> Unit {
  pack_f64_slice(self.buf.vals, self.buf.len, out.buf, out.esc, out.plane)
  self.buf.clear()
}

///|
/// Columnar `Double` decoder.
#unsafe_cycle_free
pub struct DoubleDec {
  priv mut vals : FixedArray[UInt64]
  priv mut pos : Int32
}

///|
/// Creates a `DoubleDec`.
pub fn DoubleDec::new() -> DoubleDec {
  { vals: [], pos: 0, }
}

///|
/// Reads `n` `Double` values from `inp`.
pub fn DoubleDec::populate(
  self : DoubleDec,
  inp : In,
  n : Int32,
) -> Unit raise IcodeError {
  if self.vals.length() < n {
    self.vals = FixedArray::make(n, 0UL)
  }
  unpack_f64_slice(inp, n, self.vals, inp.scratch)
  self.pos = 0
}

///|
/// Validates `DoubleDec` (no-op).
pub fn DoubleDec::validate(self : DoubleDec) -> Unit {
  ignore(self)
}

///|
/// Decodes the next `Double`.
#inline
pub fn DoubleDec::decode(self : DoubleDec) -> Double {
  let v = self.vals.unsafe_get(self.pos)
  self.pos += 1
  v.reinterpret_as_double()
}

///|
pub impl Encode for Double with fn icode_enc() {
  let e = DoubleEnc::new()
  AnyEnc::new(reserve=n => e.reserve(n), encode=v => e.encode(v), collect=o => {
    e.collect(o)
  })
}

///|
pub impl Decode for Double with fn icode_dec() {
  let d = DoubleDec::new()
  AnyDec::new(
    populate=(inp, n) => d.populate(inp, n),
    validate=() => d.validate(),
    decode=() => d.decode(),
  )
}

///|
/// Columnar validated Unicode scalar `Char` encoder.
#unsafe_cycle_free
pub struct CharEnc {
  priv inner : UIntEnc
}

///|
/// Creates a `CharEnc`.
pub fn CharEnc::new() -> CharEnc {
  { inner: UIntEnc::new(), }
}

///|
/// Reserves capacity for `n` `Char` values.
#inline
pub fn CharEnc::reserve(self : CharEnc, n : Int32) -> Unit {
  self.inner.reserve(n)
}

///|
/// Encodes a single `Char`.
#inline
pub fn CharEnc::encode(self : CharEnc, v : Char) -> Unit {
  self.inner.encode(v.to_int().reinterpret_as_uint())
}

///|
/// Flushes packed `Char` values into `out`.
pub fn CharEnc::collect(self : CharEnc, out : Out) -> Unit {
  self.inner.collect(out)
}

///|
fn is_valid_unicode_scalar(u : UInt32) -> Bool {
  u <= 0x10FFFFU && (u < 0xD800U || u > 0xDFFFU)
}

///|
/// Columnar validated Unicode scalar `Char` decoder.
#unsafe_cycle_free
pub struct CharDec {
  priv inner : UIntDec
}

///|
/// Creates a `CharDec`.
pub fn CharDec::new() -> CharDec {
  { inner: UIntDec::new(), }
}

///|
/// Reads `n` code points from `inp` and verifies valid Unicode scalars.
pub fn CharDec::populate(
  self : CharDec,
  inp : In,
  n : Int32,
) -> Unit raise IcodeError {
  self.inner.populate(inp, n)
  for i in 0..<n {
    if !is_valid_unicode_scalar(self.inner.vals.unsafe_get(i)) {
      raise BitPattern
    }
  }
}

///|
/// Validates decoded characters (checked during `populate`).
pub fn CharDec::validate(self : CharDec) -> Unit {
  ignore(self)
}

///|
/// Decodes the next `Char`.
#inline
pub fn CharDec::decode(self : CharDec) -> Char {
  self.inner.decode().reinterpret_as_int().unsafe_to_char()
}

///|
pub impl Encode for Char with fn icode_enc() {
  let e = CharEnc::new()
  AnyEnc::new(reserve=n => e.reserve(n), encode=v => e.encode(v), collect=o => {
    e.collect(o)
  })
}

///|
pub impl Decode for Char with fn icode_dec() {
  let d = CharDec::new()
  AnyDec::new(
    populate=(inp, n) => d.populate(inp, n),
    validate=() => d.validate(),
    decode=() => d.decode(),
  )
}

///|
pub impl Encode for String with fn icode_enc() {
  let e = StrEnc::new()
  AnyEnc::new(reserve=n => e.reserve(n), encode=v => e.encode(v), collect=o => {
    e.collect(o)
  })
}

///|
pub impl Decode for String with fn icode_dec() {
  let d = StrDec::new()
  AnyDec::new(
    populate=(inp, n) => d.populate(inp, n),
    validate=() => d.validate(),
    decode=() => d.decode(),
  )
}

///|
/// Columnar `Bytes` encoder.
#unsafe_cycle_free
pub struct BytesEnc {
  priv len_enc : LenEnc
  priv data : ByteBuf
}

///|
/// Creates a `BytesEnc`.
pub fn BytesEnc::new() -> BytesEnc {
  { len_enc: LenEnc::new(), data: ByteBuf::new(), }
}

///|
/// Reserves length slots for `n` `Bytes` items.
#inline
pub fn BytesEnc::reserve(self : BytesEnc, n : Int32) -> Unit {
  self.len_enc.reserve(n)
}

///|
/// Encodes a single `Bytes` value.
#inline
pub fn BytesEnc::encode(self : BytesEnc, v : Bytes) -> Unit {
  self.len_enc.push(v.length())
  self.data.push_bytes(v)
}

///|
/// Flushes length and byte columns into `out`.
pub fn BytesEnc::collect(self : BytesEnc, out : Out) -> Unit {
  self.len_enc.collect(out)
  pack_byte(self.data.data, 0, self.data.len, out.buf, out.esc)
  self.data.clear()
}

///|
/// Columnar `Bytes` decoder.
#unsafe_cycle_free
pub struct BytesDec {
  priv len_dec : LenDec
  priv buf : ByteBuf
  priv mut col : ByteCol
  priv mut pos : Int32
}

///|
/// Creates a `BytesDec`.
pub fn BytesDec::new() -> BytesDec {
  {
    len_dec: LenDec::new(),
    buf: ByteBuf::new(),
    col: ByteCol::empty(),
    pos: 0,
  }
}

///|
/// Reads `n` `Bytes` entries from `inp`.
pub fn BytesDec::populate(
  self : BytesDec,
  inp : In,
  n : Int32,
) -> Unit raise IcodeError {
  self.len_dec.populate(inp, n)
  let (col, _) = unpack_byte(inp, self.len_dec.sum(), self.buf)
  self.col = col
  self.pos = 0
}

///|
/// Validates `BytesDec` (no-op).
pub fn BytesDec::validate(self : BytesDec) -> Unit {
  ignore(self)
}

///|
/// Decodes the next `Bytes` value.
#inline
pub fn BytesDec::decode(self : BytesDec) -> Bytes {
  let len = self.len_dec.next()
  let out = self.col.to_bytes(self.pos, len)
  self.pos += len
  out
}

///|
pub impl Encode for Bytes with fn icode_enc() {
  let e = BytesEnc::new()
  AnyEnc::new(reserve=n => e.reserve(n), encode=v => e.encode(v), collect=o => {
    e.collect(o)
  })
}

///|
pub impl Decode for Bytes with fn icode_dec() {
  let d = BytesDec::new()
  AnyDec::new(
    populate=(inp, n) => d.populate(inp, n),
    validate=() => d.validate(),
    decode=() => d.decode(),
  )
}

///|
/// Enum discriminant encoder (`<= 256` variants).
#unsafe_cycle_free
pub struct VarEnc {
  priv buf : ByteBuf
}

///|
/// Creates a `VarEnc`.
pub fn VarEnc::new() -> VarEnc {
  { buf: ByteBuf::new(), }
}

///|
/// Reserves space for `n` enum tags.
#inline
pub fn VarEnc::reserve(self : VarEnc, n : Int32) -> Unit {
  self.buf.reserve(n)
}

///|
/// Appends one variant discriminant byte.
#inline
pub fn VarEnc::push(self : VarEnc, tag : Byte) -> Unit {
  self.buf.push(tag)
}

///|
/// Flushes packed enum tags into `out`.
pub fn VarEnc::collect(self : VarEnc, out : Out) -> Unit {
  pack_byte(self.buf.data, 0, self.buf.len, out.buf, out.esc)
  self.buf.clear()
}

///|
/// Validated enum discriminant decoder with optional per-variant histogram.
#unsafe_cycle_free
pub struct VarDec {
  priv buf : ByteBuf
  priv mut col : ByteCol
  priv mut pos : Int32
  priv counts : Array[Int32]
}

///|
/// Creates a `VarDec`.
pub fn VarDec::new() -> VarDec {
  { buf: ByteBuf::new(), col: ByteCol::empty(), pos: 0, counts: [], }
}

///|
/// Reads `n` variant tags, checks `< variant_n`, and builds counts when `hist` is true.
pub fn VarDec::populate(
  self : VarDec,
  inp : In,
  n : Int32,
  variant_n : Int32,
  hist : Bool,
) -> Unit raise IcodeError {
  let (col, bound) = unpack_byte(inp, n, self.buf)
  self.col = col
  self.pos = 0
  if n != 0 {
    let may_oob = match bound {
      Some(m) => m.to_int() >= variant_n
      None => true
    }
    if may_oob &&
      @simd.simd_minmax(col.data, col.off, n).1.to_int() >= variant_n {
      raise Variant
    }
  }
  if hist {
    self.counts.clear()
    for _ in 0..<variant_n {
      self.counts.push(0)
    }
    for i in 0..<n {
      let tag = col.data.unsafe_get(col.off + i).to_int()
      self.counts.unsafe_set(tag, self.counts.unsafe_get(tag) + 1)
    }
  }
}

///|
/// Returns the populated occurrence count for variant `i`.
#inline
pub fn VarDec::count(self : VarDec, i : Int32) -> Int32 {
  self.counts.unsafe_get(i)
}

///|
/// Returns the next variant discriminant as `Int32`.
#inline
pub fn VarDec::pop_tag(self : VarDec) -> Int32 {
  let tag = self.col.data.unsafe_get(self.col.off + self.pos).to_int()
  self.pos += 1
  tag
}
