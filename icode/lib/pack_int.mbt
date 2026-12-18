///|
const INT_RAW : Byte = b'\x00'

///|
const INT_CONST : Byte = b'\x01'

///|
const INT_PLANAR : Byte = b'\x02'

///|
#unsafe_cycle_free
priv struct IntScratch {
  plane_li : Array[ByteBuf]
}

///|
fn IntScratch::new() -> IntScratch {
  { plane_li: [], }
}

///|
fn IntScratch::ensure_planes(self : IntScratch, w : Int32) -> Unit {
  while self.plane_li.length() < w {
    self.plane_li.push(ByteBuf::new())
  }
}

///|
fn width_u32(v : UInt32) -> Int32 {
  if v == 0U {
    0
  } else {
    (31 - v.clz()) / 8 + 1
  }
}

///|
fn width_u64(v : UInt64) -> Int32 {
  if v == 0UL {
    0
  } else {
    (63 - v.clz()) / 8 + 1
  }
}

///|
fn width_u16(v : UInt16) -> Int32 {
  if v == (0 : UInt16) {
    0
  } else if v <= (0xFF : UInt16) {
    1
  } else {
    2
  }
}

///|
#inline
fn write_raw_u16(out : ByteBuf, v : FixedArray[UInt16], n : Int32) -> Unit {
  let off = out.len
  out.reserve(n * 2)
  let d = out.data
  for i in 0..<n {
    d.unsafe_write_uint16_le(off + i * 2, v.unsafe_get(i))
  }
  out.len = off + n * 2
}

///|
#inline
fn write_raw_u32(out : ByteBuf, v : FixedArray[UInt32], n : Int32) -> Unit {
  let off = out.len
  out.reserve(n * 4)
  let d = out.data
  for i in 0..<n {
    d.unsafe_write_uint32_le(off + i * 4, v.unsafe_get(i))
  }
  out.len = off + n * 4
}

///|
#inline
fn write_raw_u64(out : ByteBuf, v : FixedArray[UInt64], n : Int32) -> Unit {
  let off = out.len
  out.reserve(n * 8)
  let d = out.data
  for i in 0..<n {
    d.unsafe_write_uint64_le(off + i * 8, v.unsafe_get(i))
  }
  out.len = off + n * 8
}

///|
fn pack_u16_slice(
  v : FixedArray[UInt16],
  n : Int32,
  signed : Bool,
  out : ByteBuf,
  esc_buf : ByteBuf,
  plane_buf : ByteBuf,
) -> Unit {
  if n < SMALL {
    write_raw_u16(out, v, n)
    return
  }
  let flip : UInt16 = if signed { (0x8000 : UInt16) } else { (0 : UInt16) }
  if n >= 64 {
    let mut h_lo : UInt16 = (0xFFFF : UInt16)
    let mut h_hi : UInt16 = (0 : UInt16)
    for i in 0..<32 {
      let k = v.unsafe_get(i) ^ flip
      if k < h_lo {
        h_lo = k
      }
      if k > h_hi {
        h_hi = k
      }
    }
    let r = h_hi - h_lo
    if width_u16(r) == 2 && r >> 8 >= (16 : UInt16) {
      out.push(INT_RAW)
      write_raw_u16(out, v, n)
      return
    }
  }
  let mut lo : UInt16 = (0xFFFF : UInt16)
  let mut hi : UInt16 = (0 : UInt16)
  for i in 0..<n {
    let k = v.unsafe_get(i) ^ flip
    if k < lo {
      lo = k
    }
    if k > hi {
      hi = k
    }
  }
  let base = lo ^ flip
  let range = hi - lo
  let w = width_u16(range)
  if w == 0 {
    out.push(INT_CONST)
    out.push_u16_le(base)
    return
  }
  if w == 2 && range >> 8 >= (16 : UInt16) {
    out.push(INT_RAW)
    write_raw_u16(out, v, n)
    return
  }
  let has_base = base != (0 : UInt16)
  out.push(
    (INT_PLANAR.to_int() + 2 * (w - 1) + (if has_base { 1 } else { 0 })).to_byte(),
  )
  if has_base {
    out.push_u16_le(base)
  }
  let raw_n = if w == 2 && n >= 64 {
    let head = FixedArray::make(PROBE, b'\x00')
    for i in 0..<PROBE {
      head.unsafe_set(i, (v.unsafe_get(i) - base).to_byte())
    }
    if is_raw_head(head, 0) {
      1
    } else {
      0
    }
  } else {
    0
  }
  let pack_n = w - raw_n
  if raw_n != 0 {
    out.push(BYTE_RAW)
    let off = out.len
    out.reserve(n)
    for i in 0..<n {
      out.data.unsafe_set(off + i, (v.unsafe_get(i) - base).to_byte())
    }
    out.len = off + n
  }
  plane_buf.clear()
  plane_buf.reserve(pack_n * n)
  for i in 0..<n {
    let d = v.unsafe_get(i) - base
    if raw_n == 0 {
      plane_buf.data.unsafe_set(i, d.to_byte())
      if w == 2 {
        plane_buf.data.unsafe_set(n + i, (d >> 8).to_byte())
      }
    } else {
      plane_buf.data.unsafe_set(i, (d >> 8).to_byte())
    }
  }
  plane_buf.len = pack_n * n
  for p in 0..<pack_n {
    pack_byte(plane_buf.data, p * n, n, out, esc_buf)
  }
}

///|
fn unpack_u16_slice(
  inp : In,
  n : Int32,
  dst : FixedArray[UInt16],
  scratch : IntScratch,
) -> Unit raise IcodeError {
  if n < SMALL {
    let off = inp.take(n * 2)
    for i in 0..<n {
      dst.unsafe_set(i, read_u16_le(inp.data, off + i * 2))
    }
    return
  }
  let mode = inp.byte()
  if mode == INT_RAW {
    let off = inp.take(n * 2)
    for i in 0..<n {
      dst.unsafe_set(i, read_u16_le(inp.data, off + i * 2))
    }
  } else if mode == INT_CONST {
    let off = inp.take(2)
    let base = read_u16_le(inp.data, off)
    for i in 0..<n {
      dst.unsafe_set(i, base)
    }
  } else {
    let x = mode.to_int() - INT_PLANAR.to_int()
    if x < 0 {
      raise Packing
    }
    let w = x / 2 + 1
    if w > 2 {
      raise Packing
    }
    let base = if (x & 1) == 1 {
      let off = inp.take(2)
      read_u16_le(inp.data, off)
    } else {
      (0 : UInt16)
    }
    scratch.ensure_planes(w)
    let cols = FixedArray::make(w, ByteCol::empty())
    for k in 0..<w {
      let (col, _) = unpack_byte(inp, n, scratch.plane_li[k])
      cols.unsafe_set(k, col)
    }
    let c0 = cols.unsafe_get(0)
    let d0 = c0.data
    let o0 = c0.off
    if w == 1 {
      for i in 0..<n {
        dst.unsafe_set(i, d0.unsafe_get(o0 + i).to_uint16() + base)
      }
    } else {
      let c1 = cols.unsafe_get(1)
      let d1 = c1.data
      let o1 = c1.off
      for i in 0..<n {
        let val = d0.unsafe_get(o0 + i).to_uint16() |
          (d1.unsafe_get(o1 + i).to_uint16() << 8)
        dst.unsafe_set(i, val + base)
      }
    }
  }
}

///|
fn pack_u32_slice(
  v : FixedArray[UInt32],
  n : Int32,
  signed : Bool,
  out : ByteBuf,
  esc_buf : ByteBuf,
  plane_buf : ByteBuf,
) -> Unit {
  if n < SMALL {
    write_raw_u32(out, v, n)
    return
  }
  let flip = if signed { 0x8000_0000U } else { 0U }
  if n >= 64 {
    let mut h_lo = 0xFFFF_FFFFU
    let mut h_hi = 0U
    for i in 0..<32 {
      let k = v.unsafe_get(i) ^ flip
      if k < h_lo {
        h_lo = k
      }
      if k > h_hi {
        h_hi = k
      }
    }
    let r = h_hi - h_lo
    if width_u32(r) == 4 && r >> 24 >= 16U {
      out.push(INT_RAW)
      write_raw_u32(out, v, n)
      return
    }
  }
  let mut lo = 0xFFFF_FFFFU
  let mut hi = 0U
  for i in 0..<n {
    let k = v.unsafe_get(i) ^ flip
    if k < lo {
      lo = k
    }
    if k > hi {
      hi = k
    }
  }
  let base = lo ^ flip
  let range = hi - lo
  let w = width_u32(range)
  if w == 0 {
    out.push(INT_CONST)
    out.push_u32_le(base)
    return
  }
  if w == 4 && range >> 24 >= 16U {
    out.push(INT_RAW)
    write_raw_u32(out, v, n)
    return
  }
  let has_base = base != 0U
  out.push(
    (INT_PLANAR.to_int() + 2 * (w - 1) + (if has_base { 1 } else { 0 })).to_byte(),
  )
  if has_base {
    out.push_u32_le(base)
  }
  let mut raw_n = 0
  if w >= 2 && n >= 64 {
    let head = FixedArray::make((w - 1) * PROBE, b'\x00')
    for i in 0..<PROBE {
      let d = v.unsafe_get(i) - base
      for k in 0..<(w - 1) {
        head.unsafe_set(k * PROBE + i, (d >> (k * 8)).to_byte())
      }
    }
    while raw_n < w - 1 && is_raw_head(head, raw_n * PROBE) {
      raw_n += 1
    }
  }
  let pack_n = w - raw_n
  let raw_len = raw_n * (1 + n)
  let out_start = out.len
  if raw_n != 0 {
    out.reserve(raw_len)
  }
  plane_buf.clear()
  plane_buf.reserve(pack_n * n)
  let planes : Array[ByteBuf] = []
  let plane_offs = FixedArray::make(w, 0)
  for k in 0..<raw_n {
    let slot_off = out_start + k * (1 + n)
    out.data.unsafe_set(slot_off, BYTE_RAW)
    planes.push(out)
    plane_offs.unsafe_set(k, slot_off + 1)
  }
  for k in raw_n..<w {
    planes.push(plane_buf)
    plane_offs.unsafe_set(k, (k - raw_n) * n)
  }
  let d0 = planes.unsafe_get(0).data
  let o0 = plane_offs.unsafe_get(0)
  let d1 = if w >= 2 { planes.unsafe_get(1).data } else { d0 }
  let o1 = if w >= 2 { plane_offs.unsafe_get(1) } else { 0 }
  let d2 = if w >= 3 { planes.unsafe_get(2).data } else { d0 }
  let o2 = if w >= 3 { plane_offs.unsafe_get(2) } else { 0 }
  let d3 = if w >= 4 { planes.unsafe_get(3).data } else { d0 }
  let o3 = if w >= 4 { plane_offs.unsafe_get(3) } else { 0 }
  @simd.simd_split_u32_planes(v, n, base, w, d0, o0, d1, o1, d2, o2, d3, o3)
  if raw_n != 0 {
    out.len = out_start + raw_len
  }
  plane_buf.len = pack_n * n
  for p in 0..<pack_n {
    pack_byte(plane_buf.data, p * n, n, out, esc_buf)
  }
}

///|
fn unpack_u32_slice(
  inp : In,
  n : Int32,
  dst : FixedArray[UInt32],
  scratch : IntScratch,
) -> Unit raise IcodeError {
  if n < SMALL {
    let off = inp.take(n * 4)
    for i in 0..<n {
      dst.unsafe_set(i, read_u32_le(inp.data, off + i * 4))
    }
    return
  }
  let mode = inp.byte()
  if mode == INT_RAW {
    let off = inp.take(n * 4)
    for i in 0..<n {
      dst.unsafe_set(i, read_u32_le(inp.data, off + i * 4))
    }
  } else if mode == INT_CONST {
    let off = inp.take(4)
    let base = read_u32_le(inp.data, off)
    for i in 0..<n {
      dst.unsafe_set(i, base)
    }
  } else {
    let x = mode.to_int() - INT_PLANAR.to_int()
    if x < 0 {
      raise Packing
    }
    let w = x / 2 + 1
    if w > 4 {
      raise Packing
    }
    let base = if (x & 1) == 1 {
      let off = inp.take(4)
      read_u32_le(inp.data, off)
    } else {
      0U
    }
    scratch.ensure_planes(w)
    let cols = FixedArray::make(w, ByteCol::empty())
    for k in 0..<w {
      let (col, _) = unpack_byte(inp, n, scratch.plane_li[k])
      cols.unsafe_set(k, col)
    }
    let c0 = cols.unsafe_get(0)
    let c1 = if w >= 2 { cols.unsafe_get(1) } else { c0 }
    let c2 = if w >= 3 { cols.unsafe_get(2) } else { c0 }
    let c3 = if w >= 4 { cols.unsafe_get(3) } else { c0 }
    @simd.simd_merge_u32_add(
      w,
      n,
      base,
      c0.data,
      c0.off,
      c1.data,
      c1.off,
      c2.data,
      c2.off,
      c3.data,
      c3.off,
      dst,
    )
  }
}

///|
fn pack_u64_slice(
  v : FixedArray[UInt64],
  n : Int32,
  signed : Bool,
  out : ByteBuf,
  esc_buf : ByteBuf,
  plane_buf : ByteBuf,
) -> Unit {
  if n < SMALL {
    write_raw_u64(out, v, n)
    return
  }
  let flip = if signed { 0x8000_0000_0000_0000UL } else { 0UL }
  if n >= 64 {
    let mut h_lo = 0xFFFF_FFFF_FFFF_FFFFUL
    let mut h_hi = 0UL
    for i in 0..<32 {
      let k = v.unsafe_get(i) ^ flip
      if k < h_lo {
        h_lo = k
      }
      if k > h_hi {
        h_hi = k
      }
    }
    let r = h_hi - h_lo
    if width_u64(r) == 8 && r >> 56 >= 16UL {
      out.push(INT_RAW)
      write_raw_u64(out, v, n)
      return
    }
  }
  let mut lo = 0xFFFF_FFFF_FFFF_FFFFUL
  let mut hi = 0UL
  for i in 0..<n {
    let k = v.unsafe_get(i) ^ flip
    if k < lo {
      lo = k
    }
    if k > hi {
      hi = k
    }
  }
  let base = lo ^ flip
  let range = hi - lo
  let w = width_u64(range)
  if w == 0 {
    out.push(INT_CONST)
    out.push_u64_le(base)
    return
  }
  if w == 8 && range >> 56 >= 16UL {
    out.push(INT_RAW)
    write_raw_u64(out, v, n)
    return
  }
  let has_base = base != 0UL
  out.push(
    (INT_PLANAR.to_int() + 2 * (w - 1) + (if has_base { 1 } else { 0 })).to_byte(),
  )
  if has_base {
    out.push_u64_le(base)
  }
  let mut raw_n = 0
  if w >= 2 && n >= 64 {
    let head = FixedArray::make((w - 1) * PROBE, b'\x00')
    for i in 0..<PROBE {
      let d = v.unsafe_get(i) - base
      for k in 0..<(w - 1) {
        head.unsafe_set(k * PROBE + i, (d >> (k * 8)).to_byte())
      }
    }
    while raw_n < w - 1 && is_raw_head(head, raw_n * PROBE) {
      raw_n += 1
    }
  }
  let pack_n = w - raw_n
  let raw_len = raw_n * (1 + n)
  let out_start = out.len
  if raw_n != 0 {
    out.reserve(raw_len)
  }
  plane_buf.clear()
  plane_buf.reserve(pack_n * n)
  let out_d = out.data
  let pl_d = plane_buf.data
  for k in 0..<raw_n {
    out_d.unsafe_set(out_start + k * (1 + n), BYTE_RAW)
  }
  for i in 0..<n {
    let d = v.unsafe_get(i) - base
    for k in 0..<raw_n {
      out_d.unsafe_set(
        out_start + k * (1 + n) + 1 + i,
        (d >> (k * 8)).to_byte(),
      )
    }
    for k in raw_n..<w {
      pl_d.unsafe_set((k - raw_n) * n + i, (d >> (k * 8)).to_byte())
    }
  }
  if raw_n != 0 {
    out.len = out_start + raw_len
  }
  plane_buf.len = pack_n * n
  for p in 0..<pack_n {
    pack_byte(pl_d, p * n, n, out, esc_buf)
  }
}

///|
fn unpack_u64_slice(
  inp : In,
  n : Int32,
  dst : FixedArray[UInt64],
  scratch : IntScratch,
) -> Unit raise IcodeError {
  if n < SMALL {
    let off = inp.take(n * 8)
    for i in 0..<n {
      dst.unsafe_set(i, read_u64_le(inp.data, off + i * 8))
    }
    return
  }
  let mode = inp.byte()
  if mode == INT_RAW {
    let off = inp.take(n * 8)
    for i in 0..<n {
      dst.unsafe_set(i, read_u64_le(inp.data, off + i * 8))
    }
  } else if mode == INT_CONST {
    let off = inp.take(8)
    let base = read_u64_le(inp.data, off)
    for i in 0..<n {
      dst.unsafe_set(i, base)
    }
  } else {
    let x = mode.to_int() - INT_PLANAR.to_int()
    if x < 0 {
      raise Packing
    }
    let w = x / 2 + 1
    if w > 8 {
      raise Packing
    }
    let base = if (x & 1) == 1 {
      let off = inp.take(8)
      read_u64_le(inp.data, off)
    } else {
      0UL
    }
    scratch.ensure_planes(w)
    let cols = FixedArray::make(w, ByteCol::empty())
    for k in 0..<w {
      let (col, _) = unpack_byte(inp, n, scratch.plane_li[k])
      cols.unsafe_set(k, col)
    }
    let d_cols = FixedArray::makei(w, k => cols.unsafe_get(k).data)
    let o_cols = FixedArray::makei(w, k => cols.unsafe_get(k).off)
    if w == 1 {
      let d0 = d_cols.unsafe_get(0)
      let o0 = o_cols.unsafe_get(0)
      for i in 0..<n {
        dst.unsafe_set(i, d0.unsafe_get(o0 + i).to_uint64() + base)
      }
    } else if w == 2 {
      let d0 = d_cols.unsafe_get(0)
      let d1 = d_cols.unsafe_get(1)
      let o0 = o_cols.unsafe_get(0)
      let o1 = o_cols.unsafe_get(1)
      for i in 0..<n {
        let val = d0.unsafe_get(o0 + i).to_uint64() |
          (d1.unsafe_get(o1 + i).to_uint64() << 8)
        dst.unsafe_set(i, val + base)
      }
    } else if w == 3 {
      let d0 = d_cols.unsafe_get(0)
      let d1 = d_cols.unsafe_get(1)
      let d2 = d_cols.unsafe_get(2)
      let o0 = o_cols.unsafe_get(0)
      let o1 = o_cols.unsafe_get(1)
      let o2 = o_cols.unsafe_get(2)
      for i in 0..<n {
        let val = d0.unsafe_get(o0 + i).to_uint64() |
          (d1.unsafe_get(o1 + i).to_uint64() << 8) |
          (d2.unsafe_get(o2 + i).to_uint64() << 16)
        dst.unsafe_set(i, val + base)
      }
    } else if w == 4 {
      let d0 = d_cols.unsafe_get(0)
      let d1 = d_cols.unsafe_get(1)
      let d2 = d_cols.unsafe_get(2)
      let d3 = d_cols.unsafe_get(3)
      let o0 = o_cols.unsafe_get(0)
      let o1 = o_cols.unsafe_get(1)
      let o2 = o_cols.unsafe_get(2)
      let o3 = o_cols.unsafe_get(3)
      for i in 0..<n {
        let val = d0.unsafe_get(o0 + i).to_uint64() |
          (d1.unsafe_get(o1 + i).to_uint64() << 8) |
          (d2.unsafe_get(o2 + i).to_uint64() << 16) |
          (d3.unsafe_get(o3 + i).to_uint64() << 24)
        dst.unsafe_set(i, val + base)
      }
    } else {
      for i in 0..<n {
        let mut val = 0UL
        for k in 0..<w {
          val = val |
            (
              d_cols
              .unsafe_get(k)
              .unsafe_get(o_cols.unsafe_get(k) + i)
              .to_uint64() <<
              (k * 8)
            )
        }
        dst.unsafe_set(i, val + base)
      }
    }
  }
}
