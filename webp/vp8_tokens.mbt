///|
/// Compact 16-bit deferred bit-token buffer for 2-pass adaptive VP8 entropy coding.
#unsafe_cycle_free
priv struct TokenBuf {
  mut tokens : FixedArray[UInt16]
  mut len : Int32
  mut mb_starts : FixedArray[Int32]
  mut mb_count : Int32
  stats : FixedArray[Int32] // 1056 * 2: [idx*2] = 0s, [idx*2+1] = 1s
  probs : FixedArray[Int32] // 1056 dynamic + 256 fixed identity [1056..1312)
  prob_updated : FixedArray[Bool] // 1056
}

///|
fn TokenBuf::new() -> TokenBuf {
  let probs = FixedArray::make(1312, 0)
  for p in 0..<256 {
    probs.unsafe_set(1056 + p, p)
  }
  {
    tokens: FixedArray::make(8192, (0 : UInt16)),
    len: 0,
    mb_starts: FixedArray::make(512, 0),
    mb_count: 0,
    stats: FixedArray::make(1056 * 2, 0),
    probs,
    prob_updated: FixedArray::make(1056, false),
  }
}

///|
fn TokenBuf::reset(self : TokenBuf, mb_total : Int32) -> Unit {
  self.len = 0
  self.mb_count = 0
  if self.mb_starts.length() < mb_total + 1 {
    self.mb_starts = FixedArray::make(mb_total + 1, 0)
  }
  self.stats.fill(0, start=0, end=1056 * 2)
  self.prob_updated.fill(false, start=0, end=1056)
}

///|
#inline(never)
fn TokenBuf::grow_tokens(self : TokenBuf, need : Int32) -> Unit {
  let cur = self.tokens.length()
  let mut cap = if cur == 0 { 8192 } else { cur }
  while cap < need {
    cap = cap * 2
  }
  let next = FixedArray::make(cap, (0 : UInt16))
  if self.len > 0 {
    next.unsafe_blit(0, self.tokens, 0, self.len)
  }
  self.tokens = next
}

///|
#inline
fn TokenBuf::reserve(self : TokenBuf, add : Int32) -> Unit {
  let need = self.len + add
  if need > self.tokens.length() {
    self.grow_tokens(need)
  }
}

///|
#inline
fn TokenBuf::begin_mb(self : TokenBuf) -> Unit {
  let idx = self.mb_count
  self.mb_starts.unsafe_set(idx, self.len)
  self.mb_count = idx + 1
}

///|
#inline
fn TokenBuf::end_mbs(self : TokenBuf) -> Unit {
  self.mb_starts.unsafe_set(self.mb_count, self.len)
}

///|
#inline
fn tok_push_dyn(
  tokens : FixedArray[UInt16],
  stats : FixedArray[Int32],
  len : Int32,
  bit : Int32,
  prob_idx : Int32,
) -> Int32 {
  let tok = ((bit << 15) | prob_idx).to_uint16()
  tokens.unsafe_set(len, tok)
  let s_idx = prob_idx * 2 + bit
  stats.unsafe_set(s_idx, stats.unsafe_get(s_idx) + 1)
  len + 1
}

///|
#inline
fn tok_push_fixed(
  tokens : FixedArray[UInt16],
  len : Int32,
  bit : Int32,
  prob : Int32,
) -> Int32 {
  let tok = ((bit << 15) | (1056 + prob)).to_uint16()
  tokens.unsafe_set(len, tok)
  len + 1
}

///|
/// Records one block's coefficient tokens into `tokens[self.len..]` and updates `stats`.
/// Caller must ensure at least 320 tokens of capacity remain in `tokens`
/// (e.g. via `reserve(25 * 320)` once per macroblock).
fn TokenBuf::record_block(
  self : TokenBuf,
  tokens : FixedArray[UInt16],
  stats : FixedArray[Int32],
  q_coeffs : FixedArray[Int32],
  q_off : Int32,
  plane : Int32,
  first : Int32,
  init_ctx : Int32,
  nz : Int32,
) -> Int32 {
  let last = nz - 1
  if last < first {
    let base = (
        plane * 24 + coeff_bands.unsafe_get(first).to_int() * 3 + init_ctx
      ) *
      11
    self.len = tok_push_dyn(tokens, stats, self.len, 0, base)
    return 0
  }
  let mut len = self.len
  let mut ctx = init_ctx
  let mut skip_eob = false
  for n in first..<=last {
    let val = q_coeffs.unsafe_get(q_off + n)
    let base = (plane * 24 + coeff_bands.unsafe_get(n).to_int() * 3 + ctx) * 11
    if !skip_eob {
      len = tok_push_dyn(tokens, stats, len, 1, base)
    }
    if val == 0 {
      len = tok_push_dyn(tokens, stats, len, 0, base + 1)
      ctx = 0
      skip_eob = true
      continue
    }
    skip_eob = false
    len = tok_push_dyn(tokens, stats, len, 1, base + 1)
    let sign = if val < 0 { 1 } else { 0 }
    let v = if val < 0 { -val } else { val }
    if v == 1 {
      len = tok_push_dyn(tokens, stats, len, 0, base + 2)
      ctx = 1
    } else {
      len = tok_push_dyn(tokens, stats, len, 1, base + 2)
      if v <= 4 {
        len = tok_push_dyn(tokens, stats, len, 0, base + 3)
        if v == 2 {
          len = tok_push_dyn(tokens, stats, len, 0, base + 4)
        } else {
          len = tok_push_dyn(tokens, stats, len, 1, base + 4)
          len = tok_push_dyn(tokens, stats, len, v - 3, base + 5)
        }
      } else {
        len = tok_push_dyn(tokens, stats, len, 1, base + 3)
        if v <= 6 {
          len = tok_push_dyn(tokens, stats, len, 0, base + 6)
          len = tok_push_dyn(tokens, stats, len, 0, base + 7)
          len = tok_push_fixed(tokens, len, v - 5, 159)
        } else if v <= 10 {
          len = tok_push_dyn(tokens, stats, len, 0, base + 6)
          len = tok_push_dyn(tokens, stats, len, 1, base + 7)
          let r = v - 7
          len = tok_push_fixed(tokens, len, (r >> 1) & 1, 165)
          len = tok_push_fixed(tokens, len, r & 1, 145)
        } else {
          len = tok_push_dyn(tokens, stats, len, 1, base + 6)
          let cat = if v <= 18 {
            0
          } else if v <= 34 {
            1
          } else if v <= 66 {
            2
          } else {
            3
          }
          let b1 = (cat >> 1) & 1
          let b0 = cat & 1
          len = tok_push_dyn(tokens, stats, len, b1, base + 8)
          len = tok_push_dyn(tokens, stats, len, b0, base + 9 + b1)
          let extra = v - (3 + (8 << cat))
          let cat_probs = match cat {
            0 => @core.prob_dct_cat3
            1 => @core.prob_dct_cat4
            2 => @core.prob_dct_cat5
            _ => @core.prob_dct_cat6
          }
          let nbits = cat_probs.length()
          for idx in 0..<nbits {
            len = tok_push_fixed(
              tokens,
              len,
              (extra >> (nbits - 1 - idx)) & 1,
              cat_probs.unsafe_get(idx),
            )
          }
        }
      }
      ctx = 2
    }
    len = tok_push_fixed(tokens, len, sign, 128)
  }
  if last < 15 {
    let base = (
        plane * 24 + coeff_bands.unsafe_get(last + 1).to_int() * 3 + ctx
      ) *
      11
    len = tok_push_dyn(tokens, stats, len, 0, base)
  }
  self.len = len
  1
}

///|
fn TokenBuf::finalize_probs(self : TokenBuf) -> Unit {
  let stats = self.stats
  let probs = self.probs
  let updated = self.prob_updated
  for i in 0..<1056 {
    let def_p = default_coeff_probs.unsafe_get(i).to_int()
    let c0 = stats.unsafe_get(i * 2)
    let c1 = stats.unsafe_get(i * 2 + 1)
    let total = c0 + c1
    if total == 0 {
      probs.unsafe_set(i, def_p)
      updated.unsafe_set(i, false)
      continue
    }
    let opt_p = clamp_int(
      ((255L * c0.to_int64() + total.to_int64() / 2L) / total.to_int64()).to_int(),
      1,
      255,
    )
    if opt_p == def_p {
      probs.unsafe_set(i, def_p)
      updated.unsafe_set(i, false)
      continue
    }
    let upd_p = coeff_update_probs.unsafe_get(i).to_int()
    let c0_64 = c0.to_int64()
    let c1_64 = c1.to_int64()
    let old_cost = c0_64 * u16_table_get(vp8_entropy_cost, def_p).to_int64() +
      c1_64 * u16_table_get(vp8_entropy_cost, 256 - def_p).to_int64() +
      u16_table_get(vp8_entropy_cost, upd_p).to_int64()
    let new_cost = c0_64 * u16_table_get(vp8_entropy_cost, opt_p).to_int64() +
      c1_64 * u16_table_get(vp8_entropy_cost, 256 - opt_p).to_int64() +
      u16_table_get(vp8_entropy_cost, 256 - upd_p).to_int64() +
      (8L << 8)
    if new_cost < old_cost {
      probs.unsafe_set(i, opt_p)
      updated.unsafe_set(i, true)
    } else {
      probs.unsafe_set(i, def_p)
      updated.unsafe_set(i, false)
    }
  }
}

///|
fn TokenBuf::emit(
  self : TokenBuf,
  enc : BoolEncoder,
  mb_skip : FixedArray[Bool],
) -> Unit {
  let tokens = self.tokens
  let probs = self.probs
  let mb_starts = self.mb_starts
  let mb_n = self.mb_count
  let buf = enc.buf
  let mut out_len = buf.length()
  let mut out_data = buf.raw_data()
  let mut out_cap = out_data.length()
  let mut range = enc.range
  let mut value = enc.value
  let mut run = enc.run
  let mut nb_bits = enc.nb_bits
  for mb in 0..<mb_n {
    if mb_skip.unsafe_get(mb) {
      continue
    }
    let s = mb_starts.unsafe_get(mb)
    let e = mb_starts.unsafe_get(mb + 1)
    for k in s..<e {
      let tok = tokens.unsafe_get(k).to_int()
      let prob = probs.unsafe_get(tok & 0x7FFF)
      let split = (range * prob) >> 8
      if tok >= 0x8000 {
        value += (split + 1).to_uint64()
        range -= split + 1
      } else {
        range = split
      }
      if range < 127 {
        let r1 = range + 1
        let shift = r1.clz() - 24
        range = (r1 << shift) - 1
        value = value << shift
        nb_bits += shift
        if nb_bits > 0 {
          let sh = 8 + nb_bits
          let bits33 = value >> sh
          value -= bits33 << sh
          nb_bits -= 32
          let carry = bits33 >> 32
          let w = bits33.to_uint()
          let inv = w ^ 0xFFFF_FFFFU
          let has_ff = ((inv - 0x0101_0101U) & w & 0x8080_8080U) != 0U
          if carry == 0UL && !has_ff && run == 0 && out_len + 4 <= out_cap {
            out_data.unsafe_write_uint32_be(out_len, w)
            out_len += 4
          } else {
            buf.set_length(out_len)
            run = vp8_flush_bytes4(buf, bits33, w, run)
            out_len = buf.length()
            out_data = buf.raw_data()
            out_cap = out_data.length()
          }
        }
      }
    }
  }
  buf.set_length(out_len)
  enc.range = range
  enc.value = value
  enc.run = run
  enc.nb_bits = nb_bits
}

///|
#inline
fn vp8_put_cat_extra(
  enc : BoolEncoder,
  extra : Int32,
  cat_probs : ReadOnlyArray[Int32],
  nbits : Int32,
) -> Unit {
  for idx in 0..<nbits {
    enc.put_bit((extra >> (nbits - 1 - idx)) & 1, cat_probs.unsafe_get(idx))
  }
}

///|
#inline(never)
fn vp8_put_large_coeff(
  enc : BoolEncoder,
  probs : FixedArray[Int32],
  base : Int32,
  v : Int32,
) -> Unit {
  enc.put_bit_1(probs.unsafe_get(base + 3))
  if v <= 6 {
    enc.put_bit_0(probs.unsafe_get(base + 6))
    enc.put_bit_0(probs.unsafe_get(base + 7))
    enc.put_bit(v - 5, 159)
  } else if v <= 10 {
    enc.put_bit_0(probs.unsafe_get(base + 6))
    enc.put_bit_1(probs.unsafe_get(base + 7))
    let r = v - 7
    enc.put_bit((r >> 1) & 1, 165)
    enc.put_bit(r & 1, 145)
  } else {
    enc.put_bit_1(probs.unsafe_get(base + 6))
    let cat = if v <= 18 {
      0
    } else if v <= 34 {
      1
    } else if v <= 66 {
      2
    } else {
      3
    }
    let b1 = (cat >> 1) & 1
    let b0 = cat & 1
    enc.put_bit(b1, probs.unsafe_get(base + 8))
    enc.put_bit(b0, probs.unsafe_get(base + 9 + b1))
    let extra = v - (3 + (8 << cat))
    match cat {
      0 => vp8_put_cat_extra(enc, extra, @core.prob_dct_cat3, 3)
      1 => vp8_put_cat_extra(enc, extra, @core.prob_dct_cat4, 4)
      2 => vp8_put_cat_extra(enc, extra, @core.prob_dct_cat5, 5)
      _ => vp8_put_cat_extra(enc, extra, @core.prob_dct_cat6, 11)
    }
  }
}

///|
/// Encodes all 24 or 25 coefficient blocks of a non-skipped macroblock directly into `enc`
/// keeping `(range, value, nb_bits)` in scalar locals across the macroblock and preserving
/// per-tree-branch predictability (no packed token loop).
fn vp8_encode_mb_coeffs_direct(
  enc : BoolEncoder,
  pos_probs : FixedArray[Int32],
  chosen_ymode : Int32,
  y2_q : FixedArray[Int32],
  y2_nz : Int32,
  y_q_blocks : FixedArray[Int32],
  y1_nz : FixedArray[Int32],
  y_i4_q_blocks : FixedArray[Int32],
  y_i4_nz : FixedArray[Int32],
  uv_q_blocks : FixedArray[Int32],
  uv_nz : FixedArray[Int32],
  top_nz : FixedArray[Int32],
  left_nz : FixedArray[Int32],
  tnz_off : Int32,
) -> Unit {
  let mut range = enc.range
  let mut value = enc.value
  let mut nb_bits = enc.nb_bits
  let is_bpred = chosen_ymode == B_PRED
  let total_blks = if is_bpred { 24 } else { 25 }
  for blk in 0..<total_blks {
    let mut arr_kind = 0
    let mut q_off = 0
    let mut plane = 0
    let mut first = 0
    let mut nz = 0
    let mut ti = 0
    let mut li = 0
    if is_bpred {
      if blk < 16 {
        arr_kind = 2
        q_off = blk * 16
        plane = 3
        first = 0
        nz = y_i4_nz.unsafe_get(blk)
        ti = tnz_off + (blk & 3)
        li = blk >> 2
      } else {
        let i = blk - 16
        let ch = i >> 2
        arr_kind = 3
        q_off = i * 16
        plane = 2
        first = 0
        nz = uv_nz.unsafe_get(i)
        ti = tnz_off + 4 + ch * 2 + (i & 1)
        li = 4 + ch * 2 + ((i >> 1) & 1)
      }
    } else if blk == 0 {
      arr_kind = 0
      q_off = 0
      plane = 1
      first = 0
      nz = y2_nz
      ti = tnz_off + 8
      li = 8
    } else if blk <= 16 {
      let i = blk - 1
      arr_kind = 1
      q_off = i * 16
      plane = 0
      first = 1
      nz = y1_nz.unsafe_get(i)
      ti = tnz_off + (i & 3)
      li = i >> 2
    } else {
      let i = blk - 17
      let ch = i >> 2
      arr_kind = 3
      q_off = i * 16
      plane = 2
      first = 0
      nz = uv_nz.unsafe_get(i)
      ti = tnz_off + 4 + ch * 2 + (i & 1)
      li = 4 + ch * 2 + ((i >> 1) & 1)
    }
    let last = nz - 1
    let init_ctx = top_nz.unsafe_get(ti) + left_nz.unsafe_get(li)
    let plane_base = plane * 561
    if last < first {
      top_nz.unsafe_set(ti, 0)
      left_nz.unsafe_set(li, 0)
      let base = plane_base + (first * 3 + init_ctx) * 11
      range = (range * pos_probs.unsafe_get(base)) >> 8
      if range < 127 {
        let r1 = range + 1
        let shift = r1.clz() - 24
        range = (r1 << shift) - 1
        value = value << shift
        nb_bits += shift
        if nb_bits > 0 {
          enc.value = value
          enc.nb_bits = nb_bits
          enc.flush()
          value = enc.value
          nb_bits = enc.nb_bits
        }
      }
      continue
    }
    top_nz.unsafe_set(ti, 1)
    left_nz.unsafe_set(li, 1)
    let q_arr = match arr_kind {
      0 => y2_q
      1 => y_q_blocks
      2 => y_i4_q_blocks
      _ => uv_q_blocks
    }
    let mut ctx = init_ctx
    let mut n = first
    while n <= last {
      let mut base = plane_base + (n * 3 + ctx) * 11
      let split = (range * pos_probs.unsafe_get(base)) >> 8
      value += (split + 1).to_uint64()
      range -= split + 1
      if range < 127 {
        let r1 = range + 1
        let shift = r1.clz() - 24
        range = (r1 << shift) - 1
        value = value << shift
        nb_bits += shift
        if nb_bits > 0 {
          enc.value = value
          enc.nb_bits = nb_bits
          enc.flush()
          value = enc.value
          nb_bits = enc.nb_bits
        }
      }
      let mut val = q_arr.unsafe_get(q_off + n)
      if val == 0 {
        while true {
          range = (range * pos_probs.unsafe_get(base + 1)) >> 8
          if range < 127 {
            let r1 = range + 1
            let shift = r1.clz() - 24
            range = (r1 << shift) - 1
            value = value << shift
            nb_bits += shift
            if nb_bits > 0 {
              enc.value = value
              enc.nb_bits = nb_bits
              enc.flush()
              value = enc.value
              nb_bits = enc.nb_bits
            }
          }
          n += 1
          base = plane_base + n * 33
          val = q_arr.unsafe_get(q_off + n)
          if val != 0 {
            break
          }
        }
      }
      let sp1 = (range * pos_probs.unsafe_get(base + 1)) >> 8
      value += (sp1 + 1).to_uint64()
      range -= sp1 + 1
      if range < 127 {
        let r1 = range + 1
        let shift = r1.clz() - 24
        range = (r1 << shift) - 1
        value = value << shift
        nb_bits += shift
        if nb_bits > 0 {
          enc.value = value
          enc.nb_bits = nb_bits
          enc.flush()
          value = enc.value
          nb_bits = enc.nb_bits
        }
      }
      let sign = if val < 0 { 1 } else { 0 }
      let v = if val < 0 { -val } else { val }
      if v == 1 {
        range = (range * pos_probs.unsafe_get(base + 2)) >> 8
        if range < 127 {
          let r1 = range + 1
          let shift = r1.clz() - 24
          range = (r1 << shift) - 1
          value = value << shift
          nb_bits += shift
          if nb_bits > 0 {
            enc.value = value
            enc.nb_bits = nb_bits
            enc.flush()
            value = enc.value
            nb_bits = enc.nb_bits
          }
        }
        ctx = 1
      } else {
        let sp2 = (range * pos_probs.unsafe_get(base + 2)) >> 8
        value += (sp2 + 1).to_uint64()
        range -= sp2 + 1
        if range < 127 {
          let r1 = range + 1
          let shift = r1.clz() - 24
          range = (r1 << shift) - 1
          value = value << shift
          nb_bits += shift
          if nb_bits > 0 {
            enc.value = value
            enc.nb_bits = nb_bits
            enc.flush()
            value = enc.value
            nb_bits = enc.nb_bits
          }
        }
        if v <= 4 {
          range = (range * pos_probs.unsafe_get(base + 3)) >> 8
          if range < 127 {
            let r1 = range + 1
            let shift = r1.clz() - 24
            range = (r1 << shift) - 1
            value = value << shift
            nb_bits += shift
            if nb_bits > 0 {
              enc.value = value
              enc.nb_bits = nb_bits
              enc.flush()
              value = enc.value
              nb_bits = enc.nb_bits
            }
          }
          if v == 2 {
            range = (range * pos_probs.unsafe_get(base + 4)) >> 8
            if range < 127 {
              let r1 = range + 1
              let shift = r1.clz() - 24
              range = (r1 << shift) - 1
              value = value << shift
              nb_bits += shift
              if nb_bits > 0 {
                enc.value = value
                enc.nb_bits = nb_bits
                enc.flush()
                value = enc.value
                nb_bits = enc.nb_bits
              }
            }
          } else {
            let sp4 = (range * pos_probs.unsafe_get(base + 4)) >> 8
            value += (sp4 + 1).to_uint64()
            range -= sp4 + 1
            if range < 127 {
              let r1 = range + 1
              let shift = r1.clz() - 24
              range = (r1 << shift) - 1
              value = value << shift
              nb_bits += shift
              if nb_bits > 0 {
                enc.value = value
                enc.nb_bits = nb_bits
                enc.flush()
                value = enc.value
                nb_bits = enc.nb_bits
              }
            }
            let p5 = pos_probs.unsafe_get(base + 5)
            let sp5 = (range * p5) >> 8
            if v == 4 {
              value += (sp5 + 1).to_uint64()
              range -= sp5 + 1
            } else {
              range = sp5
            }
            if range < 127 {
              let r1 = range + 1
              let shift = r1.clz() - 24
              range = (r1 << shift) - 1
              value = value << shift
              nb_bits += shift
              if nb_bits > 0 {
                enc.value = value
                enc.nb_bits = nb_bits
                enc.flush()
                value = enc.value
                nb_bits = enc.nb_bits
              }
            }
          }
        } else {
          enc.range = range
          enc.value = value
          enc.nb_bits = nb_bits
          vp8_put_large_coeff(enc, pos_probs, base, v)
          range = enc.range
          value = enc.value
          nb_bits = enc.nb_bits
        }
        ctx = 2
      }
      let su = range >> 1
      if sign != 0 {
        value += (su + 1).to_uint64()
        range -= su + 1
      } else {
        range = su
      }
      if range < 127 {
        range = (range << 1) + 1
        value = value << 1
        nb_bits += 1
        if nb_bits > 0 {
          enc.value = value
          enc.nb_bits = nb_bits
          enc.flush()
          value = enc.value
          nb_bits = enc.nb_bits
        }
      }
      n += 1
    }
    if last < 15 {
      let base = plane_base + ((last + 1) * 3 + ctx) * 11
      range = (range * pos_probs.unsafe_get(base)) >> 8
      if range < 127 {
        let r1 = range + 1
        let shift = r1.clz() - 24
        range = (r1 << shift) - 1
        value = value << shift
        nb_bits += shift
        if nb_bits > 0 {
          enc.value = value
          enc.nb_bits = nb_bits
          enc.flush()
          value = enc.value
          nb_bits = enc.nb_bits
        }
      }
    }
  }
  enc.range = range
  enc.value = value
  enc.nb_bits = nb_bits
}
