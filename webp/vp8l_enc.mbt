///|
// VP8L (WebP Lossless) & ALPH chunk encoder

///|
let vp8l_pred_extra : FixedArray[Int32] = [3, 4, 5, 6, 8, 9, 10, 13]

///|
#unsafe_cycle_free
priv struct Vp8lEncState {
  bw : Vp8lBitWriter
  mut argb : FixedArray[UInt32]
  mut residual : FixedArray[UInt32]
  head : FixedArray[Int32]
  mut head_base : Int32
  chain : FixedArray[Int32]
  mut tok_sym : FixedArray[Int32]
  mut tok_val : FixedArray[UInt32]
  mut tok_dist_sym : FixedArray[Int32]
  mut tok_dist_extra : FixedArray[Int32]
  pal_keys : FixedArray[UInt32]
  pal_vals : FixedArray[Int32]
  palette : FixedArray[UInt32]
  color_cache : FixedArray[UInt32]
  cache_valid : FixedArray[Byte]
  freq_g : FixedArray[Int32]
  freq_r : FixedArray[Int32]
  freq_b : FixedArray[Int32]
  freq_a : FixedArray[Int32]
  freq_d : FixedArray[Int32]
  len_g : FixedArray[Int32]
  len_r : FixedArray[Int32]
  len_b : FixedArray[Int32]
  len_a : FixedArray[Int32]
  len_d : FixedArray[Int32]
  code_g : FixedArray[UInt32]
  code_r : FixedArray[UInt32]
  code_b : FixedArray[UInt32]
  code_a : FixedArray[UInt32]
  code_d : FixedArray[UInt32]
  pred_costs : FixedArray[Int32]
  huff_scratch : HuffEncScratch
}

///|
fn Vp8lEncState::new() -> Vp8lEncState {
  {
    bw: Vp8lBitWriter::new(cap=16384),
    argb: FixedArray::make(0, 0U),
    residual: FixedArray::make(0, 0U),
    head: FixedArray::make(@core.VP8L_HASH_SIZE, 0),
    head_base: 1,
    chain: FixedArray::make(@core.VP8L_WINDOW_SIZE, -1),
    tok_sym: FixedArray::make(0, 0),
    tok_val: FixedArray::make(0, 0U),
    tok_dist_sym: FixedArray::make(0, 0),
    tok_dist_extra: FixedArray::make(0, 0),
    pal_keys: FixedArray::make(512, 0U),
    pal_vals: FixedArray::make(512, -1),
    palette: FixedArray::make(256, 0U),
    color_cache: FixedArray::make(128, 0U),
    cache_valid: FixedArray::make(128, b'\x00'),
    freq_g: FixedArray::make(408, 0),
    freq_r: FixedArray::make(256, 0),
    freq_b: FixedArray::make(256, 0),
    freq_a: FixedArray::make(256, 0),
    freq_d: FixedArray::make(40, 0),
    len_g: FixedArray::make(408, 0),
    len_r: FixedArray::make(256, 0),
    len_b: FixedArray::make(256, 0),
    len_a: FixedArray::make(256, 0),
    len_d: FixedArray::make(40, 0),
    code_g: FixedArray::make(408, 0U),
    code_r: FixedArray::make(256, 0U),
    code_b: FixedArray::make(256, 0U),
    code_a: FixedArray::make(256, 0U),
    code_d: FixedArray::make(40, 0U),
    pred_costs: FixedArray::make(6, 0),
    huff_scratch: HuffEncScratch::new(),
  }
}

///|
fn Vp8lEncState::ensure_argb_bufs(self : Vp8lEncState, n : Int32) -> Unit {
  if self.argb.length() < n {
    self.argb = FixedArray::make(n, 0U)
    self.tok_sym = FixedArray::make(n, 0)
    self.tok_val = FixedArray::make(n, 0U)
    self.tok_dist_sym = FixedArray::make(n, 0)
    self.tok_dist_extra = FixedArray::make(n, 0)
  }
}

///|
fn Vp8lEncState::ensure_residual_buf(self : Vp8lEncState, n : Int32) -> Unit {
  if self.residual.length() < n {
    self.residual = FixedArray::make(n, 0U)
  }
}

///|
fn vp8l_zero_trivial_len(
  lens : FixedArray[Int32],
  alphabet_size : Int32,
) -> Unit {
  let mut nz = 0
  let mut last = 0
  for s in 0..<alphabet_size {
    if lens.unsafe_get(s) > 0 {
      nz += 1
      if nz > 1 {
        return
      }
      last = s
    }
  }
  if nz == 1 {
    lens.unsafe_set(last, 0)
  }
}

///|
fn Vp8lEncState::encode_raw_pixels(
  self : Vp8lEncState,
  pixels : FixedArray[UInt32],
  count : Int32,
) -> Unit {
  let bw = self.bw
  let scratch = self.huff_scratch
  let freq_g = self.freq_g
  let freq_r = self.freq_r
  let freq_b = self.freq_b
  let freq_a = self.freq_a
  for i = 0; i < 280; i = i + 1 {
    freq_g.unsafe_set(i, 0)
  }
  freq_r.fill(0)
  freq_b.fill(0)
  freq_a.fill(0)
  for i = 0; i < count; i = i + 1 {
    let argb = pixels.unsafe_get(i)
    let a = (argb >> 24).reinterpret_as_int()
    let r = ((argb >> 16) & 0xffU).reinterpret_as_int()
    let g = ((argb >> 8) & 0xffU).reinterpret_as_int()
    let b = (argb & 0xffU).reinterpret_as_int()
    freq_g.unsafe_set(g, freq_g.unsafe_get(g) + 1)
    freq_r.unsafe_set(r, freq_r.unsafe_get(r) + 1)
    freq_b.unsafe_set(b, freq_b.unsafe_get(b) + 1)
    freq_a.unsafe_set(a, freq_a.unsafe_get(a) + 1)
  }
  let len_g = self.len_g
  let len_r = self.len_r
  let len_b = self.len_b
  let len_a = self.len_a
  let len_d = self.len_d
  len_d.fill(0)
  vp8l_build_code_lengths_into(scratch, freq_g, 280, 15, len_g)
  vp8l_build_code_lengths_into(scratch, freq_r, 256, 15, len_r)
  vp8l_build_code_lengths_into(scratch, freq_b, 256, 15, len_b)
  vp8l_build_code_lengths_into(scratch, freq_a, 256, 15, len_a)
  let code_g = self.code_g
  let code_r = self.code_r
  let code_b = self.code_b
  let code_a = self.code_a
  vp8l_assign_codes_into(scratch, len_g, 280, code_g)
  vp8l_assign_codes_into(scratch, len_r, 256, code_r)
  vp8l_assign_codes_into(scratch, len_b, 256, code_b)
  vp8l_assign_codes_into(scratch, len_a, 256, code_a)
  // Color cache = 0
  bw.put_bits(0U, 1)
  vp8l_write_huff_tree_scratch(scratch, bw, len_g, 280)
  vp8l_write_huff_tree_scratch(scratch, bw, len_r, 256)
  vp8l_write_huff_tree_scratch(scratch, bw, len_b, 256)
  vp8l_write_huff_tree_scratch(scratch, bw, len_a, 256)
  vp8l_write_huff_tree_scratch(scratch, bw, len_d, 40)
  vp8l_zero_trivial_len(len_g, 280)
  vp8l_zero_trivial_len(len_r, 256)
  vp8l_zero_trivial_len(len_b, 256)
  vp8l_zero_trivial_len(len_a, 256)
  for i = 0; i < count; i = i + 1 {
    let argb = pixels.unsafe_get(i)
    let a = (argb >> 24).reinterpret_as_int()
    let r = ((argb >> 16) & 0xffU).reinterpret_as_int()
    let g = ((argb >> 8) & 0xffU).reinterpret_as_int()
    let b = (argb & 0xffU).reinterpret_as_int()
    bw.put_bits(code_g.unsafe_get(g), len_g.unsafe_get(g))
    bw.put_bits(code_r.unsafe_get(r), len_r.unsafe_get(r))
    bw.put_bits(code_b.unsafe_get(b), len_b.unsafe_get(b))
    bw.put_bits(code_a.unsafe_get(a), len_a.unsafe_get(a))
  }
}

///|
fn Vp8lEncState::try_collect_palette(
  self : Vp8lEncState,
  pixels : FixedArray[UInt32],
  count : Int32,
) -> Int32 {
  let keys = self.pal_keys
  let vals = self.pal_vals
  let pal = self.palette
  vals.fill(-1)
  let mut num = 0
  for i = 0; i < count; i = i + 1 {
    let c = pixels.unsafe_get(i)
    let mut h = ((c * 0x9e3779b1U) >> 23).reinterpret_as_int() & 511
    while true {
      let idx = vals.unsafe_get(h)
      if idx == -1 {
        if num == 256 {
          return -1
        }
        keys.unsafe_set(h, c)
        vals.unsafe_set(h, num)
        pal.unsafe_set(num, c)
        num += 1
        break
      } else if keys.unsafe_get(h) == c {
        break
      }
      h = (h + 1) & 511
    }
  }
  num
}

///|
fn Vp8lEncState::lookup_palette(self : Vp8lEncState, c : UInt32) -> Int32 {
  let keys = self.pal_keys
  let vals = self.pal_vals
  let mut h = ((c * 0x9e3779b1U) >> 23).reinterpret_as_int() & 511
  while true {
    if keys.unsafe_get(h) == c {
      return vals.unsafe_get(h)
    }
    h = (h + 1) & 511
  }
  0
}

///|
fn Vp8lEncState::apply_subtract_green_fwd(
  self : Vp8lEncState,
  pixels : FixedArray[UInt32],
  count : Int32,
) -> Unit {
  @imp.vp8l_apply_subtract_green_fwd_span(pixels, count)
  ignore(self)
}

///|
fn Vp8lEncState::encode_predictor_transform(
  self : Vp8lEncState,
  src : FixedArray[UInt32],
  width : Int32,
  height : Int32,
  bits : Int32,
  effort : Int32,
) -> Bool {
  let bw = self.bw
  let txsize = @core.vp8l_sub_sample_size(width, bits)
  let tysize = @core.vp8l_sub_sample_size(height, bits)
  let tcount = txsize * tysize
  let modes = self.tok_val
  let tile_w = 1 << bits
  let mut raw_cost_total = 0L
  let mut best_cost_total = 0L
  for ty = 0; ty < tysize; ty = ty + 1 {
    let y0 = ty * tile_w
    let mut y1 = y0 + tile_w
    if y1 > height {
      y1 = height
    }
    let ys = if y0 == 0 { 1 } else { y0 }
    for tx = 0; tx < txsize; tx = tx + 1 {
      let x0 = tx * tile_w
      let mut x1 = x0 + tile_w
      if x1 > width {
        x1 = width
      }
      let xs = if x0 == 0 { 1 } else { x0 }
      if ys >= y1 || xs >= x1 {
        modes.unsafe_set(ty * txsize + tx, 0xff00_0100U)
        continue
      }
      let step = 1
      let costs = self.pred_costs
      @imp.vp8l_eval_pred_tile_costs(
        src, width, ys, y1, xs, x1, step, effort, costs,
      )
      let c0 = costs.unsafe_get(0)
      let c1 = costs.unsafe_get(1)
      let c2 = costs.unsafe_get(2)
      let c7 = costs.unsafe_get(3)
      let c11 = costs.unsafe_get(4)
      let c12 = costs.unsafe_get(5)
      raw_cost_total += c0.to_int64()
      let mut best_mode = 0
      let mut best_cost = c0
      if c1 < best_cost {
        best_cost = c1
        best_mode = 1
      }
      if c2 < best_cost {
        best_cost = c2
        best_mode = 2
      }
      if effort >= 2 && c7 < best_cost {
        best_cost = c7
        best_mode = 7
      }
      if c11 < best_cost {
        best_cost = c11
        best_mode = 11
      }
      if c12 < best_cost {
        best_cost = c12
        best_mode = 12
      }
      if effort >= 4 {
        for ci = 0; ci < 8; ci = ci + 1 {
          let mode = vp8l_pred_extra.unsafe_get(ci)
          let mut cost = 0
          for y = ys; y < y1; y = y + 1 {
            let row = y * width
            let prev = (y - 1) * width
            for x = xs; x < x1; x = x + 1 {
              let left = src.unsafe_get(row + x - 1)
              let top = src.unsafe_get(prev + x)
              let tl = src.unsafe_get(prev + x - 1)
              let tr = if x + 1 < width {
                src.unsafe_get(prev + x + 1)
              } else {
                src.unsafe_get(row)
              }
              let pred = @core.vp8l_predictor(mode, left, top, tl, tr)
              let res = @core.vp8l_sub_pixels(src.unsafe_get(row + x), pred)
              cost += @core.vp8l_abs_byte_cost(res)
            }
          }
          if cost < best_cost {
            best_cost = cost
            best_mode = mode
          }
        }
      }
      best_cost_total += best_cost.to_int64()
      modes.unsafe_set(
        ty * txsize + tx,
        0xff00_0000U | (best_mode.reinterpret_as_uint() << 8),
      )
    }
  }
  if raw_cost_total == 0L ||
    best_cost_total >= raw_cost_total - (raw_cost_total >> 4) ||
    raw_cost_total - best_cost_total <= tcount.to_int64() {
    return false
  }
  // Emit predictor transform header + mode image
  bw.put_bits(1U, 1)
  bw.put_bits(0U, 2) // TRANSFORM_PREDICTOR
  bw.put_bits((bits - 2).reinterpret_as_uint(), 3)
  self.encode_raw_pixels(modes, tcount)
  // Compute residuals into self.residual using mode-specialized inner loops
  @imp.vp8l_enc_apply_predictor(
    src,
    self.residual,
    width,
    height,
    bits,
    txsize,
    modes,
  )
  true
}

///|
fn Vp8lEncState::encode_lz77_stream(
  self : Vp8lEncState,
  pixels : FixedArray[UInt32],
  width : Int32,
  height : Int32,
  effort : Int32,
  use_cache : Bool,
) -> Unit {
  let total = width * height
  let bw = self.bw
  let scratch = self.huff_scratch
  let cache_bits = if use_cache { if total >= 4096 { 7 } else { 6 } } else { 0 }
  let cache_size = if use_cache { 1 << cache_bits } else { 0 }
  let green_alpha_size = 256 + 24 + cache_size
  let freq_g = self.freq_g
  let freq_r = self.freq_r
  let freq_b = self.freq_b
  let freq_a = self.freq_a
  let freq_d = self.freq_d
  for i = 0; i < green_alpha_size; i = i + 1 {
    freq_g.unsafe_set(i, 0)
  }
  freq_r.fill(0)
  freq_b.fill(0)
  freq_a.fill(0)
  freq_d.fill(0)
  let head = self.head
  let hbase = if effort > 0 && total > 4 {
    if self.head_base + total >= 0x3FFF_0000 {
      head.fill(0)
      self.head_base = total + 2
      1
    } else {
      let b = self.head_base
      self.head_base = b + total + 1
      b
    }
  } else {
    self.head_base
  }
  let tok_sym = self.tok_sym
  let tok_val = self.tok_val
  let tok_ds = self.tok_dist_sym
  let tok_de = self.tok_dist_extra
  let num_toks = @imp.vp8l_lz77_collect(
    pixels,
    width,
    height,
    effort,
    use_cache,
    cache_bits,
    self.head,
    hbase,
    self.chain,
    self.color_cache,
    self.cache_valid,
    tok_sym,
    tok_val,
    tok_ds,
    tok_de,
    freq_g,
    freq_r,
    freq_b,
    freq_a,
    freq_d,
  )
  // Build and write Huffman tables
  let len_g = self.len_g
  let len_r = self.len_r
  let len_b = self.len_b
  let len_a = self.len_a
  let len_d = self.len_d
  vp8l_build_code_lengths_into(scratch, freq_g, green_alpha_size, 15, len_g)
  vp8l_build_code_lengths_into(scratch, freq_r, 256, 15, len_r)
  vp8l_build_code_lengths_into(scratch, freq_b, 256, 15, len_b)
  vp8l_build_code_lengths_into(scratch, freq_a, 256, 15, len_a)
  vp8l_build_code_lengths_into(scratch, freq_d, 40, 15, len_d)
  let code_g = self.code_g
  let code_r = self.code_r
  let code_b = self.code_b
  let code_a = self.code_a
  let code_d = self.code_d
  vp8l_assign_codes_into(scratch, len_g, green_alpha_size, code_g)
  vp8l_assign_codes_into(scratch, len_r, 256, code_r)
  vp8l_assign_codes_into(scratch, len_b, 256, code_b)
  vp8l_assign_codes_into(scratch, len_a, 256, code_a)
  vp8l_assign_codes_into(scratch, len_d, 40, code_d)
  // Color cache header
  if use_cache {
    bw.put_bits(1U, 1)
    bw.put_bits(cache_bits.reinterpret_as_uint(), 4)
  } else {
    bw.put_bits(0U, 1)
  }
  // Huffman groups
  bw.put_bits(0U, 1) // no meta-huffman
  vp8l_write_huff_tree_scratch(scratch, bw, len_g, green_alpha_size)
  vp8l_write_huff_tree_scratch(scratch, bw, len_r, 256)
  vp8l_write_huff_tree_scratch(scratch, bw, len_b, 256)
  vp8l_write_huff_tree_scratch(scratch, bw, len_a, 256)
  vp8l_write_huff_tree_scratch(scratch, bw, len_d, 40)
  vp8l_zero_trivial_len(len_g, green_alpha_size)
  vp8l_zero_trivial_len(len_r, 256)
  vp8l_zero_trivial_len(len_b, 256)
  vp8l_zero_trivial_len(len_a, 256)
  vp8l_zero_trivial_len(len_d, 40)
  // Emit token stream with hoisted bit-writer state
  let bw_buf = bw.buf
  let cur_len = bw_buf.length()
  let mut total_bits = bw.used.to_int64()
  for i = 0; i < green_alpha_size; i = i + 1 {
    let fg = freq_g.unsafe_get(i).to_int64()
    if fg > 0L {
      total_bits += fg * len_g.unsafe_get(i).to_int64()
      if i >= 260 && i < 280 {
        total_bits += fg * ((i - 258) >> 1).to_int64()
      }
    }
  }
  for i = 0; i < 256; i = i + 1 {
    total_bits += freq_r.unsafe_get(i).to_int64() *
      len_r.unsafe_get(i).to_int64()
    total_bits += freq_b.unsafe_get(i).to_int64() *
      len_b.unsafe_get(i).to_int64()
    total_bits += freq_a.unsafe_get(i).to_int64() *
      len_a.unsafe_get(i).to_int64()
  }
  for i = 0; i < 40; i = i + 1 {
    let fd = freq_d.unsafe_get(i).to_int64()
    if fd > 0L {
      total_bits += fd * len_d.unsafe_get(i).to_int64()
      if i >= 4 {
        total_bits += fd * ((i - 2) >> 1).to_int64()
      }
    }
  }
  let need_bytes_64 = (total_bits + 31L) / 32L * 4L + 16L
  if need_bytes_64 > (0x7FFF_FFFF - cur_len).to_int64() {
    abort("VP8L token stream exceeds Int32 buffer capacity")
  }
  bw_buf.reserve(need_bytes_64.to_int())
  let st_i32 : FixedArray[Int32] = [cur_len, bw.used]
  let st_u64 : FixedArray[UInt64] = [bw.acc]
  @imp.vp8l_write_tokens(
    num_toks,
    tok_sym,
    tok_val,
    tok_ds,
    tok_de,
    len_g,
    code_g,
    len_r,
    code_r,
    len_b,
    code_b,
    len_a,
    code_a,
    len_d,
    code_d,
    bw_buf.raw_data(),
    st_i32,
    st_u64,
  )
  bw_buf.set_length(st_i32.unsafe_get(0))
  bw.acc = st_u64.unsafe_get(0)
  bw.used = st_i32.unsafe_get(1)
}

///|
fn vp8l_encode_image(
  state : Vp8lEncState,
  pixels : FixedArray[Byte],
  src_stride : Int32,
  is_rgba : Bool,
  width : Int32,
  height : Int32,
  effort : Int32,
) -> Unit {
  let total = width * height
  state.ensure_argb_bufs(total)
  state.ensure_residual_buf(total)
  let argb = state.argb
  let has_alpha = @imp.vp8l_rgb_to_argb(
    pixels, src_stride, is_rgba, width, height, argb,
  )
  let bw = state.bw
  bw.reset()
  // 5-byte VP8L header
  bw.buf.write_byte(b'\x2f')
  bw.put_bits((width - 1).reinterpret_as_uint(), 14)
  bw.put_bits((height - 1).reinterpret_as_uint(), 14)
  bw.put_bits(if has_alpha { 1U } else { 0U }, 1)
  bw.put_bits(0U, 3)
  let palette_size = if effort >= 1 {
    state.try_collect_palette(argb, total)
  } else {
    -1
  }
  if palette_size > 0 && (palette_size <= 16 || total >= palette_size * 4) {
    // Emit ColorIndexing transform
    bw.put_bits(1U, 1)
    bw.put_bits(3U, 2) // TRANSFORM_COLOR_INDEXING
    bw.put_bits((palette_size - 1).reinterpret_as_uint(), 8)
    let pal_delta = state.residual
    pal_delta.unsafe_set(0, state.palette.unsafe_get(0))
    for i = 1; i < palette_size; i = i + 1 {
      pal_delta.unsafe_set(
        i,
        @core.vp8l_sub_pixels(
          state.palette.unsafe_get(i),
          state.palette.unsafe_get(i - 1),
        ),
      )
    }
    state.encode_raw_pixels(pal_delta, palette_size)
    // End of transforms
    bw.put_bits(0U, 1)
    // Pack pixel indices
    let xbits = if palette_size <= 2 {
      3
    } else if palette_size <= 4 {
      2
    } else if palette_size <= 16 {
      1
    } else {
      0
    }
    let cur_width = @core.vp8l_sub_sample_size(width, xbits)
    let bits_per_pix = 8 >> xbits
    let packed = state.residual
    if xbits == 0 {
      for i = 0; i < total; i = i + 1 {
        let idx = state.lookup_palette(argb.unsafe_get(i)).reinterpret_as_uint()
        packed.unsafe_set(i, 0xff00_0000U | (idx << 8))
      }
    } else {
      let group = 1 << xbits
      for y = 0; y < height; y = y + 1 {
        let srow = y * width
        let drow = y * cur_width
        for px = 0; px < cur_width; px = px + 1 {
          let xbase = px * group
          let mut acc = 0U
          for k = 0; k < group; k = k + 1 {
            if xbase + k < width {
              let idx = state
                .lookup_palette(argb.unsafe_get(srow + xbase + k))
                .reinterpret_as_uint()
              acc = acc | (idx << (k * bits_per_pix))
            }
          }
          packed.unsafe_set(drow + px, 0xff00_0000U | (acc << 8))
        }
      }
    }
    state.encode_lz77_stream(packed, cur_width, height, effort, false)
  } else {
    // Truecolor path
    if total >= 64 {
      bw.put_bits(1U, 1)
      bw.put_bits(2U, 2) // TRANSFORM_SUBTRACT_GREEN
      state.apply_subtract_green_fwd(argb, total)
    }
    let mut lz_input = argb
    if effort >= 1 && width >= 16 && height >= 16 {
      let pred_bits = if effort == 1 { 5 } else { 4 }
      if state.encode_predictor_transform(
          argb, width, height, pred_bits, effort,
        ) {
        lz_input = state.residual
      }
    }
    // End of transforms
    bw.put_bits(0U, 1)
    state.encode_lz77_stream(lz_input, width, height, effort, total >= 16)
  }
  bw.finish()
}

///|
fn vp8l_encode_alpha_plane(
  state : Vp8lEncState,
  alpha : FixedArray[Byte],
  width : Int32,
  height : Int32,
  effort : Int32,
) -> @buf.ByteBuf {
  let total = width * height
  state.ensure_argb_bufs(total)
  let argb = state.argb
  // Apply Gradient filter (filter = 3)
  if width > 0 && height > 0 {
    argb.unsafe_set(0, 0xff00_0000U | (alpha.unsafe_get(0).to_uint() << 8))
    let mut prev_x = alpha.unsafe_get(0).to_int()
    for x = 1; x < width; x = x + 1 {
      let cur = alpha.unsafe_get(x).to_int()
      let res = ((cur - prev_x) & 0xff).reinterpret_as_uint()
      argb.unsafe_set(x, 0xff00_0000U | (res << 8))
      prev_x = cur
    }
    for y = 1; y < height; y = y + 1 {
      let row = y * width
      let prev = row - width
      let cur0 = alpha.unsafe_get(row).to_int()
      let top0 = alpha.unsafe_get(prev).to_int()
      let res0 = ((cur0 - top0) & 0xff).reinterpret_as_uint()
      argb.unsafe_set(row, 0xff00_0000U | (res0 << 8))
      let mut l = cur0
      let mut tl = top0
      for x = 1; x < width; x = x + 1 {
        let cur = alpha.unsafe_get(row + x).to_int()
        let t = alpha.unsafe_get(prev + x).to_int()
        let pred = @color.clamp_byte(l + t - tl).to_int()
        let res = ((cur - pred) & 0xff).reinterpret_as_uint()
        argb.unsafe_set(row + x, 0xff00_0000U | (res << 8))
        l = cur
        tl = t
      }
    }
  }
  let bw = state.bw
  bw.reset()
  // ALPH header byte: compression=1 (VP8L), filter=3 (Gradient) => 0x0d
  bw.buf.write_byte(b'\x0d')
  // Implicit-dim VP8L stream (no 5-byte header): no transforms, encode LZ77 directly
  bw.put_bits(0U, 1) // no transforms
  state.encode_lz77_stream(argb, width, height, effort, false)
  bw.finish()
  if bw.buf.length() < total + 1 {
    bw.buf
  } else {
    let raw = @buf.ByteBuf(capacity=total + 1)
    raw.write_byte(b'\x00') // compression=0, filter=0
    raw.write_fixedarray(alpha, 0, total)
    raw
  }
}
