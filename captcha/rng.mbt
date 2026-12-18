// Bit-exact WyRand PRNG matching Rust `fastrand = "2.5.0"`

///|
const WY_CONST_0 : UInt64 = 0x2d35_8dcc_aa6c_78a5UL

///|
const WY_CONST_1 : UInt64 = 0x8bb8_4b93_962e_acc9UL

///|
#unsafe_cycle_free
priv struct WyRand {
  mut state : UInt64
}

///|
fn WyRand::with_seed(seed : UInt64) -> WyRand {
  { state: seed, }
}

///|
/// High 64 bits of exact 64×64 unsigned 128-bit product.
#inline
fn mul_u64_hi(a : UInt64, b : UInt64) -> UInt64 {
  let mask32 = 0xFFFF_FFFFUL
  let a_lo = a & mask32
  let a_hi = a >> 32
  let b_lo = b & mask32
  let b_hi = b >> 32
  let p00 = a_lo * b_lo
  let p01 = a_lo * b_hi
  let p10 = a_hi * b_lo
  let p11 = a_hi * b_hi
  let mid = p10 + (p00 >> 32)
  let carry = ((mid & mask32) + (p01 & mask32)) >> 32
  p11 + (mid >> 32) + (p01 >> 32) + carry
}

///|
#inline
fn WyRand::gen_u64(self : WyRand) -> UInt64 {
  let s = self.state + WY_CONST_0
  self.state = s
  let a = s
  let b = s ^ WY_CONST_1
  (a * b) ^ mul_u64_hi(a, b)
}

///|
#inline
fn WyRand::gen_u32(self : WyRand) -> UInt32 {
  self.gen_u64().to_uint()
}

///|
#inline
fn WyRand::gen_mod_u32(self : WyRand, n : UInt32) -> UInt32 {
  let n64 = n.to_uint64()
  let mut r = self.gen_u32().to_uint64()
  let mut prod = r * n64
  let mut lo = prod.to_uint()
  let mut hi = (prod >> 32).to_uint()
  if lo < n {
    let t = (0U - n) % n
    while lo < t {
      r = self.gen_u32().to_uint64()
      prod = r * n64
      lo = prod.to_uint()
      hi = (prod >> 32).to_uint()
    }
  }
  hi
}

///|
#inline
fn WyRand::gen_mod_u64(self : WyRand, n : UInt64) -> UInt64 {
  let mut r = self.gen_u64()
  let mut lo = r * n
  let mut hi = mul_u64_hi(r, n)
  if lo < n {
    let t = (0UL - n) % n
    while lo < t {
      r = self.gen_u64()
      lo = r * n
      hi = mul_u64_hi(r, n)
    }
  }
  hi
}

///|
#inline
fn WyRand::bool(self : WyRand) -> Bool {
  (self.gen_u32() & 1U) == 0U
}

///|
#inline
fn WyRand::u8_lt(self : WyRand, hi : Int32) -> Int32 {
  self.gen_mod_u32(hi.reinterpret_as_uint()).reinterpret_as_int()
}

///|
#inline
fn WyRand::u8_range(self : WyRand, lo : Int32, hi_inc : Int32) -> Int32 {
  let len = (hi_inc - lo + 1).reinterpret_as_uint()
  lo + self.gen_mod_u32(len).reinterpret_as_int()
}

///|
#inline
fn WyRand::f32(self : WyRand) -> Float {
  let mul : Float = 1.0F / 9223372036854775808.0F
  while true {
    let x = Float::from_int64((self.gen_u64() >> 1).reinterpret_as_int64()) *
      mul
    if x < 1.0F {
      return x
    }
  }
  0.0F
}
