///|
// VP8L (WebP Lossless) & ALPH chunk decoder
// Spec: Google WebP Lossless Bitstream Specification

///|
const TRANSFORM_PREDICTOR : Int32 = 0

///|
const TRANSFORM_CROSS_COLOR : Int32 = 1

///|
const TRANSFORM_SUBTRACT_GREEN : Int32 = 2

///|
const TRANSFORM_COLOR_INDEXING : Int32 = 3

///|
priv struct Vp8lTransform {
  kind : Int32
  bits : Int32
  xsize : Int32
  data : FixedArray[UInt32]
}

///|
#unsafe_cycle_free
priv struct Vp8lDecState {
  mut pixels : FixedArray[UInt32]
  mut out_buf : FixedArray[Byte]
}

///|
fn Vp8lDecState::new() -> Vp8lDecState {
  { pixels: FixedArray::make(0, 0U), out_buf: FixedArray::make(0, b'\x00'), }
}

///|
fn vp8l_apply_subtract_green(
  pixels : FixedArray[UInt32],
  count : Int32,
) -> Unit {
  @imp.vp8l_apply_subtract_green_span(pixels, count)
}

///|
fn vp8l_apply_color_indexing(
  pixels : FixedArray[UInt32],
  orig_width : Int32,
  packed_width : Int32,
  height : Int32,
  t : Vp8lTransform,
) -> Unit {
  let xbits = t.bits
  let palette = t.data
  let psize = palette.length()
  if xbits == 0 {
    let total = orig_width * height
    for i = 0; i < total; i = i + 1 {
      let idx = ((pixels.unsafe_get(i) >> 8) & 0xffU).reinterpret_as_int()
      let val = if idx < psize { palette.unsafe_get(idx) } else { 0U }
      pixels.unsafe_set(i, val)
    }
    return
  }
  let bits_per_pix = 8 >> xbits
  let mask = (1 << bits_per_pix) - 1
  // Unpack from bottom-right backwards in-place
  for y = height - 1; y >= 0; y = y - 1 {
    let src_row = y * packed_width
    let dst_row = y * orig_width
    for x = orig_width - 1; x >= 0; x = x - 1 {
      let packed = (pixels.unsafe_get(src_row + (x >> xbits)) >> 8) & 0xffU
      let shift = (x & ((1 << xbits) - 1)) * bits_per_pix
      let idx = ((packed >> shift) & mask.reinterpret_as_uint()).reinterpret_as_int()
      let val = if idx < psize { palette.unsafe_get(idx) } else { 0U }
      pixels.unsafe_set(dst_row + x, val)
    }
  }
}

///|
fn vp8l_decode_image_data(
  br : @core.Vp8lBitReader,
  width : Int32,
  height : Int32,
  is_top_level : Bool,
  reuse~ : FixedArray[UInt32] = [],
) -> FixedArray[UInt32] raise WebpError {
  let mut cur_width = width
  let transforms : Array[Vp8lTransform] = []
  let mut used_transforms = 0
  if is_top_level {
    while vp8l_br_read_bits(br, 1) == 1 {
      let kind = vp8l_br_read_bits(br, 2)
      let bit = 1 << kind
      if (used_transforms & bit) != 0 {
        raise InvalidBitstream
      }
      used_transforms = used_transforms | bit
      match kind {
        TRANSFORM_PREDICTOR | TRANSFORM_CROSS_COLOR => {
          let bits = vp8l_br_read_bits(br, 3) + 2
          let txsize = @core.vp8l_sub_sample_size(cur_width, bits)
          let tysize = @core.vp8l_sub_sample_size(height, bits)
          let tdata = vp8l_decode_image_data(br, txsize, tysize, false)
          transforms.push({ kind, bits, xsize: txsize, data: tdata, })
        }
        TRANSFORM_SUBTRACT_GREEN =>
          transforms.push({
            kind,
            bits: 0,
            xsize: 0,
            data: FixedArray::make(0, 0U),
          })
        TRANSFORM_COLOR_INDEXING => {
          let table_size = vp8l_br_read_bits(br, 8) + 1
          let palette = vp8l_decode_image_data(br, table_size, 1, false)
          // Delta decode palette entries (cumulative wrap mod 256 per channel)
          for i = 1; i < table_size; i = i + 1 {
            palette.unsafe_set(
              i,
              @core.vp8l_add_pixels(
                palette.unsafe_get(i),
                palette.unsafe_get(i - 1),
              ),
            )
          }
          let xbits = if table_size <= 2 {
            3
          } else if table_size <= 4 {
            2
          } else if table_size <= 16 {
            1
          } else {
            0
          }
          cur_width = @core.vp8l_sub_sample_size(cur_width, xbits)
          transforms.push({
            kind,
            bits: xbits,
            xsize: table_size,
            data: palette,
          })
        }
        _ => raise InvalidBitstream
      }
    }
  }
  // Color cache
  let use_color_cache = vp8l_br_read_bits(br, 1) == 1
  let mut color_cache_bits = 0
  let mut color_cache_size = 0
  if use_color_cache {
    color_cache_bits = vp8l_br_read_bits(br, 4)
    if color_cache_bits < 1 || color_cache_bits > 11 {
      raise InvalidBitstream
    }
    color_cache_size = 1 << color_cache_bits
  }
  let color_cache = FixedArray::make(color_cache_size, 0U)
  let cache_shift = 32 - color_cache_bits
  // Meta-Huffman
  let mut huffman_bits = 0
  let mut huff_xsize = 1
  let mut huff_image = FixedArray::make(0, 0U)
  let mut num_huff_groups = 1
  if is_top_level && vp8l_br_read_bits(br, 1) == 1 {
    huffman_bits = vp8l_br_read_bits(br, 3) + 2
    huff_xsize = @core.vp8l_sub_sample_size(cur_width, huffman_bits)
    let huff_ysize = @core.vp8l_sub_sample_size(height, huffman_bits)
    huff_image = vp8l_decode_image_data(br, huff_xsize, huff_ysize, false)
    let huff_len = huff_xsize * huff_ysize
    let mut max_id = 0
    for i = 0; i < huff_len; i = i + 1 {
      let id = ((huff_image.unsafe_get(i) >> 8) & 0xffffU).reinterpret_as_int()
      if id > max_id {
        max_id = id
      }
    }
    num_huff_groups = max_id + 1
  }
  // Read Huffman groups (5 tables per group: green+len+cache, red, blue, alpha, dist)
  let green_alpha_size = 256 + 24 + color_cache_size
  let hgroups : Array[FixedArray[@core.HuffTable]] = Array::makei(
    num_huff_groups,
    _ => [],
  )
  for g = 0; g < num_huff_groups; g = g + 1 {
    let tables : FixedArray[@core.HuffTable] = [
      vp8l_read_huff_table(br, green_alpha_size),
      vp8l_read_huff_table(br, 256),
      vp8l_read_huff_table(br, 256),
      vp8l_read_huff_table(br, 256),
      vp8l_read_huff_table(br, 40),
    ]
    hgroups.unsafe_set(g, tables)
  }
  // Decode image pixels into ARGB FixedArray[UInt]
  let total_out = width * height
  let packed_total = cur_width * height
  let pixels = if reuse.length() >= total_out {
    reuse
  } else {
    FixedArray::make(total_out, 0U)
  }
  let has_meta = huff_image.length() > 0
  if !has_meta {
    let grp = hgroups[0]
    let rc = @imp.vp8l_decode_single_group(
      br,
      cur_width,
      packed_total,
      use_color_cache,
      cache_shift,
      color_cache_size,
      color_cache,
      pixels,
      grp[0],
      grp[1],
      grp[2],
      grp[3],
      grp[4],
    )
    if rc == 1 {
      raise TruncatedInput
    } else if rc != 0 {
      raise InvalidBitstream
    }
  } else {
    let mut flat_len = 0
    for g = 0; g < num_huff_groups; g = g + 1 {
      let grp = hgroups[g]
      for k = 0; k < 5; k = k + 1 {
        let t = grp[k]
        if !t.is_trivial {
          flat_len += t.table.length()
        }
      }
    }
    let tbl_flat : FixedArray[Int32] = FixedArray::make(flat_len, 0)
    let grp_meta : FixedArray[Int32] = FixedArray::make(num_huff_groups * 15, 0)
    let mut off = 0
    for g = 0; g < num_huff_groups; g = g + 1 {
      let grp = hgroups[g]
      let gbase = g * 15
      for k = 0; k < 5; k = k + 1 {
        let t = grp[k]
        let mbase = gbase + k * 3
        if t.is_trivial {
          grp_meta.unsafe_set(mbase, 0)
          grp_meta.unsafe_set(mbase + 1, 1)
          grp_meta.unsafe_set(mbase + 2, t.trivial_sym)
        } else {
          let tlen = t.table.length()
          tbl_flat.unsafe_blit(off, t.table, 0, tlen)
          grp_meta.unsafe_set(mbase, off)
          grp_meta.unsafe_set(mbase + 1, 0)
          grp_meta.unsafe_set(mbase + 2, 0)
          off += tlen
        }
      }
    }
    let rc = @imp.vp8l_decode_multi_group(
      br, cur_width, packed_total, use_color_cache, cache_shift, color_cache_size,
      color_cache, pixels, huffman_bits, huff_xsize, huff_image, tbl_flat, grp_meta,
    )
    if rc == 1 {
      raise TruncatedInput
    } else if rc != 0 {
      raise InvalidBitstream
    }
  }
  // Inverse transforms in reverse order
  let mut w_cur = cur_width
  for i = transforms.length() - 1; i >= 0; i = i - 1 {
    let t = transforms[i]
    match t.kind {
      TRANSFORM_PREDICTOR =>
        @imp.vp8l_apply_predictor(
          pixels,
          w_cur,
          height,
          t.bits,
          t.xsize,
          t.data,
        )
      TRANSFORM_CROSS_COLOR =>
        @imp.vp8l_apply_cross_color(
          pixels,
          w_cur,
          height,
          t.bits,
          t.xsize,
          t.data,
        )
      TRANSFORM_SUBTRACT_GREEN =>
        vp8l_apply_subtract_green(pixels, w_cur * height)
      TRANSFORM_COLOR_INDEXING => {
        vp8l_apply_color_indexing(pixels, width, w_cur, height, t)
        w_cur = width
      }
      _ => ()
    }
  }
  pixels
}

///|
fn vp8l_decode_frame(
  state : Vp8lDecState,
  data : Bytes,
  start : Int32,
  len : Int32,
  want_rgba : Bool,
) -> (Int32, Int32, Bool) raise WebpError {
  if len < 5 {
    raise TruncatedInput
  }
  if data.unsafe_get(start) != b'\x2f' {
    raise InvalidHeader
  }
  let br = new_vp8l_bit_reader(data, start + 1, len - 1)
  let width = vp8l_br_read_bits(br, 14) + 1
  let height = vp8l_br_read_bits(br, 14) + 1
  let alpha_is_used = vp8l_br_read_bits(br, 1) == 1
  let version = vp8l_br_read_bits(br, 3)
  if version != 0 {
    raise UnsupportedFeature
  }
  let need_px = width * height
  if state.pixels.length() < need_px {
    state.pixels = FixedArray::make(need_px, 0U)
  }
  let pixels = vp8l_decode_image_data(
    br,
    width,
    height,
    true,
    reuse=state.pixels,
  )
  let n = width * height
  let bpp = if want_rgba { 4 } else { 3 }
  let out_len = n * bpp
  if state.out_buf.length() < out_len {
    state.out_buf = FixedArray::make(out_len, b'\x00')
  }
  let out = state.out_buf
  @imp.vp8l_argb_to_out(pixels, n, out, want_rgba)
  (width, height, alpha_is_used)
}

///|
// Decode ALPH chunk payload (1 byte flags + raw or implicit-dim VP8L stream)
// Reuses `state.alpha_buf` and returns it (length >= width * height).
fn vp8l_decode_alpha_chunk(
  state : Vp8DecState,
  data : Bytes,
  start : Int32,
  len : Int32,
  width : Int32,
  height : Int32,
) -> FixedArray[Byte] raise WebpError {
  if len < 1 {
    raise TruncatedInput
  }
  let flags = data.unsafe_get(start).to_int()
  let compression = flags & 0x03
  let filter = (flags >> 2) & 0x03
  let total = width * height
  if state.alpha_buf.length() < total {
    state.alpha_buf = FixedArray::make(total, b'\xff')
  }
  let alpha = state.alpha_buf
  if compression == 0 {
    if len - 1 < total {
      raise TruncatedInput
    }
    alpha.blit_from_bytes(0, data, start + 1, total)
  } else if compression == 1 {
    let br = new_vp8l_bit_reader(data, start + 1, len - 1)
    let is_simple = vp8l_br_read_bits(br, 1) == 0 &&
      vp8l_br_read_bits(br, 1) == 0 &&
      vp8l_br_read_bits(br, 1) == 0
    let mut used_fast = false
    if is_simple {
      let tbl_g = vp8l_read_huff_table(br, 280)
      let tbl_r = vp8l_read_huff_table(br, 256)
      let tbl_b = vp8l_read_huff_table(br, 256)
      let tbl_a = vp8l_read_huff_table(br, 256)
      let tbl_d = vp8l_read_huff_table(br, 40)
      if tbl_r.is_trivial && tbl_b.is_trivial && tbl_a.is_trivial {
        let rc = @imp.vp8l_decode_alpha_fast(
          br, tbl_g, tbl_d, width, total, alpha,
        )
        if rc == 1 {
          raise TruncatedInput
        } else if rc != 0 {
          raise InvalidBitstream
        }
        used_fast = true
      }
    }
    if !used_fast {
      let br_full = new_vp8l_bit_reader(data, start + 1, len - 1)
      let pixels = vp8l_decode_image_data(br_full, width, height, true)
      for i = 0; i < total; i = i + 1 {
        alpha.unsafe_set(i, ((pixels.unsafe_get(i) >> 8) & 0xffU).to_byte())
      }
    }
  } else {
    raise UnsupportedFeature
  }
  // Apply inverse alpha filter
  @imp.vp8l_apply_alpha_filter(alpha, width, height, filter)
  alpha
}
