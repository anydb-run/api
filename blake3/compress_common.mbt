// Scalar register-only single-block BLAKE3 compression (`hash_uint64_block`)

///|
/// Compresses a single block already parsed into `m0..m15` with standard `IV`, counter `0`,
/// `block_len`, and `CHUNK_START | CHUNK_END | ROOT` flags, returning the first 8 digest bytes
/// as a little-endian `UInt64`. Executes in 16 scalar `UInt32` registers with zero allocations.
pub fn hash_uint64_block(
  m0 : UInt32,
  m1 : UInt32,
  m2 : UInt32,
  m3 : UInt32,
  m4 : UInt32,
  m5 : UInt32,
  m6 : UInt32,
  m7 : UInt32,
  m8 : UInt32,
  m9 : UInt32,
  m10 : UInt32,
  m11 : UInt32,
  m12 : UInt32,
  m13 : UInt32,
  m14 : UInt32,
  m15 : UInt32,
  block_len : Int32,
) -> UInt64 {
  let mut k0 = m0
  let mut k1 = m1
  let mut k2 = m2
  let mut k3 = m3
  let mut k4 = m4
  let mut k5 = m5
  let mut k6 = m6
  let mut k7 = m7
  let mut k8 = m8
  let mut k9 = m9
  let mut k10 = m10
  let mut k11 = m11
  let mut k12 = m12
  let mut k13 = m13
  let mut k14 = m14
  let mut k15 = m15

  let mut v0 = 0x6A09_E667U
  let mut v1 = 0xBB67_AE85U
  let mut v2 = 0x3C6E_F372U
  let mut v3 = 0xA54F_F53AU
  let mut v4 = 0x510E_527FU
  let mut v5 = 0x9B05_688CU
  let mut v6 = 0x1F83_D9ABU
  let mut v7 = 0x5BE0_CD19U
  let mut v8 = 0x6A09_E667U
  let mut v9 = 0xBB67_AE85U
  let mut v10 = 0x3C6E_F372U
  let mut v11 = 0xA54F_F53AU
  let mut v12 = 0U
  let mut v13 = 0U
  let mut v14 = block_len.reinterpret_as_uint()
  let mut v15 = 11U // CHUNK_START | CHUNK_END | ROOT

  for r = 0; r < 7; r = r + 1 {
    v0 = v0 + v4 + k0
    v12 = @core.rotr32(v12 ^ v0, 16)
    v8 = v8 + v12
    v4 = @core.rotr32(v4 ^ v8, 12)
    v0 = v0 + v4 + k1
    v12 = @core.rotr32(v12 ^ v0, 8)
    v8 = v8 + v12
    v4 = @core.rotr32(v4 ^ v8, 7)

    v1 = v1 + v5 + k2
    v13 = @core.rotr32(v13 ^ v1, 16)
    v9 = v9 + v13
    v5 = @core.rotr32(v5 ^ v9, 12)
    v1 = v1 + v5 + k3
    v13 = @core.rotr32(v13 ^ v1, 8)
    v9 = v9 + v13
    v5 = @core.rotr32(v5 ^ v9, 7)

    v2 = v2 + v6 + k4
    v14 = @core.rotr32(v14 ^ v2, 16)
    v10 = v10 + v14
    v6 = @core.rotr32(v6 ^ v10, 12)
    v2 = v2 + v6 + k5
    v14 = @core.rotr32(v14 ^ v2, 8)
    v10 = v10 + v14
    v6 = @core.rotr32(v6 ^ v10, 7)

    v3 = v3 + v7 + k6
    v15 = @core.rotr32(v15 ^ v3, 16)
    v11 = v11 + v15
    v7 = @core.rotr32(v7 ^ v11, 12)
    v3 = v3 + v7 + k7
    v15 = @core.rotr32(v15 ^ v3, 8)
    v11 = v11 + v15
    v7 = @core.rotr32(v7 ^ v11, 7)

    v0 = v0 + v5 + k8
    v15 = @core.rotr32(v15 ^ v0, 16)
    v10 = v10 + v15
    v5 = @core.rotr32(v5 ^ v10, 12)
    v0 = v0 + v5 + k9
    v15 = @core.rotr32(v15 ^ v0, 8)
    v10 = v10 + v15
    v5 = @core.rotr32(v5 ^ v10, 7)

    v1 = v1 + v6 + k10
    v12 = @core.rotr32(v12 ^ v1, 16)
    v11 = v11 + v12
    v6 = @core.rotr32(v6 ^ v11, 12)
    v1 = v1 + v6 + k11
    v12 = @core.rotr32(v12 ^ v1, 8)
    v11 = v11 + v12
    v6 = @core.rotr32(v6 ^ v11, 7)

    v2 = v2 + v7 + k12
    v13 = @core.rotr32(v13 ^ v2, 16)
    v8 = v8 + v13
    v7 = @core.rotr32(v7 ^ v8, 12)
    v2 = v2 + v7 + k13
    v13 = @core.rotr32(v13 ^ v2, 8)
    v8 = v8 + v13
    v7 = @core.rotr32(v7 ^ v8, 7)

    v3 = v3 + v4 + k14
    v14 = @core.rotr32(v14 ^ v3, 16)
    v9 = v9 + v14
    v4 = @core.rotr32(v4 ^ v9, 12)
    v3 = v3 + v4 + k15
    v14 = @core.rotr32(v14 ^ v3, 8)
    v9 = v9 + v14
    v4 = @core.rotr32(v4 ^ v9, 7)

    if r < 6 {
      let t0 = k0
      let t1 = k1
      let t2 = k2
      let t3 = k3
      let t4 = k4
      let t5 = k5
      let t6 = k6
      let t7 = k7
      let t8 = k8
      let t9 = k9
      let t10 = k10
      let t11 = k11
      let t12 = k12
      let t13 = k13
      let t14 = k14
      let t15 = k15
      k0 = t2
      k1 = t6
      k2 = t3
      k3 = t10
      k4 = t7
      k5 = t0
      k6 = t4
      k7 = t13
      k8 = t1
      k9 = t11
      k10 = t12
      k11 = t5
      k12 = t9
      k13 = t14
      k14 = t15
      k15 = t8
    }
  }
  let h0 = v0 ^ v8
  let h1 = v1 ^ v9
  h0.to_uint64() | (h1.to_uint64() << 32)
}
