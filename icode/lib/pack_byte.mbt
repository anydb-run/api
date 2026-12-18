///|
const SMALL : Int32 = 8

///|
const BYTE_RAW : Byte = b'\x00'

///|
const BYTE_CONST : Byte = b'\x01'

///|
const BYTE_BIT1 : Byte = b'\x02'

///|
const BYTE_BIT2 : Byte = b'\x03'

///|
const BYTE_BIT4 : Byte = b'\x04'

///|
const BYTE_PFOR : Byte = b'\x05'

///|
const ESC_NIB : Byte = b'\x0F'

///|
const PROBE : Int32 = 32

///|
const SAMPLE : Int32 = 1024

///|
const LO_U64 : UInt64 = 0x0101_0101_0101_0101UL

///|
const PACK1_MUL : UInt64 = 0x0102_0408_1020_4080UL

///|
fn spread1(v : UInt64) -> UInt64 {
  let mut x = (v | (v << 28)) & 0x0000_000F_0000_000FUL
  x = (x | (x << 14)) & 0x0003_0003_0003_0003UL
  (x | (x << 7)) & 0x0101_0101_0101_0101UL
}

///|
let lut1 : FixedArray[UInt64] = FixedArray::makei(256, i => {
  spread1(i.to_uint64())
})

///|
fn pack1_word(x : UInt64) -> Byte {
  ((x * PACK1_MUL) >> 56).to_byte()
}

///|
fn gather2(v : UInt64) -> UInt64 {
  let mut x = (v | (v >> 6)) & 0x000F_000F_000F_000FUL
  x = (x | (x >> 12)) & 0x0000_00FF_0000_00FFUL
  (x | (x >> 24)) & 0xFFFFUL
}

///|
fn spread2(v : UInt64) -> UInt64 {
  let mut x = (v | (v << 24)) & 0x0000_00FF_0000_00FFUL
  x = (x | (x << 12)) & 0x000F_000F_000F_000FUL
  (x | (x << 6)) & 0x0303_0303_0303_0303UL
}

///|
fn div_ceil(a : Int32, b : Int32) -> Int32 {
  if a == 0 {
    0
  } else {
    (a + b - 1) / b
  }
}

///|
fn pfor_quick_reject(data : FixedArray[Byte], off : Int32, len : Int32) -> Bool {
  let c = data.unsafe_get(off)
  let mut near = 0
  for i in 0..<len {
    let d = data.unsafe_get(off + i) - c + ESC_NIB
    if d < b'\x1E' {
      near += 1
    }
  }
  near * 2 < len
}

///|
fn is_raw_head(data : FixedArray[Byte], off : Int32) -> Bool {
  let (h_lo, h_hi) = @simd.simd_minmax(data, off, PROBE)
  h_hi - h_lo > ESC_NIB && pfor_quick_reject(data, off, PROBE)
}

///|
fn pfor_window(hist : FixedArray[Int32]) -> (Byte, Int32) {
  let mut sum = 0
  for i in 0..<15 {
    sum += hist.unsafe_get(i)
  }
  let mut best = sum
  let mut base = 0
  for b in 1..<256 {
    sum = sum + hist.unsafe_get((b + 14) & 255) - hist.unsafe_get(b - 1)
    if sum > best {
      best = sum
      base = b
    }
  }
  (base.to_byte(), best)
}

///|
fn pack_bit1(
  src : FixedArray[Byte],
  off : Int32,
  n : Int32,
  base : Byte,
  out : ByteBuf,
) -> Unit {
  out.push(BYTE_BIT1)
  out.push(base)
  let len = div_ceil(n, 8)
  let dst_off = out.len
  out.reserve(len)
  let dst = out.data
  let sub = base.to_uint64() * LO_U64
  let full = n / 8
  for c in 0..<full {
    let x = read_u64_le(src, off + c * 8) - sub
    dst.unsafe_set(dst_off + c, pack1_word(x))
  }
  let rem = n - full * 8
  if rem > 0 {
    let mut word = 0UL
    let base_u = base.to_uint64()
    for k in 0..<8 {
      let v = if k < rem {
        src.unsafe_get(off + full * 8 + k).to_uint64()
      } else {
        base_u
      }
      word = word | (v << (k * 8))
    }
    dst.unsafe_set(dst_off + full, pack1_word(word - sub))
  }
  out.len = dst_off + len
}

///|
fn pack_bit2(
  src : FixedArray[Byte],
  off : Int32,
  n : Int32,
  base : Byte,
  out : ByteBuf,
) -> Unit {
  out.push(BYTE_BIT2)
  out.push(base)
  let len = div_ceil(n, 4)
  let dst_off = out.len
  out.reserve(len)
  let dst = out.data
  let sub = base.to_uint64() * LO_U64
  let full = n / 8
  for c in 0..<full {
    let g = gather2(read_u64_le(src, off + c * 8) - sub)
    dst.unsafe_set(dst_off + c * 2, g.to_byte())
    dst.unsafe_set(dst_off + c * 2 + 1, (g >> 8).to_byte())
  }
  let rem = n - full * 8
  if rem > 0 {
    let mut word = 0UL
    let base_u = base.to_uint64()
    for k in 0..<8 {
      let v = if k < rem {
        src.unsafe_get(off + full * 8 + k).to_uint64()
      } else {
        base_u
      }
      word = word | (v << (k * 8))
    }
    let g = gather2(word - sub)
    let rem_bytes = div_ceil(rem, 4)
    for k in 0..<rem_bytes {
      dst.unsafe_set(dst_off + full * 2 + k, (g >> (k * 8)).to_byte())
    }
  }
  out.len = dst_off + len
}

///|
fn pack_bit4(
  src : FixedArray[Byte],
  off : Int32,
  n : Int32,
  base : Byte,
  out : ByteBuf,
) -> Unit {
  out.push(BYTE_BIT4)
  out.push(base)
  let len = div_ceil(n, 2)
  let dst_off = out.len
  out.reserve(len)
  let pair_n = n / 2
  @simd.simd_pack_nibble(src, off, base, out.data, dst_off, pair_n)
  if (n & 1) == 1 {
    out.data.unsafe_set(dst_off + pair_n, src.unsafe_get(off + n - 1) - base)
  }
  out.len = dst_off + len
}

///|
fn pack_pfor(
  src : FixedArray[Byte],
  off : Int32,
  n : Int32,
  out : ByteBuf,
  esc_buf : ByteBuf,
) -> Bool {
  let head_len = if n < PROBE { n } else { PROBE }
  if pfor_quick_reject(src, off, head_len) {
    return false
  }
  let m = if n < SAMPLE { n } else { SAMPLE }
  let hist = FixedArray::make(256, 0)
  for i in 0..<m {
    let idx = src.unsafe_get(off + i).to_int()
    hist.unsafe_set(idx, hist.unsafe_get(idx) + 1)
  }
  let (base, cov) = pfor_window(hist)
  if (m - cov) * 16 > m {
    return false
  }
  let mark = out.len
  let code_len = div_ceil(n, 2)
  out.push(BYTE_PFOR)
  out.push(base)
  let dst_off = out.len
  out.reserve(code_len)
  esc_buf.clear()
  esc_buf.reserve(n)
  let pair_n = n / 2
  esc_buf.len = @simd.simd_pack_pfor(
    src,
    off,
    base,
    out.data,
    dst_off,
    pair_n,
    esc_buf.data,
  )
  if (n & 1) == 1 {
    let orig = src.unsafe_get(off + n - 1)
    let mut d = orig - base
    if d >= ESC_NIB {
      esc_buf.push(orig)
      d = ESC_NIB
    }
    out.data.unsafe_set(dst_off + pair_n, d)
  }
  out.len = dst_off + code_len
  varint_put(out, esc_buf.len.to_uint64())
  out.push_fixed(esc_buf.data, 0, esc_buf.len)
  if out.len - mark > n {
    out.truncate(mark)
    return false
  }
  true
}

///|
fn pack_pfor_or_raw(
  src : FixedArray[Byte],
  off : Int32,
  n : Int32,
  out : ByteBuf,
  esc_buf : ByteBuf,
) -> Unit {
  if !pack_pfor(src, off, n, out, esc_buf) {
    out.push(BYTE_RAW)
    out.push_fixed(src, off, n)
  }
}

///|
fn pack_byte_with_range(
  src : FixedArray[Byte],
  off : Int32,
  n : Int32,
  lo : Byte,
  hi : Byte,
  out : ByteBuf,
  esc_buf : ByteBuf,
) -> Unit {
  if n < SMALL {
    out.push_fixed(src, off, n)
    return
  }
  let span = (hi - lo).to_int()
  if span == 0 {
    out.push(BYTE_CONST)
    out.push(lo)
  } else if span == 1 {
    pack_bit1(src, off, n, lo, out)
  } else if span <= 3 {
    pack_bit2(src, off, n, lo, out)
  } else if span <= 15 {
    pack_bit4(src, off, n, lo, out)
  } else {
    pack_pfor_or_raw(src, off, n, out, esc_buf)
  }
}

///|
fn pack_byte(
  src : FixedArray[Byte],
  off : Int32,
  n : Int32,
  out : ByteBuf,
  esc_buf : ByteBuf,
) -> Unit {
  if n < SMALL {
    out.push_fixed(src, off, n)
    return
  }
  if n >= 64 {
    let (h_lo, h_hi) = @simd.simd_minmax(src, off, PROBE)
    if h_hi - h_lo > ESC_NIB {
      pack_pfor_or_raw(src, off, n, out, esc_buf)
      return
    }
  }
  let (lo, hi) = @simd.simd_minmax(src, off, n)
  pack_byte_with_range(src, off, n, lo, hi, out, esc_buf)
}

///|
fn pack_bool(
  src : FixedArray[Byte],
  off : Int32,
  n : Int32,
  out : ByteBuf,
) -> Unit {
  if n < SMALL {
    out.push_fixed(src, off, n)
    return
  }
  let mark = out.len
  out.push(BYTE_BIT1)
  out.push(b'\x00')
  let len = div_ceil(n, 8)
  let dst_off = out.len
  out.reserve(len)
  let dst = out.data
  let full = n / 8
  let mut or_acc = 0UL
  let mut and_acc = LO_U64
  for c in 0..<full {
    let x = read_u64_le(src, off + c * 8)
    or_acc = or_acc | x
    and_acc = and_acc & x
    dst.unsafe_set(dst_off + c, pack1_word(x))
  }
  let rem = n - full * 8
  let mut or_tail = b'\x00'
  let mut and_tail = b'\x01'
  if rem > 0 {
    let mut word = 0UL
    for k in 0..<rem {
      let b = src.unsafe_get(off + full * 8 + k)
      or_tail = or_tail | b
      and_tail = and_tail & b
      word = word | (b.to_uint64() << (k * 8))
    }
    dst.unsafe_set(dst_off + full, pack1_word(word))
  }
  if or_acc == 0UL && or_tail == b'\x00' {
    out.truncate(mark)
    out.push(BYTE_CONST)
    out.push(b'\x00')
  } else if and_acc == LO_U64 && and_tail == b'\x01' {
    out.truncate(mark)
    out.push(BYTE_CONST)
    out.push(b'\x01')
  } else {
    out.len = dst_off + len
  }
}

///|
fn packed_read(inp : In, n : Int32, bit : Int32) -> Int32 raise IcodeError {
  let per_byte = 8 / bit
  let byte_len = div_ceil(n, per_byte)
  let off = inp.take(byte_len)
  let used = n % per_byte * bit
  if used != 0 && inp.data.unsafe_get(off + n / per_byte) >> used != b'\x00' {
    raise Packing
  }
  off
}

///|
fn delta_read(
  inp : In,
  n : Int32,
  bit : Int32,
) -> (Byte, Int32) raise IcodeError {
  let base = inp.byte()
  let off = packed_read(inp, n, bit)
  let per_byte = 8 / bit
  let byte_len = div_ceil(n, per_byte)
  let mask = ((1 << bit) - 1).to_byte()
  let room = b'\xFF' - base
  if room < mask {
    for idx in 0..<byte_len {
      let b = inp.data.unsafe_get(off + idx)
      let mut shift = 0
      while shift < 8 {
        if ((b >> shift) & mask) > room {
          raise Packing
        }
        shift += bit
      }
    }
  }
  (base, off)
}

///|
fn unbit1_packed(
  base : Byte,
  packed : FixedArray[Byte],
  poff : Int32,
  n : Int32,
  dst : FixedArray[Byte],
) -> Unit {
  let full = n / 8
  let add = base.to_uint64() * LO_U64
  for c in 0..<full {
    let x = lut1.unsafe_get(packed.unsafe_get(poff + c).to_int()) + add
    write_u64_le(dst, c * 8, x)
  }
  let rem = n - full * 8
  if rem > 0 {
    let x = lut1.unsafe_get(packed.unsafe_get(poff + full).to_int()) + add
    for k in 0..<rem {
      dst.unsafe_set(full * 8 + k, (x >> (k * 8)).to_byte())
    }
  }
}

///|
fn unbit2_packed(
  base : Byte,
  packed : FixedArray[Byte],
  poff : Int32,
  n : Int32,
  dst : FixedArray[Byte],
) -> Unit {
  let add = base.to_uint64() * LO_U64
  let full = n / 8
  for c in 0..<full {
    let w = read_u16_le(packed, poff + c * 2).to_uint64()
    write_u64_le(dst, c * 8, spread2(w) + add)
  }
  let rem = n - full * 8
  if rem > 0 {
    let tail_off = poff + full * 2
    let rem_bytes = div_ceil(rem, 4)
    let mut w = 0UL
    for k in 0..<rem_bytes {
      w = w | (packed.unsafe_get(tail_off + k).to_uint64() << (k * 8))
    }
    let x = spread2(w) + add
    for k in 0..<rem {
      dst.unsafe_set(full * 8 + k, (x >> (k * 8)).to_byte())
    }
  }
}

///|
fn pfor_read(
  inp : In,
  n : Int32,
) -> (Byte, Int32, Int32, Int32) raise IcodeError {
  let base = inp.byte()
  let code_off = packed_read(inp, n, 4)
  let pos_ref : Ref[Int32] = { val: inp.buf_pos, }
  let esc_n = varint_get(inp.data, pos_ref, inp.buf_end, Eof, Packing)
  inp.buf_pos = pos_ref.val
  if esc_n > n {
    raise Packing
  }
  let esc_off = inp.take(esc_n)
  for i in 0..<esc_n {
    if inp.data.unsafe_get(esc_off + i) - base < ESC_NIB {
      raise Packing
    }
  }
  (base, code_off, esc_off, esc_n)
}

///|
fn unpack_byte(
  inp : In,
  n : Int32,
  dst : ByteBuf,
) -> (ByteCol, Byte?) raise IcodeError {
  if n < SMALL {
    let off = inp.take(n)
    return ({ data: inp.data, off, src: Some(inp.raw), }, None)
  }
  let mode = inp.byte()
  if mode == BYTE_RAW {
    let off = inp.take(n)
    return ({ data: inp.data, off, src: Some(inp.raw), }, None)
  }
  dst.clear()
  dst.reserve(n + 8)
  let bound : Byte? = match mode {
    BYTE_CONST => {
      let v = inp.byte()
      for i in 0..<n {
        dst.data.unsafe_set(i, v)
      }
      Some(v)
    }
    BYTE_BIT1 => {
      let (base, poff) = delta_read(inp, n, 1)
      unbit1_packed(base, inp.data, poff, n, dst.data)
      let hi = if base == b'\xFF' { b'\xFF' } else { base + b'\x01' }
      Some(hi)
    }
    BYTE_BIT2 => {
      let (base, poff) = delta_read(inp, n, 2)
      unbit2_packed(base, inp.data, poff, n, dst.data)
      let hi = if base > b'\xFC' { b'\xFF' } else { base + b'\x03' }
      Some(hi)
    }
    BYTE_BIT4 => {
      let (base, poff) = delta_read(inp, n, 4)
      let pair_n = n / 2
      let mut max_nib = @simd.simd_unpack_nibble(
        inp.data,
        poff,
        base,
        dst.data,
        0,
        pair_n,
      )
      if (n & 1) == 1 {
        let l = inp.data.unsafe_get(poff + pair_n) & ESC_NIB
        if l > max_nib {
          max_nib = l
        }
        dst.data.unsafe_set(n - 1, base + l)
      }
      Some(base + max_nib)
    }
    BYTE_PFOR => {
      let (base, code_off, esc_off, esc_n) = pfor_read(inp, n)
      let used = @simd.simd_unpfor_nibble(
        inp.data,
        code_off,
        base,
        n,
        dst.data,
        0,
        inp.data,
        esc_off,
        esc_n,
      )
      if used != esc_n {
        raise Packing
      }
      None
    }
    _ => raise Packing
  }
  dst.len = n
  ({ data: dst.data, off: 0, src: None, }, bound)
}

///|
fn count_packed_bit(
  data : FixedArray[Byte],
  off : Int32,
  byte_len : Int32,
) -> Int32 {
  let mut ones = 0
  for i in 0..<byte_len {
    ones += data.unsafe_get(off + i).to_uint().popcnt()
  }
  ones
}

///|
fn unpack_bool_count(
  inp : In,
  n : Int32,
  dst : ByteBuf,
) -> (ByteCol, Int32) raise IcodeError {
  if n >= SMALL {
    match inp.peek_byte() {
      Some(BYTE_BIT1) =>
        if inp.buf_pos + 1 < inp.buf_end &&
          inp.data.unsafe_get(inp.buf_pos + 1) == b'\x00' {
          let _ = inp.byte()
          let _ = inp.byte()
          let poff = packed_read(inp, n, 1)
          dst.clear()
          dst.reserve(n + 8)
          unbit1_packed(b'\x00', inp.data, poff, n, dst.data)
          dst.len = n
          let byte_len = div_ceil(n, 8)
          return (
            { data: dst.data, off: 0, src: None, },
            count_packed_bit(inp.data, poff, byte_len),
          )
        }
      Some(BYTE_CONST) => {
        let _ = inp.byte()
        let v = inp.byte()
        if v > b'\x01' {
          raise BitPattern
        }
        dst.clear()
        dst.reserve(n)
        for i in 0..<n {
          dst.data.unsafe_set(i, v)
        }
        dst.len = n
        return (
          { data: dst.data, off: 0, src: None, },
          if v == b'\x01' {
            n
          } else {
            0
          },
        )
      }
      _ => ()
    }
  }
  let (col, bound) = unpack_byte(inp, n, dst)
  if n == 0 {
    return (col, 0)
  }
  let (sum, max_b) = @simd.simd_sum_and_max(col.data, col.off, n)
  let needs_check = match bound {
    Some(m) => m > b'\x01'
    None => true
  }
  if needs_check && max_b > b'\x01' {
    raise BitPattern
  }
  (col, sum.to_int())
}
