///|
/// Deterministic PCG32 PRNG (`Lcg64Xsh32`) matching `rand_pcg` with the pi seed.
priv struct Pcg32 {
  mut state : UInt64
  inc : UInt64
}

///|
fn Pcg32::new(state : UInt64, seq : UInt64) -> Pcg32 {
  let inc = (seq << 1) | 1UL
  let rng : Pcg32 = { state: 0UL, inc, }
  ignore(rng.next_u32())
  rng.state = rng.state + state
  ignore(rng.next_u32())
  rng
}

///|
fn pi_rng() -> Pcg32 {
  Pcg32::new(3_141_592_653UL, 5_897_932_384UL)
}

///|
fn Pcg32::next_u32(self : Pcg32) -> UInt32 {
  let oldstate = self.state
  self.state = oldstate * 6364136223846793005UL + self.inc
  let xorshifted = (((oldstate >> 18) ^ oldstate) >> 27).to_uint()
  let rot = (oldstate >> 59).to_int()
  (xorshifted >> rot) | (xorshifted << (-rot & 31))
}

///|
fn Pcg32::next_u64(self : Pcg32) -> UInt64 {
  let lo = self.next_u32().to_uint64()
  let hi = self.next_u32().to_uint64()
  (hi << 32) | lo
}

///|
fn Pcg32::gen_range_int(self : Pcg32, lo : Int32, hi : Int32) -> Int32 {
  let span = (hi - lo).reinterpret_as_uint()
  lo + (self.next_u32() % span).reinterpret_as_int()
}

///|
fn Pcg32::gen_range_u64(self : Pcg32, lo : UInt64, hi : UInt64) -> UInt64 {
  let span = hi - lo
  lo + self.next_u64() % span
}

///|
fn Pcg32::gen_bool(self : Pcg32, p : Double) -> Bool {
  self.gen_f64() < p
}

///|
fn Pcg32::gen_u8(self : Pcg32) -> Byte {
  (self.next_u32() & 0xFFU).to_byte()
}

///|
fn Pcg32::gen_u16(self : Pcg32) -> UInt16 {
  (self.next_u32() >> 16).to_uint16()
}

///|
fn Pcg32::gen_i16(self : Pcg32) -> Int16 {
  Int16::from_int(self.gen_u16().to_int())
}

///|
fn Pcg32::gen_u32(self : Pcg32) -> UInt32 {
  self.next_u32()
}

///|
fn Pcg32::gen_i32(self : Pcg32) -> Int32 {
  self.next_u32().reinterpret_as_int()
}

///|
fn Pcg32::gen_i64(self : Pcg32) -> Int64 {
  self.next_u64().reinterpret_as_int64()
}

///|
/// Standard uniform [0.0, 1.0) `Float` matching `rand::distributions::Standard`.
fn Pcg32::gen_f32(self : Pcg32) -> Float {
  let scale : Float = Float::from_double(1.0) / Float::from_double(16777216.0)
  Float::from_int((self.next_u32() >> 8).reinterpret_as_int()) * scale
}

///|
fn Pcg32::gen_range_f32(self : Pcg32, lo : Float, hi : Float) -> Float {
  lo + (hi - lo) * self.gen_f32()
}

///|
/// Standard uniform [0.0, 1.0) `Double`.
fn Pcg32::gen_f64(self : Pcg32) -> Double {
  let mant = (self.next_u64() >> 11).to_double()
  mant * (1.0 / 9007199254740992.0)
}
