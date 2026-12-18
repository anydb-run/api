// Standard single-block BLAKE3 compression for domain seed derivation (`cv:flow:v1`)

///|
/// Expected byte length of the CAPTCHA HMAC/domain salt.
pub const SALT_LEN : Int32 = 32

///|
/// Expected byte length of the CAPTCHA challenge seed.
pub const SEED_LEN : Int32 = 16

///|
priv enum Domain {
  Layout
  Render
}

///|
#inline
fn Domain::tag_u32(self : Domain) -> UInt32 {
  match self {
    Layout => 1U
    Render => 2U
  }
}

///|
/// Derives a deterministic `UInt64` sub-seed via `@blake3.hash_uint64_block` matching Rust `b3_tree::hash`:
/// `blake3("cv:flow:v1" + salt[32] + seed[16] + [domain, round_idx])` -> first 8 bytes LE.
/// Runs completely in scalar locals with zero heap allocations.
fn derive_u64(
  salt : BytesView,
  seed : BytesView,
  domain : Domain,
  round_idx : Int32,
) -> UInt64 {
  let sr = salt.data()
  let so = salt.start_offset()
  let dr = seed.data()
  let doff = seed.start_offset()
  // Message block: "cv:flow:v1" (10B) + salt (32B) + seed (16B) + tag (1B) + round (1B) = 60B
  let m0 = 0x663A_7663U
  let m1 = 0x3A77_6F6CU
  let m2 = 0x3176U |
    (sr.unsafe_get(so).to_uint() << 16) |
    (sr.unsafe_get(so + 1).to_uint() << 24)
  let m3 = sr.unsafe_read_uint32_le(so + 2)
  let m4 = sr.unsafe_read_uint32_le(so + 6)
  let m5 = sr.unsafe_read_uint32_le(so + 10)
  let m6 = sr.unsafe_read_uint32_le(so + 14)
  let m7 = sr.unsafe_read_uint32_le(so + 18)
  let m8 = sr.unsafe_read_uint32_le(so + 22)
  let m9 = sr.unsafe_read_uint32_le(so + 26)
  let m10 = sr.unsafe_get(so + 30).to_uint() |
    (sr.unsafe_get(so + 31).to_uint() << 8) |
    (dr.unsafe_get(doff).to_uint() << 16) |
    (dr.unsafe_get(doff + 1).to_uint() << 24)
  let m11 = dr.unsafe_read_uint32_le(doff + 2)
  let m12 = dr.unsafe_read_uint32_le(doff + 6)
  let m13 = dr.unsafe_read_uint32_le(doff + 10)
  let m14 = dr.unsafe_get(doff + 14).to_uint() |
    (dr.unsafe_get(doff + 15).to_uint() << 8) |
    (domain.tag_u32() << 16) |
    ((round_idx.reinterpret_as_uint() & 0xFFU) << 24)
  @blake3.hash_uint64_block(
    m0, m1, m2, m3, m4, m5, m6, m7, m8, m9, m10, m11, m12, m13, m14, 0U, 60,
  )
}
