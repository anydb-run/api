///|
#warnings("-alert_experimental")
let vp_zero : V128 = @simd.i32x4_const(0U, 0U, 0U, 0U)

///|
#warnings("-alert_experimental")
let vp_0f : V128 = @simd.i8x16_splat(b'\x0F')

///|
#warnings("-alert_experimental")
let vp_8f : V128 = @simd.i8x16_splat(b'\x8F')

///|
#warnings("-alert_experimental")
let vp_1b : V128 = @simd.i8x16_splat(b'\x1B')

///|
#warnings("-alert_experimental")
let vp_ipt_lo : V128 = @simd.i8x16_const(
  b'\x00', b'\x01', b'\x20', b'\x21', b'\x46', b'\x47', b'\x66', b'\x67', b'\x4C',
  b'\x4D', b'\x6C', b'\x6D', b'\x0A', b'\x0B', b'\x2A', b'\x2B',
)

///|
#warnings("-alert_experimental")
let vp_ipt_hi : V128 = @simd.i8x16_const(
  b'\x00', b'\x3C', b'\xD5', b'\xE9', b'\x34', b'\x08', b'\xE1', b'\xDD', b'\xE5',
  b'\xD9', b'\x30', b'\x0C', b'\xD1', b'\xED', b'\x04', b'\x38',
)

///|
#warnings("-alert_experimental")
let vp_log16 : V128 = @simd.i8x16_const(
  b'\xC0', b'\x00', b'\x01', b'\x04', b'\x02', b'\x08', b'\x05', b'\x0A', b'\x03',
  b'\x0E', b'\x09', b'\x07', b'\x06', b'\x0D', b'\x0B', b'\x0C',
)

///|
#warnings("-alert_experimental")
let vp_exp16 : V128 = @simd.i8x16_const(
  b'\x01', b'\x02', b'\x04', b'\x08', b'\x03', b'\x06', b'\x0C', b'\x0B', b'\x05',
  b'\x0A', b'\x07', b'\x0E', b'\x0F', b'\x0D', b'\x09', b'\x01',
)

///|
#warnings("-alert_experimental")
let vp_log_inv16 : V128 = @simd.i8x16_const(
  b'\xC0', b'\x00', b'\x0E', b'\x0B', b'\x0D', b'\x07', b'\x0A', b'\x05', b'\x0C',
  b'\x01', b'\x06', b'\x08', b'\x09', b'\x02', b'\x04', b'\x03',
)

///|
#warnings("-alert_experimental")
let vp_sq_nu16 : V128 = @simd.i8x16_const(
  b'\x00', b'\x08', b'\x06', b'\x0E', b'\x0B', b'\x03', b'\x0D', b'\x05', b'\x0A',
  b'\x02', b'\x0C', b'\x04', b'\x01', b'\x09', b'\x07', b'\x0F',
)

///|
#warnings("-alert_experimental")
let vp_sbo_lo : V128 = @simd.i8x16_const(
  b'\x63', b'\x7C', b'\xD1', b'\xCE', b'\xC8', b'\xD7', b'\x7A', b'\x65', b'\x55',
  b'\x4A', b'\xE7', b'\xF8', b'\xFE', b'\xE1', b'\x4C', b'\x53',
)

///|
#warnings("-alert_experimental")
let vp_sbo_hi : V128 = @simd.i8x16_const(
  b'\x00', b'\x52', b'\x3E', b'\x6C', b'\x65', b'\x37', b'\x5B', b'\x09', b'\x60',
  b'\x32', b'\x5E', b'\x0C', b'\x05', b'\x57', b'\x3B', b'\x69',
)

///|
#warnings("-alert_experimental")
let vp_sr_perm : V128 = @simd.i8x16_const(
  b'\x00', b'\x05', b'\x0A', b'\x0F', b'\x04', b'\x09', b'\x0E', b'\x03', b'\x08',
  b'\x0D', b'\x02', b'\x07', b'\x0C', b'\x01', b'\x06', b'\x0B',
)

///|
#warnings("-alert_experimental")
let vp_sr_rot8_perm : V128 = @simd.i8x16_const(
  b'\x05', b'\x0A', b'\x0F', b'\x00', b'\x09', b'\x0E', b'\x03', b'\x04', b'\x0D',
  b'\x02', b'\x07', b'\x08', b'\x01', b'\x06', b'\x0B', b'\x0C',
)

///|
#warnings("-alert_experimental")
#inline
fn vp_pair64(lo : UInt64, hi : UInt64) -> V128 {
  @simd.i64x2_replace_lane(@simd.i64x2_splat(lo), hi, 1)
}

///|
#warnings("-alert_experimental")
#inline
fn vp_from_word(w : @portable.Word4) -> V128 {
  let lo = w.w0.to_uint64() | (w.w1.to_uint64() << 32)
  let hi = w.w2.to_uint64() | (w.w3.to_uint64() << 32)
  vp_pair64(lo, hi)
}

///|
#warnings("-alert_experimental")
#inline
fn vp_to_word(v : V128) -> @portable.Word4 {
  let lo = @simd.i64x2_extract_lane(v, 0)
  let hi = @simd.i64x2_extract_lane(v, 1)
  {
    w0: (lo & 0xFFFF_FFFFUL).to_uint(),
    w1: ((lo >> 32) & 0xFFFF_FFFFUL).to_uint(),
    w2: (hi & 0xFFFF_FFFFUL).to_uint(),
    w3: ((hi >> 32) & 0xFFFF_FFFFUL).to_uint(),
  }
}

///|
#warnings("-alert_experimental")
#inline
fn vp_ld_tbl(arr : FixedArray[UInt32], idx : Int32) -> V128 {
  vp_from_word(@portable.w_ld_tbl(arr, idx))
}

///|
#warnings("-alert_experimental")
#inline
fn vp_ld_blk(
  is_fixed : Bool,
  bsrc : Bytes,
  fsrc : FixedArray[Byte],
  off : Int32,
) -> V128 {
  let raw = if is_fixed { fsrc.unsafe_reinterpret_as_bytes() } else { bsrc }
  vp_pair64(raw.unsafe_read_uint64_le(off), raw.unsafe_read_uint64_le(off + 8))
}

///|
#warnings("-alert_experimental")
#inline
fn vp_gf16_mul(la : V128, lb : V128) -> V128 {
  let s = @simd.i8x16_add(la, lb)
  let lo = @simd.v128_and_(s, vp_8f)
  let hi = @simd.v128_and_(@simd.i16x8_shr_u(s, 4), vp_0f)
  @simd.i8x16_swizzle(vp_exp16, @simd.i8x16_add(lo, hi))
}

///|
#warnings("-alert_experimental")
#inline
fn vp_sub_bytes(x : V128) -> V128 {
  let lo = @simd.v128_and_(x, vp_0f)
  let hi = @simd.v128_and_(@simd.i16x8_shr_u(x, 4), vp_0f)
  let p = @simd.v128_xor(
    @simd.i8x16_swizzle(vp_ipt_lo, lo),
    @simd.i8x16_swizzle(vp_ipt_hi, hi),
  )
  let a0 = @simd.v128_and_(p, vp_0f)
  let a1 = @simd.v128_and_(@simd.i16x8_shr_u(p, 4), vp_0f)
  let a01 = @simd.v128_xor(a0, a1)
  let la0 = @simd.i8x16_swizzle(vp_log16, a0)
  let la1 = @simd.i8x16_swizzle(vp_log16, a1)
  let la01 = @simd.i8x16_swizzle(vp_log16, a01)
  let prod = vp_gf16_mul(la0, la01)
  let d = @simd.v128_xor(prod, @simd.i8x16_swizzle(vp_sq_nu16, a1))
  let linv = @simd.i8x16_swizzle(vp_log_inv16, d)
  let b0 = vp_gf16_mul(la01, linv)
  let b1 = vp_gf16_mul(la1, linv)
  @simd.v128_xor(
    @simd.i8x16_swizzle(vp_sbo_lo, b0),
    @simd.i8x16_swizzle(vp_sbo_hi, b1),
  )
}

///|
#warnings("-alert_experimental")
fn vp_pre_r1(a : V128, b : V128) -> V128 {
  let sb = vp_sub_bytes(@simd.v128_xor(a, b))
  let sr = @simd.i8x16_swizzle(sb, vp_sr_perm)
  let rot1 = @simd.i8x16_swizzle(sb, vp_sr_rot8_perm)
  let t = @simd.v128_xor(sr, rot1)
  let t_rot2 = @simd.v128_or_(@simd.i32x4_shl(t, 16), @simd.i32x4_shr_u(t, 16))
  let xtime_t = @simd.v128_xor(
    @simd.i8x16_add(t, t),
    @simd.v128_and_(@simd.i8x16_lt_s(t, vp_zero), vp_1b),
  )
  @simd.v128_xor(@simd.v128_xor(xtime_t, rot1), t_rot2)
}

///|
#warnings("-alert_experimental")
#inline
fn vp_pre_fl(a : V128, b : V128) -> V128 {
  let sb = vp_sub_bytes(@simd.v128_xor(a, b))
  @simd.i8x16_swizzle(sb, vp_sr_perm)
}

///|
#warnings("-alert_experimental")
#inline
fn vp_pre_enc(s : V128, rk : V128) -> V128 {
  @simd.v128_xor(vp_pre_r1(s, vp_zero), rk)
}

///|
#warnings("-alert_experimental")
#inline
fn vp_finalize_hi(lo : V128, q1 : V128, lk : V128, want_hi : Bool) -> V128 {
  if !want_hi {
    return vp_zero
  }
  let c1 = vp_ld_tbl(@portable.tbls.fin, 1)
  let c2 = vp_ld_tbl(@portable.tbls.fin, 2)
  vp_pre_r1(vp_pre_r1(vp_pre_r1(lo, @simd.v128_xor(q1, c1)), lk), c2)
}

///|
#warnings("-alert_experimental")
#inline
fn vp_finalize4(
  l0 : V128,
  l1 : V128,
  l2 : V128,
  l3 : V128,
  lk : V128,
  want_hi : Bool,
) -> (V128, V128) {
  let q0a = vp_pre_fl(l0, lk)
  let q1 = @simd.i64x2_add(vp_pre_r1(l1, vp_zero), l3)
  let q1z = @simd.i8x16_shuffle(
    q1, q1, 0, 8, 1, 9, 2, 10, 3, 11, 4, 12, 5, 13, 6, 14, 7, 15,
  )
  let sa = vp_pre_r1(q0a, l2)
  let u = vp_pre_r1(sa, q1z)
  let lo = @simd.i64x2_add(vp_pre_r1(u, vp_zero), u)
  (lo, vp_finalize_hi(lo, q1z, lk, want_hi))
}

///|
#warnings("-alert_experimental")
#inline
fn vp_lane_key(
  lp : FixedArray[UInt32],
  idx : Int32,
  seed0 : Bool,
  sv : V128,
) -> V128 {
  let k = vp_ld_tbl(lp, idx)
  if seed0 {
    k
  } else {
    @simd.v128_xor(sv, k)
  }
}

///|
#warnings("-alert_experimental")
fn vp_compress_long(
  is_fixed : Bool,
  bsrc : Bytes,
  fsrc : FixedArray[Byte],
  off : Int32,
  len : Int32,
  seed : UInt64,
  want_hi : Bool,
) -> (@portable.Word4, @portable.Word4) {
  let seed0 = seed == 0UL
  let sv = if seed0 {
    vp_zero
  } else {
    vp_pre_r1(vp_pair64(seed, seed), vp_ld_tbl(@portable.tbls.fin, 6))
  }
  let lp = if seed0 { @portable.tbls.lane_sv0 } else { @portable.tbls.lane }
  let lk = @simd.i32x4_splat(len.reinterpret_as_uint())
  if len <= 512 {
    let acc : FixedArray[V128] = [
      vp_pre_r1(
        vp_lane_key(lp, 0, seed0, sv),
        vp_ld_blk(is_fixed, bsrc, fsrc, off),
      ),
      vp_pre_r1(
        vp_lane_key(lp, 1, seed0, sv),
        vp_ld_blk(is_fixed, bsrc, fsrc, off + 16),
      ),
      vp_pre_r1(
        vp_lane_key(lp, 2, seed0, sv),
        vp_ld_blk(is_fixed, bsrc, fsrc, off + 32),
      ),
      vp_pre_r1(
        vp_lane_key(lp, 3, seed0, sv),
        vp_ld_blk(is_fixed, bsrc, fsrc, off + 48),
      ),
    ]
    let end = off + len
    if len <= 192 {
      for i = 0; i < 4; i = i + 1 {
        acc[i] = vp_pre_r1(
          acc[i],
          vp_ld_blk(is_fixed, bsrc, fsrc, end - 128 + (i ^ 2) * 16),
        )
      }
      for i = 0; i < 4; i = i + 1 {
        acc[i] = vp_pre_r1(
          acc[i],
          vp_ld_blk(is_fixed, bsrc, fsrc, end - 64 + i * 16),
        )
      }
    } else {
      for i = 0; i < 4; i = i + 1 {
        acc[i] = vp_pre_r1(
          acc[i],
          vp_ld_blk(is_fixed, bsrc, fsrc, off + 64 + (i ^ 2) * 16),
        )
      }
      if len > 256 {
        for i = 0; i < 4; i = i + 1 {
          acc[i] = vp_pre_r1(
            acc[i],
            vp_ld_blk(is_fixed, bsrc, fsrc, off + 128 + i * 16),
          )
        }
        for i = 0; i < 4; i = i + 1 {
          acc[i] = vp_pre_r1(
            acc[i],
            vp_ld_blk(is_fixed, bsrc, fsrc, off + 192 + (i ^ 2) * 16),
          )
        }
        if len > 384 {
          for i = 0; i < 4; i = i + 1 {
            acc[i] = vp_pre_r1(
              acc[i],
              vp_ld_blk(is_fixed, bsrc, fsrc, off + 256 + i * 16),
            )
          }
          for i = 0; i < 4; i = i + 1 {
            acc[i] = vp_pre_r1(
              acc[i],
              vp_ld_blk(is_fixed, bsrc, fsrc, off + 320 + (i ^ 2) * 16),
            )
          }
        }
      }
      for i = 0; i < 4; i = i + 1 {
        acc[i] = vp_pre_r1(
          acc[i],
          vp_ld_blk(is_fixed, bsrc, fsrc, end - 128 + i * 16),
        )
      }
      for i = 0; i < 4; i = i + 1 {
        acc[i] = vp_pre_r1(
          acc[i],
          vp_ld_blk(is_fixed, bsrc, fsrc, end - 64 + (i ^ 2) * 16),
        )
      }
    }
    let (lo, hi) = vp_finalize4(acc[0], acc[1], acc[2], acc[3], lk, want_hi)
    return (vp_to_word(lo), vp_to_word(hi))
  }
  if len <= 2048 {
    let acc = FixedArray::makei(8, i => {
      vp_pre_r1(
        vp_lane_key(lp, i, seed0, sv),
        vp_ld_blk(is_fixed, bsrc, fsrc, off + i * 16),
      )
    })
    let mut p = off + 128
    let mut rem = ((len - 1) >> 7) - 1
    while rem >= 2 {
      for i = 0; i < 4; i = i + 1 {
        acc[i] = vp_pre_r1(
          acc[i],
          vp_ld_blk(is_fixed, bsrc, fsrc, p + 64 + i * 16),
        )
        acc[i + 4] = vp_pre_r1(
          acc[i + 4],
          vp_ld_blk(is_fixed, bsrc, fsrc, p + i * 16),
        )
      }
      let p2 = p + 128
      for i = 0; i < 4; i = i + 1 {
        acc[i] = vp_pre_r1(acc[i], vp_ld_blk(is_fixed, bsrc, fsrc, p2 + i * 16))
        acc[i + 4] = vp_pre_r1(
          acc[i + 4],
          vp_ld_blk(is_fixed, bsrc, fsrc, p2 + 64 + i * 16),
        )
      }
      p += 256
      rem -= 2
    }
    if rem == 1 {
      for i = 0; i < 4; i = i + 1 {
        acc[i] = vp_pre_r1(
          acc[i],
          vp_ld_blk(is_fixed, bsrc, fsrc, p + 64 + i * 16),
        )
        acc[i + 4] = vp_pre_r1(
          acc[i + 4],
          vp_ld_blk(is_fixed, bsrc, fsrc, p + i * 16),
        )
      }
    }
    let last = off + len - 128
    for i = 0; i < 8; i = i + 1 {
      acc[i] = vp_pre_r1(
        acc[i],
        vp_ld_blk(is_fixed, bsrc, fsrc, last + (i ^ 2) * 16),
      )
    }
    let (lo, hi) = vp_finalize4(
      vp_pre_enc(acc[0], acc[4]),
      vp_pre_enc(acc[1], acc[5]),
      vp_pre_enc(acc[2], acc[6]),
      vp_pre_enc(acc[3], acc[7]),
      lk,
      want_hi,
    )
    return (vp_to_word(lo), vp_to_word(hi))
  }
  let lo = FixedArray::makei(8, i => {
    vp_pre_r1(
      vp_lane_key(lp, i, seed0, sv),
      vp_ld_blk(is_fixed, bsrc, fsrc, off + i * 16),
    )
  })
  let hi = FixedArray::makei(8, i => {
    vp_pre_r1(
      vp_lane_key(lp, 8 + i, seed0, sv),
      vp_ld_blk(is_fixed, bsrc, fsrc, off + 128 + i * 16),
    )
  })
  let mut p = off + 256
  let mut rem = ((len - 1) >> 8) - 1
  while rem >= 2 {
    for i = 0; i < 4; i = i + 1 {
      hi[i + 4] = vp_pre_r1(
        hi[i + 4],
        vp_ld_blk(is_fixed, bsrc, fsrc, p + i * 16),
      )
      lo[i] = vp_pre_r1(
        lo[i],
        vp_ld_blk(is_fixed, bsrc, fsrc, p + (i + 4) * 16),
      )
      lo[i + 4] = vp_pre_r1(
        lo[i + 4],
        vp_ld_blk(is_fixed, bsrc, fsrc, p + (i + 8) * 16),
      )
      hi[i] = vp_pre_r1(
        hi[i],
        vp_ld_blk(is_fixed, bsrc, fsrc, p + (i + 12) * 16),
      )
    }
    let p2 = p + 256
    for i = 0; i < 4; i = i + 1 {
      lo[i] = vp_pre_r1(lo[i], vp_ld_blk(is_fixed, bsrc, fsrc, p2 + i * 16))
      lo[i + 4] = vp_pre_r1(
        lo[i + 4],
        vp_ld_blk(is_fixed, bsrc, fsrc, p2 + 64 + i * 16),
      )
      hi[i] = vp_pre_r1(
        hi[i],
        vp_ld_blk(is_fixed, bsrc, fsrc, p2 + 128 + i * 16),
      )
      hi[i + 4] = vp_pre_r1(
        hi[i + 4],
        vp_ld_blk(is_fixed, bsrc, fsrc, p2 + 192 + i * 16),
      )
    }
    p += 512
    rem -= 2
  }
  if rem == 1 {
    for i = 0; i < 4; i = i + 1 {
      hi[i + 4] = vp_pre_r1(
        hi[i + 4],
        vp_ld_blk(is_fixed, bsrc, fsrc, p + i * 16),
      )
      lo[i] = vp_pre_r1(
        lo[i],
        vp_ld_blk(is_fixed, bsrc, fsrc, p + (i + 4) * 16),
      )
      lo[i + 4] = vp_pre_r1(
        lo[i + 4],
        vp_ld_blk(is_fixed, bsrc, fsrc, p + (i + 8) * 16),
      )
      hi[i] = vp_pre_r1(
        hi[i],
        vp_ld_blk(is_fixed, bsrc, fsrc, p + (i + 12) * 16),
      )
    }
  }
  let last = off + len - 256
  for i = 0; i < 4; i = i + 1 {
    lo[i] = vp_pre_r1(
      lo[i],
      vp_ld_blk(is_fixed, bsrc, fsrc, last + 128 + i * 16),
    )
    lo[i + 4] = vp_pre_r1(
      lo[i + 4],
      vp_ld_blk(is_fixed, bsrc, fsrc, last + 192 + i * 16),
    )
    hi[i] = vp_pre_r1(hi[i], vp_ld_blk(is_fixed, bsrc, fsrc, last + i * 16))
    hi[i + 4] = vp_pre_r1(
      hi[i + 4],
      vp_ld_blk(is_fixed, bsrc, fsrc, last + 64 + i * 16),
    )
  }
  let m0 = vp_pre_enc(lo[0], hi[0])
  let m1 = vp_pre_enc(lo[1], hi[1])
  let m2 = vp_pre_enc(lo[2], hi[2])
  let m3 = vp_pre_enc(lo[3], hi[3])
  let m4 = vp_pre_enc(lo[4], hi[4])
  let m5 = vp_pre_enc(lo[5], hi[5])
  let m6 = vp_pre_enc(lo[6], hi[6])
  let m7 = vp_pre_enc(lo[7], hi[7])
  let (dlo, dhi) = vp_finalize4(
    vp_pre_enc(m0, m4),
    vp_pre_enc(m1, m5),
    vp_pre_enc(m2, m6),
    vp_pre_enc(m3, m7),
    lk,
    want_hi,
  )
  (vp_to_word(dlo), vp_to_word(dhi))
}

///|
#inline
fn vp_hash_core(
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
    vp_compress_long(is_fixed, bsrc, fsrc, off, len, seed, want_hi)
  }
}

///|
#inline
pub fn hash64_bytes_impl(
  data : Bytes,
  off : Int32,
  len : Int32,
  seed : UInt64,
) -> UInt64 {
  let (lo, _) = vp_hash_core(
    false, data, @portable.empty_fixed_dummy, off, len, seed, false,
  )
  @portable.w_to_u64(lo)
}

///|
#inline
pub fn hash64_fixed_impl(
  data : FixedArray[Byte],
  off : Int32,
  len : Int32,
  seed : UInt64,
) -> UInt64 {
  let (lo, _) = vp_hash_core(
    true, @portable.empty_bytes_dummy, data, off, len, seed, false,
  )
  @portable.w_to_u64(lo)
}

///|
#inline
pub fn hash128_bytes_impl(
  data : Bytes,
  off : Int32,
  len : Int32,
  seed : UInt64,
  out : FixedArray[Byte],
) -> Unit {
  let (lo, _) = vp_hash_core(
    false, data, @portable.empty_fixed_dummy, off, len, seed, false,
  )
  @portable.w_st_fixed(out, 0, lo)
}

///|
#inline
pub fn hash256_bytes_impl(
  data : Bytes,
  off : Int32,
  len : Int32,
  seed : UInt64,
  out : FixedArray[Byte],
) -> Unit {
  let (lo, hi) = vp_hash_core(
    false, data, @portable.empty_fixed_dummy, off, len, seed, true,
  )
  @portable.w_st_fixed(out, 0, lo)
  @portable.w_st_fixed(out, 16, hi)
}

///|
#inline
pub fn hash256_fixed_impl(
  data : FixedArray[Byte],
  off : Int32,
  len : Int32,
  seed : UInt64,
  out : FixedArray[Byte],
) -> Unit {
  let (lo, hi) = vp_hash_core(
    true, @portable.empty_bytes_dummy, data, off, len, seed, true,
  )
  @portable.w_st_fixed(out, 0, lo)
  @portable.w_st_fixed(out, 16, hi)
}

///|
#warnings("-alert_experimental")
pub fn ctr_blocks_impl(
  root : FixedArray[Byte],
  blk_start : UInt64,
  buf : FixedArray[Byte],
  off : Int32,
  len : Int32,
  do_xor : Bool,
) -> Unit {
  let r0 = @simd.v128_load(root, 0)
  let r1 = @simd.v128_load(root, 16)
  let ks = vp_ld_tbl(@portable.tbls.stream_key, 0)
  let sf = vp_ld_tbl(@portable.tbls.stream_fin, 0)
  let rk0 = @simd.v128_xor(r0, vp_pre_r1(r1, ks))
  let rk1 = @simd.v128_xor(r1, sf)
  let rk2 = @simd.v128_xor(r0, ks)
  let step1 = vp_pair64(1UL, @portable.M_CTR)
  let mut c0 = vp_pair64(blk_start, blk_start * @portable.M_CTR)
  let mut p = off
  let mut rem = len
  if do_xor {
    while rem >= 16 {
      let x0 = vp_pre_r1(c0, rk0)
      c0 = @simd.i64x2_add(c0, step1)
      let x1 = vp_pre_r1(x0, rk1)
      let x2 = vp_pre_fl(x1, rk2)
      let k = @simd.v128_xor(x2, rk0)
      @simd.v128_store(buf, p, @simd.v128_xor(@simd.v128_load(buf, p), k))
      p += 16
      rem -= 16
    }
  } else {
    while rem >= 16 {
      let x0 = vp_pre_r1(c0, rk0)
      c0 = @simd.i64x2_add(c0, step1)
      let x1 = vp_pre_r1(x0, rk1)
      let x2 = vp_pre_fl(x1, rk2)
      @simd.v128_store(buf, p, @simd.v128_xor(x2, rk0))
      p += 16
      rem -= 16
    }
  }
}

///|
#warnings("-alert_experimental")
pub fn ctr_fill_u64_fast_impl(
  root : FixedArray[Byte],
  blk : UInt64,
  dst : FixedArray[UInt64],
  off : Int32,
  count : Int32,
) -> Bool {
  let r0 = @simd.v128_load(root, 0)
  let r1 = @simd.v128_load(root, 16)
  let ks = vp_ld_tbl(@portable.tbls.stream_key, 0)
  let sf = vp_ld_tbl(@portable.tbls.stream_fin, 0)
  let rk0 = @simd.v128_xor(r0, vp_pre_r1(r1, ks))
  let rk1 = @simd.v128_xor(r1, sf)
  let rk2 = @simd.v128_xor(r0, ks)
  let step1 = vp_pair64(1UL, @portable.M_CTR)
  let mut c0 = vp_pair64(blk, blk * @portable.M_CTR)
  let mut p = off
  let mut rem = count
  while rem >= 2 {
    let x0 = vp_pre_r1(c0, rk0)
    c0 = @simd.i64x2_add(c0, step1)
    let x1 = vp_pre_r1(x0, rk1)
    let k = @simd.v128_xor(vp_pre_fl(x1, rk2), rk0)
    dst.unsafe_set(p, @simd.i64x2_extract_lane(k, 0))
    dst.unsafe_set(p + 1, @simd.i64x2_extract_lane(k, 1))
    p += 2
    rem -= 2
  }
  true
}
