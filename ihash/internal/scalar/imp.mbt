///|
#inline
fn w_pre_enc(s : @portable.Word4, rk : @portable.Word4) -> @portable.Word4 {
  @portable.w_xor(@portable.w_pre_r1(s, @portable.w_zero), rk)
}

///|
#inline
fn w_absorb_words(
  t0 : FixedArray[UInt32],
  t1 : FixedArray[UInt32],
  t2 : FixedArray[UInt32],
  t3 : FixedArray[UInt32],
  acc : FixedArray[UInt32],
  b : Int32,
  w0 : UInt32,
  w1 : UInt32,
  w2 : UInt32,
  w3 : UInt32,
) -> Unit {
  let s0 = acc.unsafe_get(b) ^ w0
  let s1 = acc.unsafe_get(b + 1) ^ w1
  let s2 = acc.unsafe_get(b + 2) ^ w2
  let s3 = acc.unsafe_get(b + 3) ^ w3
  acc.unsafe_set(
    b,
    t0.unsafe_get((s0 & 0xFFU).reinterpret_as_int()) ^
    t1.unsafe_get(((s1 >> 8) & 0xFFU).reinterpret_as_int()) ^
    t2.unsafe_get(((s2 >> 16) & 0xFFU).reinterpret_as_int()) ^
    t3.unsafe_get((s3 >> 24).reinterpret_as_int()),
  )
  acc.unsafe_set(
    b + 1,
    t0.unsafe_get((s1 & 0xFFU).reinterpret_as_int()) ^
    t1.unsafe_get(((s2 >> 8) & 0xFFU).reinterpret_as_int()) ^
    t2.unsafe_get(((s3 >> 16) & 0xFFU).reinterpret_as_int()) ^
    t3.unsafe_get((s0 >> 24).reinterpret_as_int()),
  )
  acc.unsafe_set(
    b + 2,
    t0.unsafe_get((s2 & 0xFFU).reinterpret_as_int()) ^
    t1.unsafe_get(((s3 >> 8) & 0xFFU).reinterpret_as_int()) ^
    t2.unsafe_get(((s0 >> 16) & 0xFFU).reinterpret_as_int()) ^
    t3.unsafe_get((s1 >> 24).reinterpret_as_int()),
  )
  acc.unsafe_set(
    b + 3,
    t0.unsafe_get((s3 & 0xFFU).reinterpret_as_int()) ^
    t1.unsafe_get(((s0 >> 8) & 0xFFU).reinterpret_as_int()) ^
    t2.unsafe_get(((s1 >> 16) & 0xFFU).reinterpret_as_int()) ^
    t3.unsafe_get((s2 >> 24).reinterpret_as_int()),
  )
}

///|
#inline
fn w_absorb_bytes_slot(
  t0 : FixedArray[UInt32],
  t1 : FixedArray[UInt32],
  t2 : FixedArray[UInt32],
  t3 : FixedArray[UInt32],
  acc : FixedArray[UInt32],
  slot : Int32,
  data : Bytes,
  off : Int32,
) -> Unit {
  w_absorb_words(
    t0,
    t1,
    t2,
    t3,
    acc,
    slot * 4,
    @buf.read_uint32_le(data, off),
    @buf.read_uint32_le(data, off + 4),
    @buf.read_uint32_le(data, off + 8),
    @buf.read_uint32_le(data, off + 12),
  )
}

///|
#inline
fn w_absorb_fixed_slot(
  t0 : FixedArray[UInt32],
  t1 : FixedArray[UInt32],
  t2 : FixedArray[UInt32],
  t3 : FixedArray[UInt32],
  acc : FixedArray[UInt32],
  slot : Int32,
  data : FixedArray[Byte],
  off : Int32,
) -> Unit {
  w_absorb_words(
    t0,
    t1,
    t2,
    t3,
    acc,
    slot * 4,
    @buf.fixedarray_read_uint32_le(data, off),
    @buf.fixedarray_read_uint32_le(data, off + 4),
    @buf.fixedarray_read_uint32_le(data, off + 8),
    @buf.fixedarray_read_uint32_le(data, off + 12),
  )
}

///|
#inline
fn w_absorb_slot(
  t0 : FixedArray[UInt32],
  t1 : FixedArray[UInt32],
  t2 : FixedArray[UInt32],
  t3 : FixedArray[UInt32],
  acc : FixedArray[UInt32],
  slot : Int32,
  is_fixed : Bool,
  bsrc : Bytes,
  fsrc : FixedArray[Byte],
  off : Int32,
) -> Unit {
  if is_fixed {
    w_absorb_fixed_slot(t0, t1, t2, t3, acc, slot, fsrc, off)
  } else {
    w_absorb_bytes_slot(t0, t1, t2, t3, acc, slot, bsrc, off)
  }
}

///|
fn w_compress_long_scalar(
  is_fixed : Bool,
  bsrc : Bytes,
  fsrc : FixedArray[Byte],
  off : Int32,
  len : Int32,
  seed : UInt64,
  want_hi : Bool,
) -> (@portable.Word4, @portable.Word4) {
  let seed0 = seed == 0UL
  let sv = if seed0 { @portable.w_zero } else { @portable.w_expand_seed(seed) }
  let lp = if seed0 { @portable.tbls.lane_sv0 } else { @portable.tbls.lane }
  let lk = @portable.w_dup32(len.reinterpret_as_uint())
  let t0 = @portable.tbls.t0
  let t1 = @portable.tbls.t1
  let t2 = @portable.tbls.t2
  let t3 = @portable.tbls.t3
  if len <= 512 {
    let acc = FixedArray::make(16, 0U)
    for i = 0; i < 4; i = i + 1 {
      let b = i * 4
      if seed0 {
        acc[b] = lp.unsafe_get(b)
        acc[b + 1] = lp.unsafe_get(b + 1)
        acc[b + 2] = lp.unsafe_get(b + 2)
        acc[b + 3] = lp.unsafe_get(b + 3)
      } else {
        acc[b] = lp.unsafe_get(b) ^ sv.w0
        acc[b + 1] = lp.unsafe_get(b + 1) ^ sv.w1
        acc[b + 2] = lp.unsafe_get(b + 2) ^ sv.w2
        acc[b + 3] = lp.unsafe_get(b + 3) ^ sv.w3
      }
      w_absorb_slot(t0, t1, t2, t3, acc, i, is_fixed, bsrc, fsrc, off + i * 16)
    }
    let end = off + len
    if len <= 192 {
      for i = 0; i < 4; i = i + 1 {
        w_absorb_slot(
          t0,
          t1,
          t2,
          t3,
          acc,
          i,
          is_fixed,
          bsrc,
          fsrc,
          end - 128 + (i ^ 2) * 16,
        )
      }
      for i = 0; i < 4; i = i + 1 {
        w_absorb_slot(
          t0,
          t1,
          t2,
          t3,
          acc,
          i,
          is_fixed,
          bsrc,
          fsrc,
          end - 64 + i * 16,
        )
      }
    } else {
      for i = 0; i < 4; i = i + 1 {
        w_absorb_slot(
          t0,
          t1,
          t2,
          t3,
          acc,
          i,
          is_fixed,
          bsrc,
          fsrc,
          off + 64 + (i ^ 2) * 16,
        )
      }
      if len > 256 {
        for i = 0; i < 4; i = i + 1 {
          w_absorb_slot(
            t0,
            t1,
            t2,
            t3,
            acc,
            i,
            is_fixed,
            bsrc,
            fsrc,
            off + 128 + i * 16,
          )
        }
        for i = 0; i < 4; i = i + 1 {
          w_absorb_slot(
            t0,
            t1,
            t2,
            t3,
            acc,
            i,
            is_fixed,
            bsrc,
            fsrc,
            off + 192 + (i ^ 2) * 16,
          )
        }
        if len > 384 {
          for i = 0; i < 4; i = i + 1 {
            w_absorb_slot(
              t0,
              t1,
              t2,
              t3,
              acc,
              i,
              is_fixed,
              bsrc,
              fsrc,
              off + 256 + i * 16,
            )
          }
          for i = 0; i < 4; i = i + 1 {
            w_absorb_slot(
              t0,
              t1,
              t2,
              t3,
              acc,
              i,
              is_fixed,
              bsrc,
              fsrc,
              off + 320 + (i ^ 2) * 16,
            )
          }
        }
      }
      for i = 0; i < 4; i = i + 1 {
        w_absorb_slot(
          t0,
          t1,
          t2,
          t3,
          acc,
          i,
          is_fixed,
          bsrc,
          fsrc,
          end - 128 + i * 16,
        )
      }
      for i = 0; i < 4; i = i + 1 {
        w_absorb_slot(
          t0,
          t1,
          t2,
          t3,
          acc,
          i,
          is_fixed,
          bsrc,
          fsrc,
          end - 64 + (i ^ 2) * 16,
        )
      }
    }
    return @portable.w_finalize4(
      @portable.w_ld_tbl(acc, 0),
      @portable.w_ld_tbl(acc, 1),
      @portable.w_ld_tbl(acc, 2),
      @portable.w_ld_tbl(acc, 3),
      lk,
      want_hi,
    )
  }
  if len <= 2048 {
    let acc = FixedArray::make(32, 0U)
    for i = 0; i < 8; i = i + 1 {
      let b = i * 4
      if seed0 {
        acc[b] = lp.unsafe_get(b)
        acc[b + 1] = lp.unsafe_get(b + 1)
        acc[b + 2] = lp.unsafe_get(b + 2)
        acc[b + 3] = lp.unsafe_get(b + 3)
      } else {
        acc[b] = lp.unsafe_get(b) ^ sv.w0
        acc[b + 1] = lp.unsafe_get(b + 1) ^ sv.w1
        acc[b + 2] = lp.unsafe_get(b + 2) ^ sv.w2
        acc[b + 3] = lp.unsafe_get(b + 3) ^ sv.w3
      }
      w_absorb_slot(t0, t1, t2, t3, acc, i, is_fixed, bsrc, fsrc, off + i * 16)
    }
    let mut p = off + 128
    let mut rem = ((len - 1) >> 7) - 1
    while rem >= 2 {
      for i = 0; i < 4; i = i + 1 {
        w_absorb_slot(
          t0,
          t1,
          t2,
          t3,
          acc,
          i,
          is_fixed,
          bsrc,
          fsrc,
          p + 64 + i * 16,
        )
        w_absorb_slot(
          t0,
          t1,
          t2,
          t3,
          acc,
          i + 4,
          is_fixed,
          bsrc,
          fsrc,
          p + i * 16,
        )
      }
      let p2 = p + 128
      for i = 0; i < 4; i = i + 1 {
        w_absorb_slot(t0, t1, t2, t3, acc, i, is_fixed, bsrc, fsrc, p2 + i * 16)
        w_absorb_slot(
          t0,
          t1,
          t2,
          t3,
          acc,
          i + 4,
          is_fixed,
          bsrc,
          fsrc,
          p2 + 64 + i * 16,
        )
      }
      p += 256
      rem -= 2
    }
    if rem == 1 {
      for i = 0; i < 4; i = i + 1 {
        w_absorb_slot(
          t0,
          t1,
          t2,
          t3,
          acc,
          i,
          is_fixed,
          bsrc,
          fsrc,
          p + 64 + i * 16,
        )
        w_absorb_slot(
          t0,
          t1,
          t2,
          t3,
          acc,
          i + 4,
          is_fixed,
          bsrc,
          fsrc,
          p + i * 16,
        )
      }
    }
    let last = off + len - 128
    for i = 0; i < 8; i = i + 1 {
      w_absorb_slot(
        t0,
        t1,
        t2,
        t3,
        acc,
        i,
        is_fixed,
        bsrc,
        fsrc,
        last + (i ^ 2) * 16,
      )
    }
    return @portable.w_finalize4(
      w_pre_enc(@portable.w_ld_tbl(acc, 0), @portable.w_ld_tbl(acc, 4)),
      w_pre_enc(@portable.w_ld_tbl(acc, 1), @portable.w_ld_tbl(acc, 5)),
      w_pre_enc(@portable.w_ld_tbl(acc, 2), @portable.w_ld_tbl(acc, 6)),
      w_pre_enc(@portable.w_ld_tbl(acc, 3), @portable.w_ld_tbl(acc, 7)),
      lk,
      want_hi,
    )
  }
  let lanes = FixedArray::make(64, 0U)
  for i = 0; i < 8; i = i + 1 {
    let bl = i * 4
    let bh = (8 + i) * 4
    if seed0 {
      lanes[bl] = lp.unsafe_get(bl)
      lanes[bl + 1] = lp.unsafe_get(bl + 1)
      lanes[bl + 2] = lp.unsafe_get(bl + 2)
      lanes[bl + 3] = lp.unsafe_get(bl + 3)
      lanes[bh] = lp.unsafe_get(bh)
      lanes[bh + 1] = lp.unsafe_get(bh + 1)
      lanes[bh + 2] = lp.unsafe_get(bh + 2)
      lanes[bh + 3] = lp.unsafe_get(bh + 3)
    } else {
      lanes[bl] = lp.unsafe_get(bl) ^ sv.w0
      lanes[bl + 1] = lp.unsafe_get(bl + 1) ^ sv.w1
      lanes[bl + 2] = lp.unsafe_get(bl + 2) ^ sv.w2
      lanes[bl + 3] = lp.unsafe_get(bl + 3) ^ sv.w3
      lanes[bh] = lp.unsafe_get(bh) ^ sv.w0
      lanes[bh + 1] = lp.unsafe_get(bh + 1) ^ sv.w1
      lanes[bh + 2] = lp.unsafe_get(bh + 2) ^ sv.w2
      lanes[bh + 3] = lp.unsafe_get(bh + 3) ^ sv.w3
    }
    w_absorb_slot(t0, t1, t2, t3, lanes, i, is_fixed, bsrc, fsrc, off + i * 16)
    w_absorb_slot(
      t0,
      t1,
      t2,
      t3,
      lanes,
      8 + i,
      is_fixed,
      bsrc,
      fsrc,
      off + 128 + i * 16,
    )
  }
  let mut p = off + 256
  let mut rem = ((len - 1) >> 8) - 1
  while rem >= 2 {
    for i = 0; i < 4; i = i + 1 {
      w_absorb_slot(
        t0,
        t1,
        t2,
        t3,
        lanes,
        12 + i,
        is_fixed,
        bsrc,
        fsrc,
        p + i * 16,
      )
      w_absorb_slot(
        t0,
        t1,
        t2,
        t3,
        lanes,
        i,
        is_fixed,
        bsrc,
        fsrc,
        p + (i + 4) * 16,
      )
      w_absorb_slot(
        t0,
        t1,
        t2,
        t3,
        lanes,
        4 + i,
        is_fixed,
        bsrc,
        fsrc,
        p + (i + 8) * 16,
      )
      w_absorb_slot(
        t0,
        t1,
        t2,
        t3,
        lanes,
        8 + i,
        is_fixed,
        bsrc,
        fsrc,
        p + (i + 12) * 16,
      )
    }
    let p2 = p + 256
    for i = 0; i < 4; i = i + 1 {
      w_absorb_slot(t0, t1, t2, t3, lanes, i, is_fixed, bsrc, fsrc, p2 + i * 16)
      w_absorb_slot(
        t0,
        t1,
        t2,
        t3,
        lanes,
        4 + i,
        is_fixed,
        bsrc,
        fsrc,
        p2 + 64 + i * 16,
      )
      w_absorb_slot(
        t0,
        t1,
        t2,
        t3,
        lanes,
        8 + i,
        is_fixed,
        bsrc,
        fsrc,
        p2 + 128 + i * 16,
      )
      w_absorb_slot(
        t0,
        t1,
        t2,
        t3,
        lanes,
        12 + i,
        is_fixed,
        bsrc,
        fsrc,
        p2 + 192 + i * 16,
      )
    }
    p += 512
    rem -= 2
  }
  if rem == 1 {
    for i = 0; i < 4; i = i + 1 {
      w_absorb_slot(
        t0,
        t1,
        t2,
        t3,
        lanes,
        12 + i,
        is_fixed,
        bsrc,
        fsrc,
        p + i * 16,
      )
      w_absorb_slot(
        t0,
        t1,
        t2,
        t3,
        lanes,
        i,
        is_fixed,
        bsrc,
        fsrc,
        p + (i + 4) * 16,
      )
      w_absorb_slot(
        t0,
        t1,
        t2,
        t3,
        lanes,
        4 + i,
        is_fixed,
        bsrc,
        fsrc,
        p + (i + 8) * 16,
      )
      w_absorb_slot(
        t0,
        t1,
        t2,
        t3,
        lanes,
        8 + i,
        is_fixed,
        bsrc,
        fsrc,
        p + (i + 12) * 16,
      )
    }
  }
  let last = off + len - 256
  for i = 0; i < 4; i = i + 1 {
    w_absorb_slot(
      t0,
      t1,
      t2,
      t3,
      lanes,
      i,
      is_fixed,
      bsrc,
      fsrc,
      last + 128 + i * 16,
    )
    w_absorb_slot(
      t0,
      t1,
      t2,
      t3,
      lanes,
      4 + i,
      is_fixed,
      bsrc,
      fsrc,
      last + 192 + i * 16,
    )
    w_absorb_slot(
      t0,
      t1,
      t2,
      t3,
      lanes,
      8 + i,
      is_fixed,
      bsrc,
      fsrc,
      last + i * 16,
    )
    w_absorb_slot(
      t0,
      t1,
      t2,
      t3,
      lanes,
      12 + i,
      is_fixed,
      bsrc,
      fsrc,
      last + 64 + i * 16,
    )
  }
  let m0 = w_pre_enc(@portable.w_ld_tbl(lanes, 0), @portable.w_ld_tbl(lanes, 8))
  let m1 = w_pre_enc(@portable.w_ld_tbl(lanes, 1), @portable.w_ld_tbl(lanes, 9))
  let m2 = w_pre_enc(
    @portable.w_ld_tbl(lanes, 2),
    @portable.w_ld_tbl(lanes, 10),
  )
  let m3 = w_pre_enc(
    @portable.w_ld_tbl(lanes, 3),
    @portable.w_ld_tbl(lanes, 11),
  )
  let m4 = w_pre_enc(
    @portable.w_ld_tbl(lanes, 4),
    @portable.w_ld_tbl(lanes, 12),
  )
  let m5 = w_pre_enc(
    @portable.w_ld_tbl(lanes, 5),
    @portable.w_ld_tbl(lanes, 13),
  )
  let m6 = w_pre_enc(
    @portable.w_ld_tbl(lanes, 6),
    @portable.w_ld_tbl(lanes, 14),
  )
  let m7 = w_pre_enc(
    @portable.w_ld_tbl(lanes, 7),
    @portable.w_ld_tbl(lanes, 15),
  )
  @portable.w_finalize4(
    w_pre_enc(m0, m4),
    w_pre_enc(m1, m5),
    w_pre_enc(m2, m6),
    w_pre_enc(m3, m7),
    lk,
    want_hi,
  )
}

///|
#inline
fn w_hash_core(
  is_fixed : Bool,
  bsrc : Bytes,
  fsrc : FixedArray[Byte],
  off : Int32,
  len : Int32,
  seed : UInt64,
  want_hi : Bool,
) -> (@portable.Word4, @portable.Word4) {
  if len <= 128 {
    @portable.w_compress_short(is_fixed, bsrc, fsrc, off, len, seed, want_hi)
  } else {
    w_compress_long_scalar(is_fixed, bsrc, fsrc, off, len, seed, want_hi)
  }
}

///|
/// Computes the 64-bit scalar `ihash` digest of a `Bytes` slice.
#inline
pub fn hash64_bytes_impl(
  data : Bytes,
  off : Int32,
  len : Int32,
  seed : UInt64,
) -> UInt64 {
  let (lo, _) = w_hash_core(
    false, data, @portable.empty_fixed_dummy, off, len, seed, false,
  )
  @portable.w_to_u64(lo)
}

///|
/// Computes the 64-bit scalar `ihash` digest of a `FixedArray[Byte]` slice.
#inline
pub fn hash64_fixed_impl(
  data : FixedArray[Byte],
  off : Int32,
  len : Int32,
  seed : UInt64,
) -> UInt64 {
  let (lo, _) = w_hash_core(
    true, @portable.empty_bytes_dummy, data, off, len, seed, false,
  )
  @portable.w_to_u64(lo)
}

///|
/// Computes the 128-bit scalar `ihash` digest of a `Bytes` slice.
#inline
pub fn hash128_bytes_impl(
  data : Bytes,
  off : Int32,
  len : Int32,
  seed : UInt64,
  out : FixedArray[Byte],
) -> Unit {
  let (lo, _) = w_hash_core(
    false, data, @portable.empty_fixed_dummy, off, len, seed, false,
  )
  @portable.w_st_fixed(out, 0, lo)
}

///|
/// Computes the 256-bit scalar `ihash` digest of a `Bytes` slice.
#inline
pub fn hash256_bytes_impl(
  data : Bytes,
  off : Int32,
  len : Int32,
  seed : UInt64,
  out : FixedArray[Byte],
) -> Unit {
  let (lo, hi) = w_hash_core(
    false, data, @portable.empty_fixed_dummy, off, len, seed, true,
  )
  @portable.w_st_fixed(out, 0, lo)
  @portable.w_st_fixed(out, 16, hi)
}

///|
/// Computes the 256-bit scalar `ihash` digest of a `FixedArray[Byte]` slice.
#inline
pub fn hash256_fixed_impl(
  data : FixedArray[Byte],
  off : Int32,
  len : Int32,
  seed : UInt64,
  out : FixedArray[Byte],
) -> Unit {
  let (lo, hi) = w_hash_core(
    true, @portable.empty_bytes_dummy, data, off, len, seed, true,
  )
  @portable.w_st_fixed(out, 0, lo)
  @portable.w_st_fixed(out, 16, hi)
}

///|
#inline
fn ctr_1x_scalar(
  rk0 : @portable.Word4,
  rk1 : @portable.Word4,
  rk2 : @portable.Word4,
  blk_start : UInt64,
  buf : FixedArray[Byte],
  off : Int32,
  len : Int32,
  do_xor : Bool,
) -> Unit {
  let t0 = @portable.tbls.t0
  let t1 = @portable.tbls.t1
  let t2 = @portable.tbls.t2
  let t3 = @portable.tbls.t3
  let sb = @portable.tbls.sbox
  let mut blk = blk_start
  let mut p = off
  let mut rem = len
  while rem >= 16 {
    let hi = blk * @portable.M_CTR
    let mut s0 = (blk & 0xFFFF_FFFFUL).to_uint() ^ rk0.w0
    let mut s1 = ((blk >> 32) & 0xFFFF_FFFFUL).to_uint() ^ rk0.w1
    let mut s2 = (hi & 0xFFFF_FFFFUL).to_uint() ^ rk0.w2
    let mut s3 = ((hi >> 32) & 0xFFFF_FFFFUL).to_uint() ^ rk0.w3

    // Round 1 ^ rk1
    let a0 = t0.unsafe_get((s0 & 0xFFU).reinterpret_as_int()) ^
      t1.unsafe_get(((s1 >> 8) & 0xFFU).reinterpret_as_int()) ^
      t2.unsafe_get(((s2 >> 16) & 0xFFU).reinterpret_as_int()) ^
      t3.unsafe_get((s3 >> 24).reinterpret_as_int()) ^
      rk1.w0
    let a1 = t0.unsafe_get((s1 & 0xFFU).reinterpret_as_int()) ^
      t1.unsafe_get(((s2 >> 8) & 0xFFU).reinterpret_as_int()) ^
      t2.unsafe_get(((s3 >> 16) & 0xFFU).reinterpret_as_int()) ^
      t3.unsafe_get((s0 >> 24).reinterpret_as_int()) ^
      rk1.w1
    let a2 = t0.unsafe_get((s2 & 0xFFU).reinterpret_as_int()) ^
      t1.unsafe_get(((s3 >> 8) & 0xFFU).reinterpret_as_int()) ^
      t2.unsafe_get(((s0 >> 16) & 0xFFU).reinterpret_as_int()) ^
      t3.unsafe_get((s1 >> 24).reinterpret_as_int()) ^
      rk1.w2
    let a3 = t0.unsafe_get((s3 & 0xFFU).reinterpret_as_int()) ^
      t1.unsafe_get(((s0 >> 8) & 0xFFU).reinterpret_as_int()) ^
      t2.unsafe_get(((s1 >> 16) & 0xFFU).reinterpret_as_int()) ^
      t3.unsafe_get((s2 >> 24).reinterpret_as_int()) ^
      rk1.w3

    // Round 2 ^ rk2
    s0 = t0.unsafe_get((a0 & 0xFFU).reinterpret_as_int()) ^
      t1.unsafe_get(((a1 >> 8) & 0xFFU).reinterpret_as_int()) ^
      t2.unsafe_get(((a2 >> 16) & 0xFFU).reinterpret_as_int()) ^
      t3.unsafe_get((a3 >> 24).reinterpret_as_int()) ^
      rk2.w0
    s1 = t0.unsafe_get((a1 & 0xFFU).reinterpret_as_int()) ^
      t1.unsafe_get(((a2 >> 8) & 0xFFU).reinterpret_as_int()) ^
      t2.unsafe_get(((a3 >> 16) & 0xFFU).reinterpret_as_int()) ^
      t3.unsafe_get((a0 >> 24).reinterpret_as_int()) ^
      rk2.w1
    s2 = t0.unsafe_get((a2 & 0xFFU).reinterpret_as_int()) ^
      t1.unsafe_get(((a3 >> 8) & 0xFFU).reinterpret_as_int()) ^
      t2.unsafe_get(((a0 >> 16) & 0xFFU).reinterpret_as_int()) ^
      t3.unsafe_get((a1 >> 24).reinterpret_as_int()) ^
      rk2.w2
    s3 = t0.unsafe_get((a3 & 0xFFU).reinterpret_as_int()) ^
      t1.unsafe_get(((a0 >> 8) & 0xFFU).reinterpret_as_int()) ^
      t2.unsafe_get(((a1 >> 16) & 0xFFU).reinterpret_as_int()) ^
      t3.unsafe_get((a2 >> 24).reinterpret_as_int()) ^
      rk2.w3

    // Round 3 final ^ rk0
    let mut k0 = sb.unsafe_get((s0 & 0xFFU).reinterpret_as_int()).to_uint() ^
      (sb.unsafe_get(((s1 >> 8) & 0xFFU).reinterpret_as_int()).to_uint() << 8) ^
      (sb.unsafe_get(((s2 >> 16) & 0xFFU).reinterpret_as_int()).to_uint() << 16) ^
      (sb.unsafe_get((s3 >> 24).reinterpret_as_int()).to_uint() << 24) ^
      rk0.w0
    let mut k1 = sb.unsafe_get((s1 & 0xFFU).reinterpret_as_int()).to_uint() ^
      (sb.unsafe_get(((s2 >> 8) & 0xFFU).reinterpret_as_int()).to_uint() << 8) ^
      (sb.unsafe_get(((s3 >> 16) & 0xFFU).reinterpret_as_int()).to_uint() << 16) ^
      (sb.unsafe_get((s0 >> 24).reinterpret_as_int()).to_uint() << 24) ^
      rk0.w1
    let mut k2 = sb.unsafe_get((s2 & 0xFFU).reinterpret_as_int()).to_uint() ^
      (sb.unsafe_get(((s3 >> 8) & 0xFFU).reinterpret_as_int()).to_uint() << 8) ^
      (sb.unsafe_get(((s0 >> 16) & 0xFFU).reinterpret_as_int()).to_uint() << 16) ^
      (sb.unsafe_get((s1 >> 24).reinterpret_as_int()).to_uint() << 24) ^
      rk0.w2
    let mut k3 = sb.unsafe_get((s3 & 0xFFU).reinterpret_as_int()).to_uint() ^
      (sb.unsafe_get(((s0 >> 8) & 0xFFU).reinterpret_as_int()).to_uint() << 8) ^
      (sb.unsafe_get(((s1 >> 16) & 0xFFU).reinterpret_as_int()).to_uint() << 16) ^
      (sb.unsafe_get((s2 >> 24).reinterpret_as_int()).to_uint() << 24) ^
      rk0.w3

    if do_xor {
      k0 = k0 ^ @buf.fixedarray_read_uint32_le(buf, p)
      k1 = k1 ^ @buf.fixedarray_read_uint32_le(buf, p + 4)
      k2 = k2 ^ @buf.fixedarray_read_uint32_le(buf, p + 8)
      k3 = k3 ^ @buf.fixedarray_read_uint32_le(buf, p + 12)
    }
    @buf.fixedarray_write_uint32_le(buf, p, k0)
    @buf.fixedarray_write_uint32_le(buf, p + 4, k1)
    @buf.fixedarray_write_uint32_le(buf, p + 8, k2)
    @buf.fixedarray_write_uint32_le(buf, p + 12, k3)
    p += 16
    rem -= 16
    blk += 1UL
  }
}

///|
/// Generates or XORs `ihash` CTR keystream blocks in 16-byte chunks using scalar T-tables.
pub fn ctr_blocks_impl(
  root : FixedArray[Byte],
  blk : UInt64,
  buf : FixedArray[Byte],
  off : Int32,
  len : Int32,
  do_xor : Bool,
) -> Unit {
  let r0 = @portable.w_ld_fixed(root, 0)
  let r1 = @portable.w_ld_fixed(root, 16)
  let ks = @portable.w_ld_tbl(@portable.tbls.stream_key, 0)
  let sf = @portable.w_ld_tbl(@portable.tbls.stream_fin, 0)
  let rk0 = @portable.w_xor(r0, @portable.w_pre_r1(r1, ks))
  let rk1 = @portable.w_xor(r1, sf)
  let rk2 = @portable.w_xor(r0, ks)
  ctr_1x_scalar(rk0, rk1, rk2, blk, buf, off, len, do_xor)
}

///|
/// Scalar backend bulk `UInt64` CTR keystream generator (2 words per 16-byte block).
pub fn ctr_fill_u64_fast_impl(
  root : FixedArray[Byte],
  blk_start : UInt64,
  dst : FixedArray[UInt64],
  off : Int32,
  count : Int32,
) -> Bool {
  if count <= 1 {
    return false
  }
  let r0 = @portable.w_ld_fixed(root, 0)
  let r1 = @portable.w_ld_fixed(root, 16)
  let ks = @portable.w_ld_tbl(@portable.tbls.stream_key, 0)
  let sf = @portable.w_ld_tbl(@portable.tbls.stream_fin, 0)
  let rk0 = @portable.w_xor(r0, @portable.w_pre_r1(r1, ks))
  let rk1 = @portable.w_xor(r1, sf)
  let rk2 = @portable.w_xor(r0, ks)
  let t0 = @portable.tbls.t0
  let t1 = @portable.tbls.t1
  let t2 = @portable.tbls.t2
  let t3 = @portable.tbls.t3
  let sb = @portable.tbls.sbox
  let mut blk = blk_start
  let mut p = off
  let mut rem = count
  while rem >= 2 {
    let hi = blk * @portable.M_CTR
    let mut s0 = (blk & 0xFFFF_FFFFUL).to_uint() ^ rk0.w0
    let mut s1 = ((blk >> 32) & 0xFFFF_FFFFUL).to_uint() ^ rk0.w1
    let mut s2 = (hi & 0xFFFF_FFFFUL).to_uint() ^ rk0.w2
    let mut s3 = ((hi >> 32) & 0xFFFF_FFFFUL).to_uint() ^ rk0.w3

    let a0 = t0.unsafe_get((s0 & 0xFFU).reinterpret_as_int()) ^
      t1.unsafe_get(((s1 >> 8) & 0xFFU).reinterpret_as_int()) ^
      t2.unsafe_get(((s2 >> 16) & 0xFFU).reinterpret_as_int()) ^
      t3.unsafe_get((s3 >> 24).reinterpret_as_int()) ^
      rk1.w0
    let a1 = t0.unsafe_get((s1 & 0xFFU).reinterpret_as_int()) ^
      t1.unsafe_get(((s2 >> 8) & 0xFFU).reinterpret_as_int()) ^
      t2.unsafe_get(((s3 >> 16) & 0xFFU).reinterpret_as_int()) ^
      t3.unsafe_get((s0 >> 24).reinterpret_as_int()) ^
      rk1.w1
    let a2 = t0.unsafe_get((s2 & 0xFFU).reinterpret_as_int()) ^
      t1.unsafe_get(((s3 >> 8) & 0xFFU).reinterpret_as_int()) ^
      t2.unsafe_get(((s0 >> 16) & 0xFFU).reinterpret_as_int()) ^
      t3.unsafe_get((s1 >> 24).reinterpret_as_int()) ^
      rk1.w2
    let a3 = t0.unsafe_get((s3 & 0xFFU).reinterpret_as_int()) ^
      t1.unsafe_get(((s0 >> 8) & 0xFFU).reinterpret_as_int()) ^
      t2.unsafe_get(((s1 >> 16) & 0xFFU).reinterpret_as_int()) ^
      t3.unsafe_get((s2 >> 24).reinterpret_as_int()) ^
      rk1.w3

    s0 = t0.unsafe_get((a0 & 0xFFU).reinterpret_as_int()) ^
      t1.unsafe_get(((a1 >> 8) & 0xFFU).reinterpret_as_int()) ^
      t2.unsafe_get(((a2 >> 16) & 0xFFU).reinterpret_as_int()) ^
      t3.unsafe_get((a3 >> 24).reinterpret_as_int()) ^
      rk2.w0
    s1 = t0.unsafe_get((a1 & 0xFFU).reinterpret_as_int()) ^
      t1.unsafe_get(((a2 >> 8) & 0xFFU).reinterpret_as_int()) ^
      t2.unsafe_get(((a3 >> 16) & 0xFFU).reinterpret_as_int()) ^
      t3.unsafe_get((a0 >> 24).reinterpret_as_int()) ^
      rk2.w1
    s2 = t0.unsafe_get((a2 & 0xFFU).reinterpret_as_int()) ^
      t1.unsafe_get(((a3 >> 8) & 0xFFU).reinterpret_as_int()) ^
      t2.unsafe_get(((a0 >> 16) & 0xFFU).reinterpret_as_int()) ^
      t3.unsafe_get((a1 >> 24).reinterpret_as_int()) ^
      rk2.w2
    s3 = t0.unsafe_get((a3 & 0xFFU).reinterpret_as_int()) ^
      t1.unsafe_get(((a0 >> 8) & 0xFFU).reinterpret_as_int()) ^
      t2.unsafe_get(((a1 >> 16) & 0xFFU).reinterpret_as_int()) ^
      t3.unsafe_get((a2 >> 24).reinterpret_as_int()) ^
      rk2.w3

    let k0 = sb.unsafe_get((s0 & 0xFFU).reinterpret_as_int()).to_uint() ^
      (sb.unsafe_get(((s1 >> 8) & 0xFFU).reinterpret_as_int()).to_uint() << 8) ^
      (sb.unsafe_get(((s2 >> 16) & 0xFFU).reinterpret_as_int()).to_uint() << 16) ^
      (sb.unsafe_get((s3 >> 24).reinterpret_as_int()).to_uint() << 24) ^
      rk0.w0
    let k1 = sb.unsafe_get((s1 & 0xFFU).reinterpret_as_int()).to_uint() ^
      (sb.unsafe_get(((s2 >> 8) & 0xFFU).reinterpret_as_int()).to_uint() << 8) ^
      (sb.unsafe_get(((s3 >> 16) & 0xFFU).reinterpret_as_int()).to_uint() << 16) ^
      (sb.unsafe_get((s0 >> 24).reinterpret_as_int()).to_uint() << 24) ^
      rk0.w1
    let k2 = sb.unsafe_get((s2 & 0xFFU).reinterpret_as_int()).to_uint() ^
      (sb.unsafe_get(((s3 >> 8) & 0xFFU).reinterpret_as_int()).to_uint() << 8) ^
      (sb.unsafe_get(((s0 >> 16) & 0xFFU).reinterpret_as_int()).to_uint() << 16) ^
      (sb.unsafe_get((s1 >> 24).reinterpret_as_int()).to_uint() << 24) ^
      rk0.w2
    let k3 = sb.unsafe_get((s3 & 0xFFU).reinterpret_as_int()).to_uint() ^
      (sb.unsafe_get(((s0 >> 8) & 0xFFU).reinterpret_as_int()).to_uint() << 8) ^
      (sb.unsafe_get(((s1 >> 16) & 0xFFU).reinterpret_as_int()).to_uint() << 16) ^
      (sb.unsafe_get((s2 >> 24).reinterpret_as_int()).to_uint() << 24) ^
      rk0.w3

    dst.unsafe_set(p, k0.to_uint64() | (k1.to_uint64() << 32))
    dst.unsafe_set(p + 1, k2.to_uint64() | (k3.to_uint64() << 32))
    p += 2
    rem -= 2
    blk += 1UL
  }
  true
}
