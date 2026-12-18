///|
#warnings("-alert_experimental")
#inline
fn v128_rotr16(v : V128) -> V128 {
  @simd.i8x16_shuffle(
    v, v, 2, 3, 0, 1, 6, 7, 4, 5, 10, 11, 8, 9, 14, 15, 12, 13,
  )
}

///|
#warnings("-alert_experimental")
#inline
fn v128_rotr8(v : V128) -> V128 {
  @simd.i8x16_shuffle(
    v, v, 1, 2, 3, 0, 5, 6, 7, 4, 9, 10, 11, 8, 13, 14, 15, 12,
  )
}

///|
#warnings("-alert_experimental")
#inline
fn v128_rotr12(v : V128) -> V128 {
  @simd.v128_or_(@simd.i32x4_shr_u(v, 12), @simd.i32x4_shl(v, 20))
}

///|
#warnings("-alert_experimental")
#inline
fn v128_rotr7(v : V128) -> V128 {
  @simd.v128_or_(@simd.i32x4_shr_u(v, 7), @simd.i32x4_shl(v, 25))
}

///|
#warnings("-alert_experimental")
#inline
fn transpose4_col(
  a : V128,
  b : V128,
  c : V128,
  d : V128,
  out : FixedArray[V128],
  off : Int32,
) -> Unit {
  let t0 = @simd.i8x16_shuffle(
    a, b, 0, 1, 2, 3, 16, 17, 18, 19, 4, 5, 6, 7, 20, 21, 22, 23,
  )
  let t1 = @simd.i8x16_shuffle(
    a, b, 8, 9, 10, 11, 24, 25, 26, 27, 12, 13, 14, 15, 28, 29, 30, 31,
  )
  let t2 = @simd.i8x16_shuffle(
    c, d, 0, 1, 2, 3, 16, 17, 18, 19, 4, 5, 6, 7, 20, 21, 22, 23,
  )
  let t3 = @simd.i8x16_shuffle(
    c, d, 8, 9, 10, 11, 24, 25, 26, 27, 12, 13, 14, 15, 28, 29, 30, 31,
  )
  out.unsafe_set(
    off,
    @simd.i8x16_shuffle(
      t0, t2, 0, 1, 2, 3, 4, 5, 6, 7, 16, 17, 18, 19, 20, 21, 22, 23,
    ),
  )
  out.unsafe_set(
    off + 1,
    @simd.i8x16_shuffle(
      t0, t2, 8, 9, 10, 11, 12, 13, 14, 15, 24, 25, 26, 27, 28, 29, 30, 31,
    ),
  )
  out.unsafe_set(
    off + 2,
    @simd.i8x16_shuffle(
      t1, t3, 0, 1, 2, 3, 4, 5, 6, 7, 16, 17, 18, 19, 20, 21, 22, 23,
    ),
  )
  out.unsafe_set(
    off + 3,
    @simd.i8x16_shuffle(
      t1, t3, 8, 9, 10, 11, 12, 13, 14, 15, 24, 25, 26, 27, 28, 29, 30, 31,
    ),
  )
}

///|
#warnings("-alert_experimental")
#inline
fn bytes_v128_le(b : Bytes, off : Int32) -> V128 {
  @simd.i32x4_const(
    @buf.read_uint32_le(b, off),
    @buf.read_uint32_le(b, off + 4),
    @buf.read_uint32_le(b, off + 8),
    @buf.read_uint32_le(b, off + 12),
  )
}

///|
#warnings("-alert_experimental")
#inline
fn u32_arr_v128(a : FixedArray[UInt32], off : Int32) -> V128 {
  @simd.i32x4_const(
    a.unsafe_get(off),
    a.unsafe_get(off + 1),
    a.unsafe_get(off + 2),
    a.unsafe_get(off + 3),
  )
}

///|
/// 4-way SIMD compression updating `cv[0..8]` vectors (`FixedArray[V128]`) for 4 lanes in parallel.
#warnings("-alert_experimental")
fn compress4_v128_step(
  cv : FixedArray[V128],
  m : FixedArray[V128],
  cnt_lo : V128,
  cnt_hi : V128,
  block_len_v : V128,
  flags_v : V128,
) -> Unit {
  let mut k0 = m.unsafe_get(0)
  let mut k1 = m.unsafe_get(1)
  let mut k2 = m.unsafe_get(2)
  let mut k3 = m.unsafe_get(3)
  let mut k4 = m.unsafe_get(4)
  let mut k5 = m.unsafe_get(5)
  let mut k6 = m.unsafe_get(6)
  let mut k7 = m.unsafe_get(7)
  let mut k8 = m.unsafe_get(8)
  let mut k9 = m.unsafe_get(9)
  let mut k10 = m.unsafe_get(10)
  let mut k11 = m.unsafe_get(11)
  let mut k12 = m.unsafe_get(12)
  let mut k13 = m.unsafe_get(13)
  let mut k14 = m.unsafe_get(14)
  let mut k15 = m.unsafe_get(15)

  let mut v0 = cv.unsafe_get(0)
  let mut v1 = cv.unsafe_get(1)
  let mut v2 = cv.unsafe_get(2)
  let mut v3 = cv.unsafe_get(3)
  let mut v4 = cv.unsafe_get(4)
  let mut v5 = cv.unsafe_get(5)
  let mut v6 = cv.unsafe_get(6)
  let mut v7 = cv.unsafe_get(7)
  let mut v8 = @simd.i32x4_splat(0x6A09_E667U)
  let mut v9 = @simd.i32x4_splat(0xBB67_AE85U)
  let mut v10 = @simd.i32x4_splat(0x3C6E_F372U)
  let mut v11 = @simd.i32x4_splat(0xA54F_F53AU)
  let mut v12 = cnt_lo
  let mut v13 = cnt_hi
  let mut v14 = block_len_v
  let mut v15 = flags_v

  for r = 0; r < 7; r = r + 1 {
    v0 = @simd.i32x4_add(@simd.i32x4_add(v0, v4), k0)
    v12 = v128_rotr16(@simd.v128_xor(v12, v0))
    v8 = @simd.i32x4_add(v8, v12)
    v4 = v128_rotr12(@simd.v128_xor(v4, v8))
    v0 = @simd.i32x4_add(@simd.i32x4_add(v0, v4), k1)
    v12 = v128_rotr8(@simd.v128_xor(v12, v0))
    v8 = @simd.i32x4_add(v8, v12)
    v4 = v128_rotr7(@simd.v128_xor(v4, v8))

    v1 = @simd.i32x4_add(@simd.i32x4_add(v1, v5), k2)
    v13 = v128_rotr16(@simd.v128_xor(v13, v1))
    v9 = @simd.i32x4_add(v9, v13)
    v5 = v128_rotr12(@simd.v128_xor(v5, v9))
    v1 = @simd.i32x4_add(@simd.i32x4_add(v1, v5), k3)
    v13 = v128_rotr8(@simd.v128_xor(v13, v1))
    v9 = @simd.i32x4_add(v9, v13)
    v5 = v128_rotr7(@simd.v128_xor(v5, v9))

    v2 = @simd.i32x4_add(@simd.i32x4_add(v2, v6), k4)
    v14 = v128_rotr16(@simd.v128_xor(v14, v2))
    v10 = @simd.i32x4_add(v10, v14)
    v6 = v128_rotr12(@simd.v128_xor(v6, v10))
    v2 = @simd.i32x4_add(@simd.i32x4_add(v2, v6), k5)
    v14 = v128_rotr8(@simd.v128_xor(v14, v2))
    v10 = @simd.i32x4_add(v10, v14)
    v6 = v128_rotr7(@simd.v128_xor(v6, v10))

    v3 = @simd.i32x4_add(@simd.i32x4_add(v3, v7), k6)
    v15 = v128_rotr16(@simd.v128_xor(v15, v3))
    v11 = @simd.i32x4_add(v11, v15)
    v7 = v128_rotr12(@simd.v128_xor(v7, v11))
    v3 = @simd.i32x4_add(@simd.i32x4_add(v3, v7), k7)
    v15 = v128_rotr8(@simd.v128_xor(v15, v3))
    v11 = @simd.i32x4_add(v11, v15)
    v7 = v128_rotr7(@simd.v128_xor(v7, v11))

    v0 = @simd.i32x4_add(@simd.i32x4_add(v0, v5), k8)
    v15 = v128_rotr16(@simd.v128_xor(v15, v0))
    v10 = @simd.i32x4_add(v10, v15)
    v5 = v128_rotr12(@simd.v128_xor(v5, v10))
    v0 = @simd.i32x4_add(@simd.i32x4_add(v0, v5), k9)
    v15 = v128_rotr8(@simd.v128_xor(v15, v0))
    v10 = @simd.i32x4_add(v10, v15)
    v5 = v128_rotr7(@simd.v128_xor(v5, v10))

    v1 = @simd.i32x4_add(@simd.i32x4_add(v1, v6), k10)
    v12 = v128_rotr16(@simd.v128_xor(v12, v1))
    v11 = @simd.i32x4_add(v11, v12)
    v6 = v128_rotr12(@simd.v128_xor(v6, v11))
    v1 = @simd.i32x4_add(@simd.i32x4_add(v1, v6), k11)
    v12 = v128_rotr8(@simd.v128_xor(v12, v1))
    v11 = @simd.i32x4_add(v11, v12)
    v6 = v128_rotr7(@simd.v128_xor(v6, v11))

    v2 = @simd.i32x4_add(@simd.i32x4_add(v2, v7), k12)
    v13 = v128_rotr16(@simd.v128_xor(v13, v2))
    v8 = @simd.i32x4_add(v8, v13)
    v7 = v128_rotr12(@simd.v128_xor(v7, v8))
    v2 = @simd.i32x4_add(@simd.i32x4_add(v2, v7), k13)
    v13 = v128_rotr8(@simd.v128_xor(v13, v2))
    v8 = @simd.i32x4_add(v8, v13)
    v7 = v128_rotr7(@simd.v128_xor(v7, v8))

    v3 = @simd.i32x4_add(@simd.i32x4_add(v3, v4), k14)
    v14 = v128_rotr16(@simd.v128_xor(v14, v3))
    v9 = @simd.i32x4_add(v9, v14)
    v4 = v128_rotr12(@simd.v128_xor(v4, v9))
    v3 = @simd.i32x4_add(@simd.i32x4_add(v3, v4), k15)
    v14 = v128_rotr8(@simd.v128_xor(v14, v3))
    v9 = @simd.i32x4_add(v9, v14)
    v4 = v128_rotr7(@simd.v128_xor(v4, v9))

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
  cv.unsafe_set(0, @simd.v128_xor(v0, v8))
  cv.unsafe_set(1, @simd.v128_xor(v1, v9))
  cv.unsafe_set(2, @simd.v128_xor(v2, v10))
  cv.unsafe_set(3, @simd.v128_xor(v3, v11))
  cv.unsafe_set(4, @simd.v128_xor(v4, v12))
  cv.unsafe_set(5, @simd.v128_xor(v5, v13))
  cv.unsafe_set(6, @simd.v128_xor(v6, v14))
  cv.unsafe_set(7, @simd.v128_xor(v7, v15))
}

///|
#warnings("-alert_experimental")
#inline
fn store4_transposed_cv(
  cv : FixedArray[V128],
  out : FixedArray[UInt32],
  out_off : Int32,
  scratch : FixedArray[V128],
) -> Unit {
  transpose4_col(
    cv.unsafe_get(0),
    cv.unsafe_get(1),
    cv.unsafe_get(2),
    cv.unsafe_get(3),
    scratch,
    0,
  )
  transpose4_col(
    cv.unsafe_get(4),
    cv.unsafe_get(5),
    cv.unsafe_get(6),
    cv.unsafe_get(7),
    scratch,
    4,
  )
  for lane = 0; lane < 4; lane = lane + 1 {
    let dst = out_off + lane * 8
    let lo = scratch.unsafe_get(lane)
    let hi = scratch.unsafe_get(lane + 4)
    out.unsafe_set(dst, @simd.i32x4_extract_lane(lo, 0))
    out.unsafe_set(dst + 1, @simd.i32x4_extract_lane(lo, 1))
    out.unsafe_set(dst + 2, @simd.i32x4_extract_lane(lo, 2))
    out.unsafe_set(dst + 3, @simd.i32x4_extract_lane(lo, 3))
    out.unsafe_set(dst + 4, @simd.i32x4_extract_lane(hi, 0))
    out.unsafe_set(dst + 5, @simd.i32x4_extract_lane(hi, 1))
    out.unsafe_set(dst + 6, @simd.i32x4_extract_lane(hi, 2))
    out.unsafe_set(dst + 7, @simd.i32x4_extract_lane(hi, 3))
  }
}

///|
/// Reusable V128 scratch workspace for 4-way Wasm SIMD compression.
#warnings("-alert_experimental")
pub struct SimdBatchCtx {
  priv m_vec : FixedArray[V128]
  priv cv_vec : FixedArray[V128]
}

///|
/// Allocates a fresh V128 batch scratch workspace.
#warnings("-alert_experimental")
pub fn SimdBatchCtx::new() -> SimdBatchCtx {
  let zero = @simd.i32x4_splat(0U)
  { m_vec: FixedArray::make(16, zero), cv_vec: FixedArray::make(8, zero), }
}

///|
#warnings("-alert_experimental")
fn compress_4_chunks_cv(
  data : Bytes,
  off : Int32,
  start_counter : UInt64,
  key_cv : FixedArray[UInt32],
  flags_extra : UInt32,
  out : FixedArray[UInt32],
  out_off : Int32,
  ctx : SimdBatchCtx,
  _scratch_m : FixedArray[UInt32],
) -> Unit {
  let m_vec = ctx.m_vec
  let cv_vec = ctx.cv_vec
  for i = 0; i < 8; i = i + 1 {
    cv_vec.unsafe_set(i, @simd.i32x4_splat(key_cv.unsafe_get(i)))
  }
  let c0 = start_counter
  let c1 = start_counter + 1UL
  let c2 = start_counter + 2UL
  let c3 = start_counter + 3UL
  let cnt_lo = @simd.i32x4_const(
    c0.to_uint(),
    c1.to_uint(),
    c2.to_uint(),
    c3.to_uint(),
  )
  let cnt_hi = @simd.i32x4_const(
    (c0 >> 32).to_uint(),
    (c1 >> 32).to_uint(),
    (c2 >> 32).to_uint(),
    (c3 >> 32).to_uint(),
  )
  let block_len_v = @simd.i32x4_splat(64U)
  let off1 = off + 1024
  let off2 = off + 2048
  let off3 = off + 3072
  for b = 0; b < 16; b = b + 1 {
    let bo = b * 64
    for g = 0; g < 4; g = g + 1 {
      let wo = bo + g * 16
      transpose4_col(
        bytes_v128_le(data, off + wo),
        bytes_v128_le(data, off1 + wo),
        bytes_v128_le(data, off2 + wo),
        bytes_v128_le(data, off3 + wo),
        m_vec,
        g * 4,
      )
    }
    let fl = flags_extra |
      (if b == 0 { @core.CHUNK_START } else { 0U }) |
      (if b == 15 { @core.CHUNK_END } else { 0U })
    compress4_v128_step(
      cv_vec,
      m_vec,
      cnt_lo,
      cnt_hi,
      block_len_v,
      @simd.i32x4_splat(fl),
    )
  }
  store4_transposed_cv(cv_vec, out, out_off, m_vec)
}

///|
/// Compresses `pair_cnt` parent CV pairs in 4-way V128 batches on Wasm.
#warnings("-alert_experimental")
pub fn compress_parent_pairs(
  src : FixedArray[UInt32],
  pair_cnt : Int32,
  key_cv : FixedArray[UInt32],
  flags_extra : UInt32,
  dst : FixedArray[UInt32],
  ctx : SimdBatchCtx,
  scratch_m : FixedArray[UInt32],
) -> Unit {
  let m_vec = ctx.m_vec
  let cv_vec = ctx.cv_vec
  let zero_v = @simd.i32x4_splat(0U)
  let blen_v = @simd.i32x4_splat(64U)
  let fl = @core.PARENT | flags_extra
  let fl_v = @simd.i32x4_splat(fl)
  let mut p = 0
  while p + 4 <= pair_cnt {
    for i = 0; i < 8; i = i + 1 {
      cv_vec.unsafe_set(i, @simd.i32x4_splat(key_cv.unsafe_get(i)))
    }
    let s0 = p * 16
    let s1 = s0 + 16
    let s2 = s0 + 32
    let s3 = s0 + 48
    for g = 0; g < 4; g = g + 1 {
      let wo = g * 4
      transpose4_col(
        u32_arr_v128(src, s0 + wo),
        u32_arr_v128(src, s1 + wo),
        u32_arr_v128(src, s2 + wo),
        u32_arr_v128(src, s3 + wo),
        m_vec,
        wo,
      )
    }
    compress4_v128_step(cv_vec, m_vec, zero_v, zero_v, blen_v, fl_v)
    store4_transposed_cv(cv_vec, dst, p * 8, m_vec)
    p += 4
  }
  while p < pair_cnt {
    @core.compress_words(
      key_cv,
      0,
      src,
      p * 16,
      0UL,
      64U,
      fl,
      dst,
      p * 8,
      false,
    )
    ignore(scratch_m)
    p += 1
  }
}

///|
/// Computes a BLAKE3 subtree hash or XOF output using Wasm V128 SIMD for multi-chunk inputs.
#warnings("-alert_experimental")
pub fn subtree_hash_impl(
  data : Bytes,
  start : Int32,
  len : Int32,
  start_chunk : UInt64,
  key_cv : FixedArray[UInt32],
  flags_extra : UInt32,
  is_root : Bool,
  xof_len : Int32,
) -> Bytes {
  if len <= @core.CHUNK_LEN && !(is_root && xof_len >= 0) {
    let scratch_m = FixedArray::make(16, 0U)
    let out_cv = FixedArray::make(8, 0U)
    @portable.chunk_cv_scalar(
      data, start, len, start_chunk, key_cv, flags_extra, out_cv, 0, is_root, scratch_m,
    )
    return @core.cv_words_to_bytes(out_cv, 0)
  }
  @portable.subtree_hash_common(
    data,
    start,
    len,
    start_chunk,
    key_cv,
    flags_extra,
    is_root,
    xof_len,
    SimdBatchCtx::new(),
    compress_4_chunks_cv,
    compress_parent_pairs,
  )
}
