///|
const MASTER_SEED : UInt64 = 0x517C_C1B7_2722_0A95UL

///|
const GOLDEN_RATIO : UInt64 = 0x9E37_79B9_7F4A_7C15UL

///|
let k_short : FixedArray[UInt64] = init_k_short()

///|
fn splitmix(state : Ref[UInt64]) -> UInt64 {
  state.val = state.val + GOLDEN_RATIO
  let mut z = state.val
  z = (z ^ (z >> 30)) * 0xBF58_476D_1CE4_E5B9UL
  z = (z ^ (z >> 27)) * 0x94D0_49BB_1331_11EBUL
  z ^ (z >> 31)
}

///|
fn init_k_short() -> FixedArray[UInt64] {
  let st : Ref[UInt64] = { val: MASTER_SEED, }
  ignore(splitmix(st))
  let out = FixedArray::make(12, 0UL)
  for i = 0; i < 12; i = i + 1 {
    out[i] = splitmix(st) | 1UL
  }
  out
}

///|
#inline
fn mum_fold(a : UInt64, b : UInt64) -> UInt64 {
  let a0 = a & 0xFFFF_FFFFUL
  let a1 = a >> 32
  let b0 = b & 0xFFFF_FFFFUL
  let b1 = b >> 32
  let p00 = a0 * b0
  let p01 = a0 * b1
  let p10 = a1 * b0
  let p11 = a1 * b1
  let mid = (p00 >> 32) + (p01 & 0xFFFF_FFFFUL) + (p10 & 0xFFFF_FFFFUL)
  let lo = (p00 & 0xFFFF_FFFFUL) | ((mid & 0xFFFF_FFFFUL) << 32)
  let hi = p11 + (p01 >> 32) + (p10 >> 32) + (mid >> 32)
  lo ^ hi
}
