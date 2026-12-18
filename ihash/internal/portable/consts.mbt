///|
const MASTER_SEED : UInt64 = 0x517C_C1B7_2722_0A95UL

///|
const GOLDEN_RATIO : UInt64 = 0x9E37_79B9_7F4A_7C15UL

///|
fn splitmix(state : Ref[UInt64]) -> UInt64 {
  state.val = state.val + GOLDEN_RATIO
  let mut z = state.val
  z = (z ^ (z >> 30)) * 0xBF58_476D_1CE4_E5B9UL
  z = (z ^ (z >> 27)) * 0x94D0_49BB_1331_11EBUL
  z ^ (z >> 31)
}

///|
/// Counter multiplier constant used in CTR block generation.
pub const M_CTR : UInt64 = 0xD1B5_4A32_D192_ED03UL

///|
/// Precomputed tables and round constants for portable scalar `ihash`.
pub(all) struct IhashTables {
  sv0 : FixedArray[UInt32]
  lane : FixedArray[UInt32]
  lane_sv0 : FixedArray[UInt32]
  fin : FixedArray[UInt32]
  stream_key : FixedArray[UInt32]
  stream_fin : FixedArray[UInt32]
  sbox : FixedArray[Byte]
  t0 : FixedArray[UInt32]
  t1 : FixedArray[UInt32]
  t2 : FixedArray[UInt32]
  t3 : FixedArray[UInt32]
}

///|
fn mul2_u8(x : Int32) -> Int32 {
  let s = (x << 1) & 0xFF
  if (x & 0x80) != 0 {
    s ^ 0x1B
  } else {
    s
  }
}

///|
fn rotl8(v : Int32, n : Int32) -> Int32 {
  ((v << n) | (v >> (8 - n))) & 0xFF
}

///|
fn rotl32(v : UInt32, n : Int32) -> UInt32 {
  if n == 0 {
    v
  } else {
    (v << n) | (v >> (32 - n))
  }
}

///|
fn next_words(st : Ref[UInt64], dst : FixedArray[UInt32], off : Int32) -> Unit {
  let lo = splitmix(st)
  let hi = splitmix(st)
  dst[off] = (lo & 0xFFFF_FFFFUL).to_uint()
  dst[off + 1] = ((lo >> 32) & 0xFFFF_FFFFUL).to_uint()
  dst[off + 2] = (hi & 0xFFFF_FFFFUL).to_uint()
  dst[off + 3] = ((hi >> 32) & 0xFFFF_FFFFUL).to_uint()
}

///|
/// Computes one AES round using T-tables and returns four 32-bit state words.
pub fn aes_enc_words_scalar(
  t0 : FixedArray[UInt32],
  t1 : FixedArray[UInt32],
  t2 : FixedArray[UInt32],
  t3 : FixedArray[UInt32],
  s0 : UInt32,
  s1 : UInt32,
  s2 : UInt32,
  s3 : UInt32,
) -> (UInt32, UInt32, UInt32, UInt32) {
  let y0 = t0.unsafe_get((s0 & 0xFFU).reinterpret_as_int()) ^
    t1.unsafe_get(((s1 >> 8) & 0xFFU).reinterpret_as_int()) ^
    t2.unsafe_get(((s2 >> 16) & 0xFFU).reinterpret_as_int()) ^
    t3.unsafe_get((s3 >> 24).reinterpret_as_int())
  let y1 = t0.unsafe_get((s1 & 0xFFU).reinterpret_as_int()) ^
    t1.unsafe_get(((s2 >> 8) & 0xFFU).reinterpret_as_int()) ^
    t2.unsafe_get(((s3 >> 16) & 0xFFU).reinterpret_as_int()) ^
    t3.unsafe_get((s0 >> 24).reinterpret_as_int())
  let y2 = t0.unsafe_get((s2 & 0xFFU).reinterpret_as_int()) ^
    t1.unsafe_get(((s3 >> 8) & 0xFFU).reinterpret_as_int()) ^
    t2.unsafe_get(((s0 >> 16) & 0xFFU).reinterpret_as_int()) ^
    t3.unsafe_get((s1 >> 24).reinterpret_as_int())
  let y3 = t0.unsafe_get((s3 & 0xFFU).reinterpret_as_int()) ^
    t1.unsafe_get(((s0 >> 8) & 0xFFU).reinterpret_as_int()) ^
    t2.unsafe_get(((s1 >> 16) & 0xFFU).reinterpret_as_int()) ^
    t3.unsafe_get((s2 >> 24).reinterpret_as_int())
  (y0, y1, y2, y3)
}

///|
/// Precomputed AES T-tables, S-box, and round constants.
pub let tbls : IhashTables = init_tables()

///|
fn init_tables() -> IhashTables {
  let sbox = FixedArray::make(256, b'\x63')
  let mut p = 1
  let mut q = 1
  while true {
    p = p ^ mul2_u8(p)
    q = (q ^ (q << 1)) & 0xFF
    q = (q ^ (q << 2)) & 0xFF
    q = (q ^ (q << 4)) & 0xFF
    if (q & 0x80) != 0 {
      q = q ^ 0x09
    }
    let val = 0x63 ^ q ^ rotl8(q, 1) ^ rotl8(q, 2) ^ rotl8(q, 3) ^ rotl8(q, 4)
    sbox[p] = val.to_byte()
    if p == 1 {
      break
    }
  }
  let t0 = FixedArray::make(256, 0U)
  let t1 = FixedArray::make(256, 0U)
  let t2 = FixedArray::make(256, 0U)
  let t3 = FixedArray::make(256, 0U)
  for i = 0; i < 256; i = i + 1 {
    let s = sbox[i].to_int()
    let m2 = mul2_u8(s)
    let m3 = m2 ^ s
    let w = (m2 | (s << 8) | (s << 16) | (m3 << 24)).reinterpret_as_uint()
    t0[i] = w
    t1[i] = rotl32(w, 8)
    t2[i] = rotl32(w, 16)
    t3[i] = rotl32(w, 24)
  }

  let st : Ref[UInt64] = { val: MASTER_SEED, }
  ignore(splitmix(st))
  for _ in 0..<12 {
    ignore(splitmix(st))
  }
  let lane = FixedArray::make(64, 0U)
  for i = 0; i < 16; i = i + 1 {
    next_words(st, lane, i * 4)
  }
  let fin = FixedArray::make(32, 0U)
  for i = 0; i < 8; i = i + 1 {
    next_words(st, fin, i * 4)
  }
  let stream_key = FixedArray::make(4, 0U)
  next_words(st, stream_key, 0)
  let stream_fin : FixedArray[UInt32] = [fin[28], fin[29], fin[30], fin[31]]

  let (sv0_0, sv0_1, sv0_2, sv0_3) = aes_enc_words_scalar(
    t0,
    t1,
    t2,
    t3,
    fin[24],
    fin[25],
    fin[26],
    fin[27],
  )
  let sv0 : FixedArray[UInt32] = [sv0_0, sv0_1, sv0_2, sv0_3]
  let lane_sv0 = FixedArray::make(64, 0U)
  for i = 0; i < 16; i = i + 1 {
    let base = i * 4
    lane_sv0[base] = lane[base] ^ sv0_0
    lane_sv0[base + 1] = lane[base + 1] ^ sv0_1
    lane_sv0[base + 2] = lane[base + 2] ^ sv0_2
    lane_sv0[base + 3] = lane[base + 3] ^ sv0_3
  }
  { sv0, lane, lane_sv0, fin, stream_key, stream_fin, sbox, t0, t1, t2, t3, }
}

///|
/// Shared empty `Bytes` sentinel for portable short-path helpers.
pub let empty_bytes_dummy : Bytes = b""

///|
/// Shared empty `FixedArray[Byte]` sentinel for portable short-path helpers.
pub let empty_fixed_dummy : FixedArray[Byte] = []

///|
/// Portable fallback stub for fast CTR `UInt64` buffer fill (returns `false`).
#inline
pub fn ctr_fill_u64_fast_impl(
  _root : FixedArray[Byte],
  _blk : UInt64,
  _dst : FixedArray[UInt64],
  _off : Int32,
  _count : Int32,
) -> Bool {
  false
}
