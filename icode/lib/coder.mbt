///|
/// Type-erased encoder wrapper used by generic `@icode.encode` and generic collections.
pub struct AnyEnc[T] {
  priv reserve_fn : (Int32) -> Unit
  priv encode_fn : (T) -> Unit
  priv collect_fn : (Out) -> Unit
}

///|
/// Constructs a type-erased `AnyEnc[T]` from encode callbacks.
pub fn[T] AnyEnc::new(
  reserve~ : (Int32) -> Unit,
  encode~ : (T) -> Unit,
  collect~ : (Out) -> Unit,
) -> AnyEnc[T] {
  { reserve_fn: reserve, encode_fn: encode, collect_fn: collect, }
}

///|
/// Reserves space for `n` items in the underlying encoder.
#inline
pub fn[T] AnyEnc::reserve(self : AnyEnc[T], n : Int32) -> Unit {
  (self.reserve_fn)(n)
}

///|
/// Appends one value `v` to the underlying encoder.
#inline
pub fn[T] AnyEnc::encode(self : AnyEnc[T], v : T) -> Unit {
  (self.encode_fn)(v)
}

///|
/// Flushes accumulated columns from the underlying encoder into `out`.
#inline
pub fn[T] AnyEnc::collect(self : AnyEnc[T], out : Out) -> Unit {
  (self.collect_fn)(out)
}

///|
/// Type-erased decoder wrapper used by generic `@icode.decode` and generic collections.
pub struct AnyDec[T] {
  priv populate_fn : (In, Int32) -> Unit raise IcodeError
  priv validate_fn : () -> Unit raise IcodeError
  priv decode_fn : () -> T
}

///|
/// Constructs a type-erased `AnyDec[T]` from decode callbacks.
pub fn[T] AnyDec::new(
  populate~ : (In, Int32) -> Unit raise IcodeError,
  validate~ : () -> Unit raise IcodeError,
  decode~ : () -> T,
) -> AnyDec[T] {
  { populate_fn: populate, validate_fn: validate, decode_fn: decode, }
}

///|
/// Reads `n` items from `inp` into the underlying decoder.
#inline
pub fn[T] AnyDec::populate(
  self : AnyDec[T],
  inp : In,
  n : Int32,
) -> Unit raise IcodeError {
  (self.populate_fn)(inp, n)
}

///|
/// Validates populated column invariants on the underlying decoder.
#inline
pub fn[T] AnyDec::validate(self : AnyDec[T]) -> Unit raise IcodeError {
  (self.validate_fn)()
}

///|
/// Decodes and returns the next value from the underlying decoder.
#inline
pub fn[T] AnyDec::decode(self : AnyDec[T]) -> T {
  (self.decode_fn)()
}

///|
/// Trait implemented by encodable types (auto-generated for `#icode.*` types).
pub(open) trait Encode {
  fn icode_enc() -> AnyEnc[Self]
}

///|
/// Trait implemented by decodable types (auto-generated for `#icode.*` types).
pub(open) trait Decode {
  fn icode_dec() -> AnyDec[Self]
}

///|
/// Encodes a single value into deterministic little-endian columnar bytes.
pub fn[T : Encode] encode(v : T) -> Bytes {
  encode_with_out(v, Out::new())
}

///|
/// Encodes a single value reusing a caller-supplied `Out` buffer.
pub fn[T : Encode] encode_with_out(v : T, out : Out) -> Bytes {
  out.clear()
  let enc = T::icode_enc()
  enc.reserve(1)
  enc.encode(v)
  enc.collect(out)
  out.finish()
}

///|
/// Decodes a single value using `DEFAULT_LIMIT` (`1 << 24`).
pub fn[T : Decode] decode(raw : Bytes) -> T raise IcodeError {
  decode_with_limit(raw, DEFAULT_LIMIT)
}

///|
/// Decodes a single value with a custom per-column expanded length limit.
pub fn[T : Decode] decode_with_limit(
  raw : Bytes,
  max_len : Int32,
) -> T raise IcodeError {
  let dec = T::icode_dec()
  let inp = In::frame(raw, max_len)
  dec.populate(inp, 1)
  inp.finish()
  let value = dec.decode()
  dec.validate()
  value
}
