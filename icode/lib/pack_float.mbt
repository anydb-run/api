///|
fn pack_f32_slice(
  src : FixedArray[UInt32],
  n : Int32,
  out : ByteBuf,
  esc_buf : ByteBuf,
  plane_buf : ByteBuf,
) -> Unit {
  if n < SMALL {
    write_raw_u32(out, src, n)
    return
  }
  let probe_n = if n < 16 { n } else { 16 }
  let mut sparse = true
  for i in 0..<probe_n {
    let r = rotl1_u32(src.unsafe_get(i))
    if (r & 0xFFFFU) != 0U {
      sparse = false
      break
    }
  }
  if sparse {
    plane_buf.clear()
    plane_buf.reserve(4 * n)
    @simd.simd_split_f32_planes(
      src,
      n,
      plane_buf.data,
      0,
      plane_buf.data,
      n,
      plane_buf.data,
      2 * n,
      plane_buf.data,
      3 * n,
    )
    plane_buf.len = 4 * n
    for p in 0..<4 {
      pack_byte(plane_buf.data, p * n, n, out, esc_buf)
    }
  } else {
    let start = out.len
    let raw_len = 3 * (1 + n)
    out.reserve(raw_len)
    out.data.unsafe_set(start, BYTE_RAW)
    out.data.unsafe_set(start + 1 + n, BYTE_RAW)
    out.data.unsafe_set(start + 2 * (1 + n), BYTE_RAW)
    plane_buf.clear()
    plane_buf.reserve(n)
    @simd.simd_split_f32_planes(
      src,
      n,
      out.data,
      start + 1,
      out.data,
      start + 2 + n,
      out.data,
      start + 3 + 2 * n,
      plane_buf.data,
      0,
    )
    out.len = start + raw_len
    plane_buf.len = n
    pack_byte(plane_buf.data, 0, n, out, esc_buf)
  }
}

///|
fn unpack_f32_slice(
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
  scratch.ensure_planes(4)
  let cols = FixedArray::make(4, ByteCol::empty())
  for k in 0..<4 {
    let (col, _) = unpack_byte(inp, n, scratch.plane_li[k])
    cols.unsafe_set(k, col)
  }
  let c0 = cols.unsafe_get(0)
  let c1 = cols.unsafe_get(1)
  let c2 = cols.unsafe_get(2)
  let c3 = cols.unsafe_get(3)
  @simd.simd_merge_f32_rotr1(
    n,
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

///|
fn pack_f64_slice(
  src : FixedArray[UInt64],
  n : Int32,
  out : ByteBuf,
  esc_buf : ByteBuf,
  plane_buf : ByteBuf,
) -> Unit {
  if n < SMALL {
    write_raw_u64(out, src, n)
    return
  }
  let mut sparse = n < 64
  if !sparse {
    sparse = true
    for i in 0..<16 {
      let r = rotl1_u64(src.unsafe_get(i))
      if (r & 0xFF_FFFFUL) != 0UL {
        sparse = false
        break
      }
    }
  }
  let raw_n = if sparse {
    0
  } else {
    let head6 = FixedArray::make(PROBE, b'\x00')
    for i in 0..<PROBE {
      head6.unsafe_set(i, (rotl1_u64(src.unsafe_get(i)) >> 48).to_byte())
    }
    if is_raw_head(head6, 0) {
      7
    } else {
      6
    }
  }
  let pack_n = 8 - raw_n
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
    let r = rotl1_u64(src.unsafe_get(i))
    for k in 0..<raw_n {
      out_d.unsafe_set(
        out_start + k * (1 + n) + 1 + i,
        (r >> (k * 8)).to_byte(),
      )
    }
    for k in raw_n..<8 {
      pl_d.unsafe_set((k - raw_n) * n + i, (r >> (k * 8)).to_byte())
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
fn unpack_f64_slice(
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
  scratch.ensure_planes(8)
  let cols = FixedArray::make(8, ByteCol::empty())
  for k in 0..<8 {
    let (col, _) = unpack_byte(inp, n, scratch.plane_li[k])
    cols.unsafe_set(k, col)
  }
  let c0 = cols.unsafe_get(0)
  let c1 = cols.unsafe_get(1)
  let c2 = cols.unsafe_get(2)
  let c3 = cols.unsafe_get(3)
  let c4 = cols.unsafe_get(4)
  let c5 = cols.unsafe_get(5)
  let c6 = cols.unsafe_get(6)
  let c7 = cols.unsafe_get(7)
  let d0 = c0.data
  let d1 = c1.data
  let d2 = c2.data
  let d3 = c3.data
  let d4 = c4.data
  let d5 = c5.data
  let d6 = c6.data
  let d7 = c7.data
  let o0 = c0.off
  let o1 = c1.off
  let o2 = c2.off
  let o3 = c3.off
  let o4 = c4.off
  let o5 = c5.off
  let o6 = c6.off
  let o7 = c7.off
  for i in 0..<n {
    let w = d0.unsafe_get(o0 + i).to_uint64() |
      (d1.unsafe_get(o1 + i).to_uint64() << 8) |
      (d2.unsafe_get(o2 + i).to_uint64() << 16) |
      (d3.unsafe_get(o3 + i).to_uint64() << 24) |
      (d4.unsafe_get(o4 + i).to_uint64() << 32) |
      (d5.unsafe_get(o5 + i).to_uint64() << 40) |
      (d6.unsafe_get(o6 + i).to_uint64() << 48) |
      (d7.unsafe_get(o7 + i).to_uint64() << 56)
    dst.unsafe_set(i, rotr1_u64(w))
  }
}
