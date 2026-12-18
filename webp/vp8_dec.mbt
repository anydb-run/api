///|
fn new_bool_decoder(
  data : Bytes,
  start : Int32,
  len : Int32,
) -> @core.BoolDecoder raise WebpError {
  if len <= 0 || start < 0 || start + len > data.length() {
    raise TruncatedInput
  }
  @core.BoolDecoder::new_raw(data, start, len)
}

///|
/// Reusable streaming MB-row VP8 keyframe decoder state.
#unsafe_cycle_free
priv struct Vp8DecState {
  coeff_probs : FixedArray[Int32] // 4 * 17 * 3 * 11 = 2244
  dequant_dc : FixedArray[Int32] // 4 * 3 = 12 (seg * 3 + plane)
  dequant_ac : FixedArray[Int32] // 4 * 3 = 12
  mut seg_enabled : Bool
  mut seg_update_map : Bool
  seg_tree_probs : FixedArray[Int32] // 3
  seg_delta_values : FixedArray[Bool] // 4
  seg_q_level : FixedArray[Int32] // 4
  seg_lf_level : FixedArray[Int32] // 4
  mut lf_type : Bool
  mut lf_level : Int32
  mut lf_sharpness : Int32
  mut lf_adj_enabled : Bool
  lf_ref_delta : FixedArray[Int32] // 4
  lf_mode_delta : FixedArray[Int32] // 4
  lf_params : FixedArray[Int32] // (seg * 2 + is_b) * 5: [level, interior, hev, mb_edge, sub_edge]
  mut y_cache : FixedArray[Byte]
  mut u_cache : FixedArray[Byte]
  mut v_cache : FixedArray[Byte]
  mut top_nz : FixedArray[Int32] // mb_w * 9
  left_nz : FixedArray[Int32] // 9
  mut top_bmode : FixedArray[Int32] // mb_w * 4
  left_bmode : FixedArray[Int32] // 4
  bmodes : FixedArray[Int32] // 16
  coeffs : FixedArray[Int32] // 24 * 16 = 384
  y2_dc : FixedArray[Int32] // 16
  mut row_lf : FixedArray[Int32] // mb_w * 2: [seg_id, do_sub]
  band_probs : FixedArray[Int32] // 8 * 3 * 11 = 264
  mut alpha_buf : FixedArray[Byte]
  mut out_buf : FixedArray[Byte]
}

///|
fn Vp8DecState::new() -> Vp8DecState {
  {
    coeff_probs: FixedArray::make(4 * 17 * 3 * 11, 0),
    dequant_dc: FixedArray::make(12, 0),
    dequant_ac: FixedArray::make(12, 0),
    seg_enabled: false,
    seg_update_map: false,
    seg_tree_probs: FixedArray::make(3, 255),
    seg_delta_values: FixedArray::make(4, false),
    seg_q_level: FixedArray::make(4, 0),
    seg_lf_level: FixedArray::make(4, 0),
    lf_type: false,
    lf_level: 0,
    lf_sharpness: 0,
    lf_adj_enabled: false,
    lf_ref_delta: FixedArray::make(4, 0),
    lf_mode_delta: FixedArray::make(4, 0),
    lf_params: FixedArray::make(40, 0),
    y_cache: [],
    u_cache: [],
    v_cache: [],
    top_nz: [],
    left_nz: FixedArray::make(9, 0),
    top_bmode: [],
    left_bmode: FixedArray::make(4, 0),
    bmodes: FixedArray::make(16, 0),
    coeffs: FixedArray::make(384, 0),
    y2_dc: FixedArray::make(16, 0),
    row_lf: [],
    band_probs: FixedArray::make(8 * 3 * 11, 0),
    alpha_buf: [],
    out_buf: [],
  }
}

///|
fn Vp8DecState::ensure_buffers(
  self : Vp8DecState,
  mb_w : Int32,
  w : Int32,
  h : Int32,
  is_rgba : Bool,
) -> Unit {
  let y_stride = mb_w * 16 + 16
  let uv_stride = mb_w * 8 + 16
  let need_y = y_stride * 24
  let need_uv = uv_stride * 13
  if self.y_cache.length() < need_y {
    self.y_cache = FixedArray::make(need_y, b'\x00')
  }
  if self.u_cache.length() < need_uv {
    self.u_cache = FixedArray::make(need_uv, b'\x00')
  }
  if self.v_cache.length() < need_uv {
    self.v_cache = FixedArray::make(need_uv, b'\x00')
  }
  if self.top_nz.length() < mb_w * 9 {
    self.top_nz = FixedArray::make(mb_w * 9, 0)
  }
  self.top_nz.fill(0, start=0, end=mb_w * 9)
  if self.top_bmode.length() < mb_w * 4 {
    self.top_bmode = FixedArray::make(mb_w * 4, 0)
  }
  self.top_bmode.fill(0, start=0, end=mb_w * 4)
  if self.row_lf.length() < mb_w * 2 {
    self.row_lf = FixedArray::make(mb_w * 2, 0)
  }
  let bpp = if is_rgba { 4 } else { 3 }
  let need_out = w * h * bpp
  if self.out_buf.length() < need_out {
    self.out_buf = FixedArray::make(need_out, b'\x00')
  }
  self.coeffs.fill(0)
}

///|
fn Vp8DecState::precompute_filter_params(self : Vp8DecState) -> Unit {
  let base_lf = self.lf_level
  for seg in 0..<4 {
    for is_b in 0..<2 {
      let base_idx = (seg * 2 + is_b) * 5
      if base_lf == 0 {
        self.lf_params.unsafe_set(base_idx, 0)
        continue
      }
      let mut fl = base_lf
      if self.seg_enabled {
        if self.seg_delta_values.unsafe_get(seg) {
          fl += self.seg_lf_level.unsafe_get(seg)
        } else {
          fl = self.seg_lf_level.unsafe_get(seg)
        }
      }
      fl = clamp_int(fl, 0, 63)
      if self.lf_adj_enabled {
        fl += self.lf_ref_delta.unsafe_get(0)
        if is_b != 0 {
          fl += self.lf_mode_delta.unsafe_get(0)
        }
      }
      fl = clamp_int(fl, 0, 63)
      let mut interior = fl
      let sharp = self.lf_sharpness
      if sharp > 0 {
        interior = interior >> (if sharp > 4 { 2 } else { 1 })
        let cap = 9 - sharp
        if interior > cap {
          interior = cap
        }
      }
      if interior == 0 {
        interior = 1
      }
      let hev = if fl >= 40 { 2 } else if fl >= 15 { 1 } else { 0 }
      let mb_edge = (fl + 2) * 2 + interior
      let sub_edge = fl * 2 + interior
      self.lf_params.unsafe_set(base_idx, fl)
      self.lf_params.unsafe_set(base_idx + 1, interior)
      self.lf_params.unsafe_set(base_idx + 2, hev)
      self.lf_params.unsafe_set(base_idx + 3, mb_edge)
      self.lf_params.unsafe_set(base_idx + 4, sub_edge)
    }
  }
}

///|
/// Decodes a VP8 keyframe chunk `data[start..start+len]` into `state.out_buf` (RGB8 or RGBA8).
/// Returns `(width, height)`.
fn vp8_decode_frame(
  state : Vp8DecState,
  data : Bytes,
  start : Int32,
  len : Int32,
  is_rgba : Bool,
) -> (Int32, Int32) raise WebpError {
  if len < 10 || start < 0 || start + len > data.length() {
    raise TruncatedInput
  }
  state.lf_ref_delta.fill(0)
  state.lf_mode_delta.fill(0)
  let tag = @buf.read_uint24_le(data, start)
  if (tag & 1) != 0 {
    raise UnsupportedFeature
  }
  let part0_size = tag >> 5
  if data.unsafe_get(start + 3) != b'\x9D' ||
    data.unsafe_get(start + 4) != b'\x01' ||
    data.unsafe_get(start + 5) != b'\x2A' {
    raise InvalidBitstream
  }
  let w = @buf.read_uint16_le(data, start + 6) & 0x3FFF
  let h = @buf.read_uint16_le(data, start + 8) & 0x3FFF
  if w <= 0 || h <= 0 || w > 16383 || h > 16383 {
    raise InvalidDimensions
  }
  let part0_start = start + 10
  let part0_end = part0_start + part0_size
  if part0_end > start + len {
    raise TruncatedInput
  }
  let p0 = new_bool_decoder(data, part0_start, part0_size)
  let color_space = p0.read_literal(1)
  let _clamp = p0.read_literal(1)
  if color_space != 0 {
    raise UnsupportedFeature
  }
  state.seg_enabled = p0.read_flag()
  state.seg_update_map = false
  if state.seg_enabled {
    state.seg_update_map = p0.read_flag()
    let update_data = p0.read_flag()
    if update_data {
      let abs_mode = p0.read_flag()
      for i in 0..<4 {
        state.seg_delta_values.unsafe_set(i, !abs_mode)
      }
      for i in 0..<4 {
        state.seg_q_level.unsafe_set(i, p0.read_optional_signed(7))
      }
      for i in 0..<4 {
        state.seg_lf_level.unsafe_set(i, p0.read_optional_signed(6))
      }
    } else {
      for i in 0..<4 {
        state.seg_delta_values.unsafe_set(i, false)
        state.seg_q_level.unsafe_set(i, 0)
        state.seg_lf_level.unsafe_set(i, 0)
      }
    }
    if state.seg_update_map {
      for i in 0..<3 {
        let p = if p0.read_flag() { p0.read_literal(8) } else { 255 }
        state.seg_tree_probs.unsafe_set(i, p)
      }
    }
  }
  state.lf_type = p0.read_flag()
  state.lf_level = p0.read_literal(6)
  state.lf_sharpness = p0.read_literal(3)
  state.lf_adj_enabled = p0.read_flag()
  if state.lf_adj_enabled {
    if p0.read_flag() {
      for i in 0..<4 {
        state.lf_ref_delta.unsafe_set(i, p0.read_optional_signed(6))
      }
      for i in 0..<4 {
        state.lf_mode_delta.unsafe_set(i, p0.read_optional_signed(6))
      }
    }
  }
  let num_parts = 1 << p0.read_literal(2)
  // Quantization indices
  let yac_abs = p0.read_literal(7)
  let ydc_delta = p0.read_optional_signed(4)
  let y2dc_delta = p0.read_optional_signed(4)
  let y2ac_delta = p0.read_optional_signed(4)
  let uvdc_delta = p0.read_optional_signed(4)
  let uvac_delta = p0.read_optional_signed(4)
  let n_seg = if state.seg_enabled { 4 } else { 1 }
  for s in 0..<n_seg {
    let base = if state.seg_enabled {
      if state.seg_delta_values.unsafe_get(s) {
        yac_abs + state.seg_q_level.unsafe_get(s)
      } else {
        state.seg_q_level.unsafe_get(s)
      }
    } else {
      yac_abs
    }
    let ydc = dc_quant_table
      .unsafe_get(clamp_int(base + ydc_delta, 0, 127))
      .to_int()
    let yac = u16_table_get(ac_quant_table, clamp_int(base, 0, 127))
    let y2dc = dc_quant_table
      .unsafe_get(clamp_int(base + y2dc_delta, 0, 127))
      .to_int() *
      2
    let y2ac = u16_table_get(
      y2_ac_quant_table,
      clamp_int(base + y2ac_delta, 0, 127),
    )
    let mut uvdc = dc_quant_table
      .unsafe_get(clamp_int(base + uvdc_delta, 0, 127))
      .to_int()
    if uvdc > 132 {
      uvdc = 132
    }
    let uvac = u16_table_get(
      ac_quant_table,
      clamp_int(base + uvac_delta, 0, 127),
    )
    state.dequant_dc.unsafe_set(s * 3, ydc)
    state.dequant_ac.unsafe_set(s * 3, yac)
    state.dequant_dc.unsafe_set(s * 3 + 1, y2dc)
    state.dequant_ac.unsafe_set(s * 3 + 1, y2ac)
    state.dequant_dc.unsafe_set(s * 3 + 2, uvdc)
    state.dequant_ac.unsafe_set(s * 3 + 2, uvac)
  }
  let _refresh = p0.read_literal(1)
  // Token probability updates -> directly fill position-indexed coeff_probs
  let probs = state.coeff_probs
  let band_probs = state.band_probs
  let mut h_val = p0.value
  let mut h_range = p0.range
  let mut h_bits = p0.bits
  for plane in 0..<4 {
    let def_base = plane * 8 * 3 * 11
    for idx in 0..<(8 * 3 * 11) {
      let mut p = default_coeff_probs.unsafe_get(def_base + idx).to_int()
      if h_bits < 0 {
        p0.value = h_val
        p0.bits = h_bits
        p0.refill()
        h_val = p0.value
        h_bits = p0.bits
      }
      let split = (
          h_range * coeff_update_probs.unsafe_get(def_base + idx).to_int()
        ) >>
        8
      let bigsplit = (split + 1).to_uint64() << 56
      if h_val >= bigsplit {
        let r = h_range - split
        h_val -= bigsplit
        if r < 128 {
          let sh = r.clz() - 24
          h_val = h_val << sh
          h_bits -= sh
          h_range = (r << sh) - 1
        } else {
          h_range = r - 1
        }
        p0.value = h_val
        p0.range = h_range
        p0.bits = h_bits
        p = p0.read_literal(8)
        h_val = p0.value
        h_range = p0.range
        h_bits = p0.bits
      } else {
        let r = split + 1
        if r < 128 {
          let sh = r.clz() - 24
          h_val = h_val << sh
          h_bits -= sh
          h_range = (r << sh) - 1
        } else {
          h_range = split
        }
      }
      band_probs.unsafe_set(idx, p)
    }
    let out_plane = plane * 17 * 3 * 11
    for pos in 0..<17 {
      let band = if pos < 16 { coeff_bands.unsafe_get(pos).to_int() } else { 7 }
      let src_off = band * 33
      let dst_off = out_plane + pos * 33
      probs.unsafe_blit(dst_off, band_probs, src_off, 33)
    }
  }
  p0.value = h_val
  p0.range = h_range
  p0.bits = h_bits
  let prob_skip_false = if p0.read_literal(1) == 1 {
    p0.read_literal(8)
  } else {
    -1
  }
  if p0.eof {
    raise InvalidBitstream
  }
  state.precompute_filter_params()
  // Token partitions
  let rest_start = part0_end
  let rest_end = start + len
  let size_table_bytes = if num_parts > 1 { 3 * (num_parts - 1) } else { 0 }
  if rest_start + size_table_bytes >= rest_end {
    raise TruncatedInput
  }
  let mut part_off = rest_start + size_table_bytes
  let part_dec : Array[@core.BoolDecoder] = Array::makei(num_parts, i => {
    if i < num_parts - 1 {
      let sz = @buf.read_uint24_le(data, rest_start + i * 3)
      if sz <= 0 || part_off + sz > rest_end {
        raise TruncatedInput
      }
      let d = new_bool_decoder(data, part_off, sz)
      part_off += sz
      d
    } else {
      let sz = rest_end - part_off
      if sz <= 0 {
        raise TruncatedInput
      }
      new_bool_decoder(data, part_off, sz)
    }
  })
  let mb_w = (w + 15) / 16
  let mb_h = (h + 15) / 16
  state.ensure_buffers(mb_w, w, h, is_rgba)
  let y_stride = mb_w * 16 + 16
  let uv_stride = mb_w * 8 + 16
  let y_cache = state.y_cache
  let u_cache = state.u_cache
  let v_cache = state.v_cache
  let top_nz = state.top_nz
  let left_nz = state.left_nz
  let top_bmode = state.top_bmode
  let left_bmode = state.left_bmode
  let bmodes = state.bmodes
  let coeffs = state.coeffs
  let y2_dc = state.y2_dc
  let row_lf = state.row_lf
  let out_buf = state.out_buf
  let bpp = if is_rgba { 4 } else { 3 }
  let dst_stride = w * bpp
  let extra_y = 8
  let extra_uv = 5
  let dq_params : FixedArray[Int32] = [
    state.dequant_dc.unsafe_get(0),
    state.dequant_ac.unsafe_get(0),
    state.dequant_dc.unsafe_get(1),
    state.dequant_ac.unsafe_get(1),
    state.dequant_dc.unsafe_get(2),
    state.dequant_ac.unsafe_get(2),
  ]
  for mby in 0..<mb_h {
    let tok_dec = part_dec.unsafe_get(mby & (num_parts - 1))
    left_nz.fill(0, start=0, end=9)
    left_bmode.fill(0, start=0, end=4)
    // Pre-fill left column sentinel 129 for mbx == 0
    for r in 0..<16 {
      y_cache.unsafe_set((extra_y + r) * y_stride + 7, b'\x81')
    }
    for r in 0..<8 {
      u_cache.unsafe_set((extra_uv + r) * uv_stride + 7, b'\x81')
      v_cache.unsafe_set((extra_uv + r) * uv_stride + 7, b'\x81')
    }
    if mby == 0 {
      y_cache.fill(
        b'\x7F',
        start=(extra_y - 1) * y_stride + 7,
        end=(extra_y - 1) * y_stride + 8 + mb_w * 16 + 4,
      )
      u_cache.fill(
        b'\x7F',
        start=(extra_uv - 1) * uv_stride + 7,
        end=(extra_uv - 1) * uv_stride + 8 + mb_w * 8 + 4,
      )
      v_cache.fill(
        b'\x7F',
        start=(extra_uv - 1) * uv_stride + 7,
        end=(extra_uv - 1) * uv_stride + 8 + mb_w * 8 + 4,
      )
    } else {
      y_cache.unsafe_set((extra_y - 1) * y_stride + 7, b'\x81')
      u_cache.unsafe_set((extra_uv - 1) * uv_stride + 7, b'\x81')
      v_cache.unsafe_set((extra_uv - 1) * uv_stride + 7, b'\x81')
    }
    for mbx in 0..<mb_w {
      let seg_id = if state.seg_enabled && state.seg_update_map {
        p0.read_tree_fixed(segment_id_tree, state.seg_tree_probs, 0)
      } else {
        0
      }
      let coeffs_skipped = if prob_skip_false >= 0 {
        p0.read_bit(prob_skip_false) != 0
      } else {
        false
      }
      let y_mode = p0.read_tree(keyframe_ymode_tree, keyframe_ymode_probs, 0)
      if y_mode == B_PRED {
        for by in 0..<4 {
          let mut l_mode = left_bmode.unsafe_get(by)
          for bx in 0..<4 {
            let t_mode = top_bmode.unsafe_get(mbx * 4 + bx)
            let bm = p0.read_tree(
              keyframe_bpred_mode_tree,
              keyframe_bpred_mode_probs,
              (t_mode * 10 + l_mode) * 9,
            )
            bmodes.unsafe_set(by * 4 + bx, bm)
            l_mode = bm
            top_bmode.unsafe_set(mbx * 4 + bx, bm)
          }
          left_bmode.unsafe_set(by, l_mode)
        }
      } else {
        let intra_m = match y_mode {
          0 => B_DC_PRED
          1 => B_VE_PRED
          2 => B_HE_PRED
          _ => B_TM_PRED
        }
        for k in 0..<4 {
          left_bmode.unsafe_set(k, intra_m)
          top_bmode.unsafe_set(mbx * 4 + k, intra_m)
        }
      }
      let uv_mode = p0.read_tree(
        keyframe_uv_mode_tree, keyframe_uv_mode_probs, 0,
      )
      if state.seg_enabled {
        let base_dq = seg_id * 3
        dq_params.unsafe_set(0, state.dequant_dc.unsafe_get(base_dq))
        dq_params.unsafe_set(1, state.dequant_ac.unsafe_get(base_dq))
        dq_params.unsafe_set(2, state.dequant_dc.unsafe_get(base_dq + 1))
        dq_params.unsafe_set(3, state.dequant_ac.unsafe_get(base_dq + 1))
        dq_params.unsafe_set(4, state.dequant_dc.unsafe_get(base_dq + 2))
        dq_params.unsafe_set(5, state.dequant_ac.unsafe_get(base_dq + 2))
      }
      let tnz_off = mbx * 9
      let y_base = extra_y * y_stride + mbx * 16 + 8
      // Fill top-right border for B_PRED from top row (mby > 0) or 127
      if y_mode == B_PRED && mbx + 1 == mb_w {
        let last_top = y_cache.unsafe_get(y_base - y_stride + 15)
        for k in 16..<20 {
          y_cache.unsafe_set(y_base - y_stride + k, last_top)
        }
      }
      if y_mode == B_PRED {
        for r in 0..<4 {
          y_cache.unsafe_blit(
            y_base + (4 - 1 + r * 4) * y_stride + 16,
            y_cache,
            y_base - y_stride + 16,
            4,
          )
        }
      }
      let uv_base = extra_uv * uv_stride + mbx * 8 + 8
      let rc = @imp.vp8_decode_mb(
        tok_dec,
        probs,
        dq_params,
        y_mode,
        uv_mode,
        coeffs_skipped,
        mby > 0,
        mbx > 0,
        tnz_off,
        top_nz,
        left_nz,
        bmodes,
        coeffs,
        y2_dc,
        y_cache,
        y_base,
        y_stride,
        u_cache,
        v_cache,
        uv_base,
        uv_stride,
      )
      if rc < 0 {
        raise InvalidBitstream
      }
      let has_nonzero = rc != 0
      let is_b = if y_mode == B_PRED { 1 } else { 0 }
      row_lf.unsafe_set(mbx * 2, seg_id | (is_b << 2))
      row_lf.unsafe_set(
        mbx * 2 + 1,
        if has_nonzero || y_mode == B_PRED {
          1
        } else {
          0
        },
      )
    }
    if state.lf_level > 0 {
      @imp.vp8_filter_mb_row(
        y_cache,
        u_cache,
        v_cache,
        row_lf,
        state.lf_params,
        mb_w,
        mby,
        y_stride,
        uv_stride,
        state.lf_type,
      )
    }
    // Emit finalized rows to out_buf
    if mby == 0 {
      let emit_end = if h < 8 { h } else { 8 }
      for r in 0..<emit_end {
        let y_off = (extra_y + r) * y_stride + 8
        let cy = r >> 1
        let uv_main = (extra_uv + cy) * uv_stride + 8
        let uv_other = if r == 0 {
          uv_main
        } else if (r & 1) == 0 {
          (extra_uv + cy - 1) * uv_stride + 8
        } else {
          (extra_uv + cy + 1) * uv_stride + 8
        }
        if is_rgba {
          @color.yuv420_fancy_row_to_rgba(
            y_cache,
            y_off,
            u_cache,
            uv_main,
            uv_other,
            v_cache,
            uv_main,
            uv_other,
            out_buf,
            r * dst_stride,
            w,
          )
        } else {
          @color.yuv420_fancy_row_to_rgb(
            y_cache,
            y_off,
            u_cache,
            uv_main,
            uv_other,
            v_cache,
            uv_main,
            uv_other,
            out_buf,
            r * dst_stride,
            w,
          )
        }
      }
    } else {
      let start_row = (mby - 1) * 16 + 8
      let end_row = if mby * 16 + 8 < h { mby * 16 + 8 } else { h }
      for r in start_row..<end_row {
        let local_y = r - start_row // 0..15 in y_cache[0..16]
        let y_off = local_y * y_stride + 8
        let local_cy = local_y >> 1 // 0..7 in u_cache[1..9]
        let uv_main = (1 + local_cy) * uv_stride + 8
        let uv_other = if (r & 1) == 0 {
          local_cy * uv_stride + 8
        } else {
          (2 + local_cy) * uv_stride + 8
        }
        if is_rgba {
          @color.yuv420_fancy_row_to_rgba(
            y_cache,
            y_off,
            u_cache,
            uv_main,
            uv_other,
            v_cache,
            uv_main,
            uv_other,
            out_buf,
            r * dst_stride,
            w,
          )
        } else {
          @color.yuv420_fancy_row_to_rgb(
            y_cache,
            y_off,
            u_cache,
            uv_main,
            uv_other,
            v_cache,
            uv_main,
            uv_other,
            out_buf,
            r * dst_stride,
            w,
          )
        }
      }
    }
    // Shift bottom 8 Y rows and bottom 4 UV rows to overlap region
    for r in 0..<8 {
      y_cache.unsafe_blit(
        r * y_stride + 8,
        y_cache,
        (extra_y + 8 + r) * y_stride + 8,
        mb_w * 16,
      )
    }
    for r in 0..<5 {
      u_cache.unsafe_blit(
        r * uv_stride + 8,
        u_cache,
        (extra_uv + 3 + r) * uv_stride + 8,
        mb_w * 8,
      )
      v_cache.unsafe_blit(
        r * uv_stride + 8,
        v_cache,
        (extra_uv + 3 + r) * uv_stride + 8,
        mb_w * 8,
      )
    }
  }
  // Emit trailing rows from last MB row's bottom half
  let tail_start = (mb_h - 1) * 16 + 8
  if tail_start < h {
    let last_cy = (h - 1 - tail_start) >> 1
    for r in tail_start..<h {
      let local_y = r - tail_start
      let y_off = local_y * y_stride + 8
      let local_cy = local_y >> 1
      let uv_main = (1 + local_cy) * uv_stride + 8
      let uv_other = if (r & 1) == 0 {
        local_cy * uv_stride + 8
      } else if local_cy < last_cy {
        (2 + local_cy) * uv_stride + 8
      } else {
        uv_main
      }
      if is_rgba {
        @color.yuv420_fancy_row_to_rgba(
          y_cache,
          y_off,
          u_cache,
          uv_main,
          uv_other,
          v_cache,
          uv_main,
          uv_other,
          out_buf,
          r * dst_stride,
          w,
        )
      } else {
        @color.yuv420_fancy_row_to_rgb(
          y_cache,
          y_off,
          u_cache,
          uv_main,
          uv_other,
          v_cache,
          uv_main,
          uv_other,
          out_buf,
          r * dst_stride,
          w,
        )
      }
    }
  }
  if p0.eof {
    raise InvalidBitstream
  }
  (w, h)
}
