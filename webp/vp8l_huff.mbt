///|
let vp8l_cl_order : ReadOnlyArray[Int32] = [
  17, 18, 0, 1, 2, 3, 4, 5, 16, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15,
]

///|
const HUFF_SCRATCH_MAX : Int32 = 512

///|
let huff_rev8 : FixedArray[Int32] = {
  let t = FixedArray::make(256, 0)
  for i = 0; i < 256; i = i + 1 {
    let mut v = i
    let mut r = 0
    for _ in 0..<8 {
      r = (r << 1) | (v & 1)
      v = v >> 1
    }
    t.unsafe_set(i, r)
  }
  t
}

///|
#inline
fn vp8l_huff_decode(
  tbl : @core.HuffTable,
  br : @core.Vp8lBitReader,
) -> Int32 raise WebpError {
  if tbl.is_trivial {
    return tbl.trivial_sym
  }
  @core.vp8l_br_ensure(br, br.data, br.end, 15)
  let mut entry = tbl.table.unsafe_get((br.buf & 0x1FFUL).to_int())
  if entry < 0 {
    let s_bits = (entry >> 16) & 0xFF
    let base = entry & 0xFFFF
    let sub_idx = (br.buf >> @core.HUFF_ROOT_BITS).to_int() &
      ((1 << s_bits) - 1)
    entry = tbl.table.unsafe_get(base + sub_idx)
  }
  let len = entry >> 16
  if len == 0 {
    raise InvalidBitstream
  }
  if br.bits < len {
    raise TruncatedInput
  }
  br.buf = br.buf >> len
  br.bits -= len
  entry & 0xFFFF
}

///|
let huff_sort_gaps : FixedArray[Int32] = [121, 40, 13, 4, 1]

///|
/// Reusable scratch buffers for allocation-free VP8L Huffman tree encoding.
#unsafe_cycle_free
priv struct HuffEncScratch {
  syms : FixedArray[Int32]
  node_freq : FixedArray[Int64]
  left : FixedArray[Int32]
  right : FixedArray[Int32]
  depth : FixedArray[Int32]
  counts : FixedArray[Int32]
  next_code : FixedArray[Int32]
  active : FixedArray[Int32]
  rle_syms : FixedArray[Int32]
  rle_extra : FixedArray[Int32]
  rle_bits : FixedArray[Int32]
  cl_freqs : FixedArray[Int32]
  cl_lens : FixedArray[Int32]
  cl_codes : FixedArray[UInt32]
}

///|
fn HuffEncScratch::new() -> HuffEncScratch {
  let max_nodes = HUFF_SCRATCH_MAX * 2
  {
    syms: FixedArray::make(HUFF_SCRATCH_MAX, 0),
    node_freq: FixedArray::make(max_nodes, 0L),
    left: FixedArray::make(max_nodes, 0),
    right: FixedArray::make(max_nodes, 0),
    depth: FixedArray::make(max_nodes, 0),
    counts: FixedArray::make(16, 0),
    next_code: FixedArray::make(16, 0),
    active: FixedArray::make(HUFF_SCRATCH_MAX, 0),
    rle_syms: FixedArray::make(HUFF_SCRATCH_MAX, 0),
    rle_extra: FixedArray::make(HUFF_SCRATCH_MAX, 0),
    rle_bits: FixedArray::make(HUFF_SCRATCH_MAX, 0),
    cl_freqs: FixedArray::make(19, 0),
    cl_lens: FixedArray::make(19, 0),
    cl_codes: FixedArray::make(19, 0U),
  }
}

///|
#inline
fn huff_reverse_bits(val : Int32, bits : Int32) -> Int32 {
  let rev16 = (huff_rev8.unsafe_get(val & 0xFF) << 8) |
    huff_rev8.unsafe_get((val >> 8) & 0xFF)
  rev16 >> (16 - bits)
}

///|
fn vp8l_huff_build(
  lengths : FixedArray[Int32],
  alphabet_size : Int32,
) -> @core.HuffTable raise WebpError {
  let counts = FixedArray::make(16, 0)
  let mut max_len = 0
  let mut nz_count = 0
  let mut last_sym = 0
  for s in 0..<alphabet_size {
    let l = lengths.unsafe_get(s)
    if l < 0 || l > 15 {
      raise InvalidBitstream
    }
    if l > 0 {
      counts.unsafe_set(l, counts.unsafe_get(l) + 1)
      if l > max_len {
        max_len = l
      }
      nz_count += 1
      last_sym = s
    }
  }
  if nz_count == 0 {
    return { trivial_sym: 0, is_trivial: true, table: [], }
  }
  if nz_count == 1 {
    return { trivial_sym: last_sym, is_trivial: true, table: [], }
  }
  // Check Kraft sum for validity
  let mut kraft = 0
  for b in 1..<=max_len {
    kraft += counts.unsafe_get(b) << (max_len - b)
  }
  if kraft != 1 << max_len {
    raise InvalidBitstream
  }
  // Canonical code assignment in-place into `counts` (becomes `next_code`)
  let mut code = 0
  let mut prev_cnt = 0
  for bits in 1..<=15 {
    code = (code + prev_cnt) << 1
    prev_cnt = counts.unsafe_get(bits)
    counts.unsafe_set(bits, code)
  }
  if max_len <= @core.HUFF_ROOT_BITS {
    let table = FixedArray::make(@core.HUFF_ROOT_SIZE, 0)
    for s in 0..<alphabet_size {
      let l = lengths.unsafe_get(s)
      if l > 0 {
        let c = counts.unsafe_get(l)
        counts.unsafe_set(l, c + 1)
        let rev = huff_reverse_bits(c, l)
        let entry = (l << 16) | s
        let step = 1 << l
        let mut idx = rev
        while idx < @core.HUFF_ROOT_SIZE {
          table.unsafe_set(idx, entry)
          idx += step
        }
      }
    }
    return { trivial_sym: 0, is_trivial: false, table, }
  }
  let next_code = FixedArray::make(16, 0)
  for b in 1..<=15 {
    next_code.unsafe_set(b, counts.unsafe_get(b))
  }
  // Compute subtable sizes for root prefixes with codes > @core.HUFF_ROOT_BITS
  let sub_max = FixedArray::make(@core.HUFF_ROOT_SIZE, 0)
  for s in 0..<alphabet_size {
    let l = lengths.unsafe_get(s)
    if l > 0 {
      let c = counts.unsafe_get(l)
      counts.unsafe_set(l, c + 1)
      if l > @core.HUFF_ROOT_BITS {
        let pfx = huff_reverse_bits(c, l) & @core.HUFF_ROOT_MASK
        if l > sub_max.unsafe_get(pfx) {
          sub_max.unsafe_set(pfx, l)
        }
      }
    }
  }
  let mut total_size = @core.HUFF_ROOT_SIZE
  for pfx in 0..<@core.HUFF_ROOT_SIZE {
    let ml = sub_max.unsafe_get(pfx)
    if ml > @core.HUFF_ROOT_BITS {
      total_size += 1 << (ml - @core.HUFF_ROOT_BITS)
    }
  }
  let table = FixedArray::make(total_size, 0)
  let mut sub_off = @core.HUFF_ROOT_SIZE
  for pfx in 0..<@core.HUFF_ROOT_SIZE {
    let ml = sub_max.unsafe_get(pfx)
    if ml > @core.HUFF_ROOT_BITS {
      let s_bits = ml - @core.HUFF_ROOT_BITS
      let meta = (-1 << 31) | (s_bits << 16) | sub_off
      table.unsafe_set(pfx, meta)
      sub_off += 1 << s_bits
    }
  }
  // Populate entries
  for s in 0..<alphabet_size {
    let l = lengths.unsafe_get(s)
    if l == 0 {
      continue
    }
    let c = next_code.unsafe_get(l)
    next_code.unsafe_set(l, c + 1)
    let rev = huff_reverse_bits(c, l)
    let entry = (l << 16) | s
    if l <= @core.HUFF_ROOT_BITS {
      let step = 1 << l
      let mut idx = rev
      while idx < @core.HUFF_ROOT_SIZE {
        table.unsafe_set(idx, entry)
        idx += step
      }
    } else {
      let pfx = rev & @core.HUFF_ROOT_MASK
      let meta = table.unsafe_get(pfx)
      let s_bits = (meta >> 16) & 0xFF
      let base = meta & 0xFFFF
      let sub_len = l - @core.HUFF_ROOT_BITS
      let step = 1 << sub_len
      let limit = 1 << s_bits
      let mut idx = rev >> @core.HUFF_ROOT_BITS
      while idx < limit {
        table.unsafe_set(base + idx, entry)
        idx += step
      }
    }
  }
  { trivial_sym: 0, is_trivial: false, table, }
}

///|
fn vp8l_read_huff_table(
  br : @core.Vp8lBitReader,
  alphabet_size : Int32,
) -> @core.HuffTable raise WebpError {
  let simple = vp8l_br_read_bits(br, 1)
  if simple == 1 {
    let num_symbols = vp8l_br_read_bits(br, 1) + 1
    let first_is_8bits = vp8l_br_read_bits(br, 1)
    let sym0 = vp8l_br_read_bits(br, if first_is_8bits == 1 { 8 } else { 1 })
    if sym0 >= alphabet_size {
      raise InvalidBitstream
    }
    if num_symbols == 1 {
      return { trivial_sym: sym0, is_trivial: true, table: [], }
    }
    let sym1 = vp8l_br_read_bits(br, 8)
    if sym1 >= alphabet_size {
      raise InvalidBitstream
    }
    let e0 = (1 << 16) | sym0
    let e1 = (1 << 16) | sym1
    let table = FixedArray::makei(@core.HUFF_ROOT_SIZE, i => {
      if (i & 1) == 0 {
        e0
      } else {
        e1
      }
    })
    return { trivial_sym: 0, is_trivial: false, table, }
  }
  let num_cl = vp8l_br_read_bits(br, 4) + 4
  let cl_lens = FixedArray::make(19, 0)
  for i in 0..<num_cl {
    cl_lens.unsafe_set(vp8l_cl_order[i], vp8l_br_read_bits(br, 3))
  }
  let cl_table = vp8l_huff_build(cl_lens, 19)
  let max_symbol = if vp8l_br_read_bits(br, 1) == 1 {
    let nbits = 2 + 2 * vp8l_br_read_bits(br, 3)
    let ms = 2 + vp8l_br_read_bits(br, nbits)
    if ms > alphabet_size {
      raise InvalidBitstream
    }
    ms
  } else {
    alphabet_size
  }
  let code_lens = FixedArray::make(alphabet_size, 0)
  let mut sym = 0
  let mut prev_len = 8
  let mut rem_syms = max_symbol
  while sym < alphabet_size && rem_syms > 0 {
    let code = vp8l_huff_decode(cl_table, br)
    rem_syms -= 1
    if code < 16 {
      code_lens.unsafe_set(sym, code)
      sym += 1
      if code != 0 {
        prev_len = code
      }
    } else {
      let (repeat_val, repeat_cnt) = match code {
        16 => (prev_len, 3 + vp8l_br_read_bits(br, 2))
        17 => (0, 3 + vp8l_br_read_bits(br, 3))
        _ => (0, 11 + vp8l_br_read_bits(br, 7))
      }
      if sym + repeat_cnt > alphabet_size {
        raise InvalidBitstream
      }
      for _ in 0..<repeat_cnt {
        code_lens.unsafe_set(sym, repeat_val)
        sym += 1
      }
    }
  }
  vp8l_huff_build(code_lens, alphabet_size)
}

///|
fn huff_sort_syms(
  syms : FixedArray[Int32],
  n : Int32,
  freqs : FixedArray[Int32],
) -> Unit {
  for gi = 0; gi < 5; gi = gi + 1 {
    let gap = huff_sort_gaps.unsafe_get(gi)
    if gap >= n {
      continue
    }
    for i = gap; i < n; i = i + 1 {
      let s = syms.unsafe_get(i)
      let f = freqs.unsafe_get(s)
      let mut j = i
      while j >= gap {
        let prev = syms.unsafe_get(j - gap)
        let pf = freqs.unsafe_get(prev)
        if pf > f || (pf == f && prev > s) {
          syms.unsafe_set(j, prev)
          j -= gap
        } else {
          break
        }
      }
      syms.unsafe_set(j, s)
    }
  }
}

///|
/// Length-limited canonical Huffman code builder (`max_bits <= 15`) for VP8L encoding.
fn vp8l_build_code_lengths_into(
  scratch : HuffEncScratch,
  freqs : FixedArray[Int32],
  alphabet_size : Int32,
  max_bits : Int32,
  lens : FixedArray[Int32],
) -> Unit {
  for s = 0; s < alphabet_size; s = s + 1 {
    lens.unsafe_set(s, 0)
  }
  let syms = scratch.syms
  let mut n = 0
  for s in 0..<alphabet_size {
    if freqs.unsafe_get(s) > 0 {
      syms.unsafe_set(n, s)
      n += 1
    }
  }
  if n == 0 {
    return
  }
  if n == 1 {
    lens.unsafe_set(syms.unsafe_get(0), 1)
    return
  }
  // Sort active symbols by ascending frequency (deterministic tie-break by symbol)
  huff_sort_syms(syms, n, freqs)
  // Build Huffman tree via two-queue O(n) method
  let total_nodes = 2 * n - 1
  let node_freq = scratch.node_freq
  let left = scratch.left
  let right = scratch.right
  for i in 0..<n {
    node_freq.unsafe_set(i, freqs.unsafe_get(syms.unsafe_get(i)).to_int64())
  }
  let mut i_leaf = 0
  let mut i_int = n
  let mut next_int = n
  for _ in 0..<(n - 1) {
    let a = if i_leaf < n &&
      (
        i_int >= next_int ||
        node_freq.unsafe_get(i_leaf) <= node_freq.unsafe_get(i_int)
      ) {
      let x = i_leaf
      i_leaf += 1
      x
    } else {
      let x = i_int
      i_int += 1
      x
    }
    let b = if i_leaf < n &&
      (
        i_int >= next_int ||
        node_freq.unsafe_get(i_leaf) <= node_freq.unsafe_get(i_int)
      ) {
      let x = i_leaf
      i_leaf += 1
      x
    } else {
      let x = i_int
      i_int += 1
      x
    }
    node_freq.unsafe_set(
      next_int,
      node_freq.unsafe_get(a) + node_freq.unsafe_get(b),
    )
    left.unsafe_set(next_int, a)
    right.unsafe_set(next_int, b)
    next_int += 1
  }
  let depth = scratch.depth
  depth.unsafe_set(total_nodes - 1, 0)
  let mut k = total_nodes - 1
  while k >= n {
    let d = depth.unsafe_get(k) + 1
    let l = left.unsafe_get(k)
    let r = right.unsafe_get(k)
    depth.unsafe_set(l, d)
    depth.unsafe_set(r, d)
    k -= 1
  }
  // Clamp depths > max_bits and fix Kraft sum
  let bl_count = scratch.counts
  for b in 0..<=max_bits {
    bl_count.unsafe_set(b, 0)
  }
  for i in 0..<n {
    let mut d = depth.unsafe_get(i)
    if d > max_bits {
      d = max_bits
    }
    bl_count.unsafe_set(d, bl_count.unsafe_get(d) + 1)
  }
  let mut kraft = 0
  for b in 1..<=max_bits {
    kraft += bl_count.unsafe_get(b) << (max_bits - b)
  }
  let target_kraft = 1 << max_bits
  // Adjust overfull Kraft sum (from clamping deep leaves) by lengthening shorter codes
  while kraft > target_kraft {
    // Move one symbol from shortest length < max_bits to +1 length
    let mut b = max_bits - 1
    while b >= 1 && bl_count.unsafe_get(b) == 0 {
      b -= 1
    }
    if b < 1 {
      break
    }
    bl_count.unsafe_set(b, bl_count.unsafe_get(b) - 1)
    bl_count.unsafe_set(b + 1, bl_count.unsafe_get(b + 1) + 1)
    kraft -= 1 << (max_bits - b - 1)
  }
  while kraft < target_kraft {
    // Shorten a code at max_bits if underfull
    let mut b = max_bits
    while b >= 2 && bl_count.unsafe_get(b) == 0 {
      b -= 1
    }
    if b < 2 {
      break
    }
    let step = 1 << (max_bits - b)
    if kraft + step <= target_kraft {
      bl_count.unsafe_set(b, bl_count.unsafe_get(b) - 1)
      bl_count.unsafe_set(b - 1, bl_count.unsafe_get(b - 1) + 1)
      kraft += step
    } else {
      break
    }
  }
  // Assign sorted lengths: shortest lengths to highest-frequency symbols (end of syms)
  let mut si = n - 1
  for b in 1..<=max_bits {
    let cnt = bl_count.unsafe_get(b)
    for _ in 0..<cnt {
      lens.unsafe_set(syms.unsafe_get(si), b)
      si -= 1
    }
  }
}

///|
fn vp8l_assign_codes_into(
  scratch : HuffEncScratch,
  lens : FixedArray[Int32],
  alphabet_size : Int32,
  codes : FixedArray[UInt32],
) -> Unit {
  let counts = scratch.counts
  for b in 0..<16 {
    counts.unsafe_set(b, 0)
  }
  for s in 0..<alphabet_size {
    let l = lens.unsafe_get(s)
    if l > 0 {
      counts.unsafe_set(l, counts.unsafe_get(l) + 1)
    }
  }
  let next_code = scratch.next_code
  next_code.unsafe_set(0, 0)
  let mut code = 0
  for b in 1..<=15 {
    code = (code + counts.unsafe_get(b - 1)) << 1
    next_code.unsafe_set(b, code)
  }
  for s in 0..<alphabet_size {
    let l = lens.unsafe_get(s)
    if l > 0 {
      let c = next_code.unsafe_get(l)
      next_code.unsafe_set(l, c + 1)
      codes.unsafe_set(s, huff_reverse_bits(c, l).reinterpret_as_uint())
    } else {
      codes.unsafe_set(s, 0U)
    }
  }
}

///|
fn vp8l_write_huff_tree_scratch(
  scratch : HuffEncScratch,
  bw : Vp8lBitWriter,
  lens : FixedArray[Int32],
  alphabet_size : Int32,
) -> Unit {
  let active = scratch.active
  let mut active_len = 0
  for s in 0..<alphabet_size {
    if lens.unsafe_get(s) > 0 {
      active.unsafe_set(active_len, s)
      active_len += 1
    }
  }
  if active_len == 0 {
    // Simple 1-symbol tree with symbol 0
    bw.put_bits(1U, 1)
    bw.put_bits(0U, 1)
    bw.put_bits(0U, 1)
    bw.put_bits(0U, 1)
    return
  }
  if active_len <= 2 &&
    active.unsafe_get(0) < 256 &&
    (active_len == 1 || active.unsafe_get(1) < 256) {
    bw.put_bits(1U, 1) // simple
    bw.put_bits((active_len - 1).reinterpret_as_uint(), 1)
    let s0 = active.unsafe_get(0)
    let is_8 = if s0 > 1 { 1U } else { 0U }
    bw.put_bits(is_8, 1)
    bw.put_bits(s0.reinterpret_as_uint(), if s0 > 1 { 8 } else { 1 })
    if active_len == 2 {
      bw.put_bits(active.unsafe_get(1).reinterpret_as_uint(), 8)
    }
    return
  }
  // Normal complex Huffman code
  bw.put_bits(0U, 1)
  // RLE encode code lengths using symbols 0..18
  let rle_syms = scratch.rle_syms
  let rle_extra = scratch.rle_extra
  let rle_bits = scratch.rle_bits
  let mut rle_len = 0
  let cl_freqs = scratch.cl_freqs
  for i in 0..<19 {
    cl_freqs.unsafe_set(i, 0)
  }
  let mut i = 0
  let mut prev = 8
  while i < alphabet_size {
    let l = lens.unsafe_get(i)
    let mut run = 1
    while i + run < alphabet_size && lens.unsafe_get(i + run) == l {
      run += 1
    }
    let orig_run = run
    if l == 0 {
      let mut rem = run
      while rem >= 11 {
        let take = if rem > 138 { 138 } else { rem }
        rle_syms.unsafe_set(rle_len, 18)
        rle_extra.unsafe_set(rle_len, take - 11)
        rle_bits.unsafe_set(rle_len, 7)
        rle_len += 1
        cl_freqs.unsafe_set(18, cl_freqs.unsafe_get(18) + 1)
        rem -= take
      }
      while rem >= 3 {
        let take = if rem > 10 { 10 } else { rem }
        rle_syms.unsafe_set(rle_len, 17)
        rle_extra.unsafe_set(rle_len, take - 3)
        rle_bits.unsafe_set(rle_len, 3)
        rle_len += 1
        cl_freqs.unsafe_set(17, cl_freqs.unsafe_get(17) + 1)
        rem -= take
      }
      while rem > 0 {
        rle_syms.unsafe_set(rle_len, 0)
        rle_extra.unsafe_set(rle_len, 0)
        rle_bits.unsafe_set(rle_len, 0)
        rle_len += 1
        cl_freqs.unsafe_set(0, cl_freqs.unsafe_get(0) + 1)
        rem -= 1
      }
    } else {
      if l != prev {
        rle_syms.unsafe_set(rle_len, l)
        rle_extra.unsafe_set(rle_len, 0)
        rle_bits.unsafe_set(rle_len, 0)
        rle_len += 1
        cl_freqs.unsafe_set(l, cl_freqs.unsafe_get(l) + 1)
        prev = l
        run -= 1
      }
      let mut rem = run
      while rem >= 3 {
        let take = if rem > 6 { 6 } else { rem }
        rle_syms.unsafe_set(rle_len, 16)
        rle_extra.unsafe_set(rle_len, take - 3)
        rle_bits.unsafe_set(rle_len, 2)
        rle_len += 1
        cl_freqs.unsafe_set(16, cl_freqs.unsafe_get(16) + 1)
        rem -= take
      }
      while rem > 0 {
        rle_syms.unsafe_set(rle_len, l)
        rle_extra.unsafe_set(rle_len, 0)
        rle_bits.unsafe_set(rle_len, 0)
        rle_len += 1
        cl_freqs.unsafe_set(l, cl_freqs.unsafe_get(l) + 1)
        rem -= 1
      }
    }
    i += orig_run
  }
  let cl_lens = scratch.cl_lens
  let cl_codes = scratch.cl_codes
  vp8l_build_code_lengths_into(scratch, cl_freqs, 19, 7, cl_lens)
  vp8l_assign_codes_into(scratch, cl_lens, 19, cl_codes)
  let mut num_cl = 19
  while num_cl > 4 && cl_lens.unsafe_get(vp8l_cl_order[num_cl - 1]) == 0 {
    num_cl -= 1
  }
  bw.put_bits((num_cl - 4).reinterpret_as_uint(), 4)
  for k in 0..<num_cl {
    bw.put_bits(cl_lens.unsafe_get(vp8l_cl_order[k]).reinterpret_as_uint(), 3)
  }
  bw.put_bits(0U, 1) // use_max_symbol = 0
  let mut nz_cl = 0
  for s in 0..<19 {
    if cl_lens.unsafe_get(s) > 0 {
      nz_cl += 1
    }
  }
  for k in 0..<rle_len {
    let s = rle_syms.unsafe_get(k)
    if nz_cl > 1 {
      bw.put_bits(cl_codes.unsafe_get(s), cl_lens.unsafe_get(s))
    }
    let rb = rle_bits.unsafe_get(k)
    if rb > 0 {
      bw.put_bits(rle_extra.unsafe_get(k).reinterpret_as_uint(), rb)
    }
  }
}
