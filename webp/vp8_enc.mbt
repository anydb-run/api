///|
/// Reusable VP8 keyframe encoder state (zero per-frame allocations in `AnimEncoder`).
#unsafe_cycle_free
priv struct Vp8EncState {
  mut y_in : FixedArray[Byte]
  mut u_in : FixedArray[Byte]
  mut v_in : FixedArray[Byte]
  mut y_top : FixedArray[Byte] // mb_w * 16
  mut u_top : FixedArray[Byte] // mb_w * 8
  mut v_top : FixedArray[Byte] // mb_w * 8
  y_left : FixedArray[Byte] // 17 ([0]=top-left, [1..16]=left col)
  u_left : FixedArray[Byte] // 9
  v_left : FixedArray[Byte] // 9
  mut top_nz : FixedArray[Int32] // mb_w * 9
  left_nz : FixedArray[Int32] // 9
  mut top_bmode : FixedArray[Int32] // mb_w * 4
  left_bmode : FixedArray[Int32] // 4
  y_work : FixedArray[Byte] // 17 * 32 = 544 (@core.BPS=32)
  u_work : FixedArray[Byte] // 9 * 32 = 288
  v_work : FixedArray[Byte] // 9 * 32 = 288
  y_best : FixedArray[Byte] // 17 * 32 = 544
  y_i4_work : FixedArray[Byte] // 17 * 32 = 544
  dct_tmp : FixedArray[Int32] // 16
  dq_tmp : FixedArray[Int32] // 16
  y_dc_in : FixedArray[Int32] // 16
  y2_dct : FixedArray[Int32] // 16
  y2_q : FixedArray[Int32] // 16
  y2_dq : FixedArray[Int32] // 16
  y_q_blocks : FixedArray[Int32] // 16 * 16 = 256
  y_dq_blocks : FixedArray[Int32] // 16 * 16 = 256
  y_i4_q_blocks : FixedArray[Int32] // 16 * 16 = 256
  y_i4_bmodes : FixedArray[Int32] // 16
  uv_q_blocks : FixedArray[Int32] // 8 * 16 = 128
  uv_dq_blocks : FixedArray[Int32] // 8 * 16 = 128
  y1_nz : FixedArray[Int32] // 16
  y_i4_nz : FixedArray[Int32] // 16
  uv_nz : FixedArray[Int32] // 8
  mut mb_ymode : FixedArray[Int32]
  mut mb_uvmode : FixedArray[Int32]
  mut mb_bmodes : FixedArray[Int32] // mb_total * 16
  mut mb_skip : FixedArray[Bool]
  tok_buf : TokenBuf
  p0_enc : BoolEncoder
  p1_enc : BoolEncoder
  out_buf : @buf.ByteBuf
  default_probs : FixedArray[Int32] // 1056
  cached_probs : FixedArray[Int32] // 1056
  cached_updated : FixedArray[Bool] // 1056
  mut has_cached_probs : Bool
  mut cached_quality : Int32
  pos_probs : FixedArray[Int32] // 4 * 17 * 3 * 11 = 2244
}

///|
fn Vp8EncState::new() -> Vp8EncState {
  let default_probs = FixedArray::make(1056, 0)
  for i in 0..<1056 {
    default_probs.unsafe_set(i, default_coeff_probs.unsafe_get(i).to_int())
  }
  {
    y_in: [],
    u_in: [],
    v_in: [],
    y_top: [],
    u_top: [],
    v_top: [],
    y_left: FixedArray::make(17, b'\x00'),
    u_left: FixedArray::make(9, b'\x00'),
    v_left: FixedArray::make(9, b'\x00'),
    top_nz: [],
    left_nz: FixedArray::make(9, 0),
    top_bmode: [],
    left_bmode: FixedArray::make(4, 0),
    y_work: FixedArray::make(17 * @core.BPS, b'\x00'),
    u_work: FixedArray::make(9 * @core.BPS, b'\x00'),
    v_work: FixedArray::make(9 * @core.BPS, b'\x00'),
    y_best: FixedArray::make(17 * @core.BPS, b'\x00'),
    y_i4_work: FixedArray::make(17 * @core.BPS, b'\x00'),
    dct_tmp: FixedArray::make(16, 0),
    dq_tmp: FixedArray::make(16, 0),
    y_dc_in: FixedArray::make(16, 0),
    y2_dct: FixedArray::make(16, 0),
    y2_q: FixedArray::make(16, 0),
    y2_dq: FixedArray::make(16, 0),
    y_q_blocks: FixedArray::make(256, 0),
    y_dq_blocks: FixedArray::make(256, 0),
    y_i4_q_blocks: FixedArray::make(256, 0),
    y_i4_bmodes: FixedArray::make(16, 0),
    uv_q_blocks: FixedArray::make(128, 0),
    uv_dq_blocks: FixedArray::make(128, 0),
    y1_nz: FixedArray::make(16, 0),
    y_i4_nz: FixedArray::make(16, 0),
    uv_nz: FixedArray::make(8, 0),
    mb_ymode: [],
    mb_uvmode: [],
    mb_bmodes: [],
    mb_skip: [],
    tok_buf: TokenBuf::new(),
    p0_enc: BoolEncoder::new(cap=2048),
    p1_enc: BoolEncoder::new(cap=8192),
    out_buf: ByteBuf(capacity=16384),
    default_probs,
    cached_probs: FixedArray::make(1056, 0),
    cached_updated: FixedArray::make(1056, false),
    has_cached_probs: false,
    cached_quality: -1,
    pos_probs: FixedArray::make(4 * 17 * 3 * 11, 0),
  }
}

///|
fn Vp8EncState::ensure_buffers(
  self : Vp8EncState,
  mb_w : Int32,
  mb_h : Int32,
) -> Unit {
  let y_size = mb_w * 16 * mb_h * 16
  let uv_size = mb_w * 8 * mb_h * 8
  let mb_total = mb_w * mb_h
  if self.y_in.length() < y_size {
    self.y_in = FixedArray::make(y_size, b'\x00')
  }
  if self.u_in.length() < uv_size {
    self.u_in = FixedArray::make(uv_size, b'\x00')
  }
  if self.v_in.length() < uv_size {
    self.v_in = FixedArray::make(uv_size, b'\x00')
  }
  if self.y_top.length() < mb_w * 16 {
    self.y_top = FixedArray::make(mb_w * 16, b'\x00')
  }
  if self.u_top.length() < mb_w * 8 {
    self.u_top = FixedArray::make(mb_w * 8, b'\x00')
  }
  if self.v_top.length() < mb_w * 8 {
    self.v_top = FixedArray::make(mb_w * 8, b'\x00')
  }
  if self.top_nz.length() < mb_w * 9 {
    self.top_nz = FixedArray::make(mb_w * 9, 0)
  }
  self.top_nz.fill(0, start=0, end=mb_w * 9)
  if self.top_bmode.length() < mb_w * 4 {
    self.top_bmode = FixedArray::make(mb_w * 4, 0)
  }
  if self.mb_ymode.length() < mb_total {
    self.mb_ymode = FixedArray::make(mb_total, 0)
  }
  if self.mb_uvmode.length() < mb_total {
    self.mb_uvmode = FixedArray::make(mb_total, 0)
  }
  if self.mb_bmodes.length() < mb_total * 16 {
    self.mb_bmodes = FixedArray::make(mb_total * 16, 0)
  }
  if self.mb_skip.length() < mb_total {
    self.mb_skip = FixedArray::make(mb_total, false)
  }
}

///|
/// Precomputed `keyframe_bpred_mode_tree` paths for symbols `0..9` (zero-alloc tree coding).
let bmode_path_lens : ReadOnlyArray[Int32] = [1, 2, 3, 5, 5, 6, 6, 6, 7, 7]

///|
let bmode_path_nodes : ReadOnlyArray[Int32] = [
  0x0, 0x10, 0x210, 0x43210, 0x63210, 0x543210, 0x543210, 0x763210, 0x8763210, 0x8763210,
]

///|
let bmode_path_bits : ReadOnlyArray[Int32] = [
  0, 1, 3, 7, 15, 23, 55, 31, 63, 127,
]

///|
#inline
fn vp8_write_ymode(enc : BoolEncoder, ym : Int32) -> Unit {
  if ym == B_PRED {
    enc.put_bit(0, keyframe_ymode_probs.unsafe_get(0).to_int())
  } else {
    enc.put_bit(1, keyframe_ymode_probs.unsafe_get(0).to_int())
    if ym < H_PRED {
      enc.put_bit(0, keyframe_ymode_probs.unsafe_get(1).to_int())
      enc.put_bit(ym, keyframe_ymode_probs.unsafe_get(2).to_int())
    } else {
      enc.put_bit(1, keyframe_ymode_probs.unsafe_get(1).to_int())
      enc.put_bit(ym - H_PRED, keyframe_ymode_probs.unsafe_get(3).to_int())
    }
  }
}

///|
#inline
fn vp8_write_uvmode(enc : BoolEncoder, uvm : Int32) -> Unit {
  if uvm == DC_PRED {
    enc.put_bit(0, keyframe_uv_mode_probs.unsafe_get(0).to_int())
  } else {
    enc.put_bit(1, keyframe_uv_mode_probs.unsafe_get(0).to_int())
    if uvm == V_PRED {
      enc.put_bit(0, keyframe_uv_mode_probs.unsafe_get(1).to_int())
    } else {
      enc.put_bit(1, keyframe_uv_mode_probs.unsafe_get(1).to_int())
      enc.put_bit(uvm - H_PRED, keyframe_uv_mode_probs.unsafe_get(2).to_int())
    }
  }
}

///|
#inline
fn vp8_write_bmode(enc : BoolEncoder, prob_off : Int32, bm : Int32) -> Unit {
  let mut nodes = bmode_path_nodes.unsafe_get(bm)
  let mut bits = bmode_path_bits.unsafe_get(bm)
  let len = bmode_path_lens.unsafe_get(bm)
  for _ in 0..<len {
    enc.put_bit(
      bits & 1,
      keyframe_bpred_mode_probs.unsafe_get(prob_off + (nodes & 0xF)).to_int(),
    )
    nodes = nodes >> 4
    bits = bits >> 1
  }
}

///|
/// Encodes RGB8 or RGBA8 pixels into a raw VP8 keyframe chunk payload in `state.out_buf`.
fn vp8_encode_frame(
  state : Vp8EncState,
  pixels : FixedArray[Byte],
  src_stride : Int32,
  is_rgba : Bool,
  w : Int32,
  h : Int32,
  quality : Int32,
  effort : Int32,
  reuse_probs~ : Bool = false,
) -> Unit raise WebpError {
  let mb_w = (w + 15) / 16
  let mb_h = (h + 15) / 16
  let mb_total = mb_w * mb_h
  let y_stride = mb_w * 16
  let uv_stride = mb_w * 8
  let use_default_1pass = effort == 0
  let use_cached_1pass = !use_default_1pass &&
    reuse_probs &&
    state.has_cached_probs &&
    state.cached_quality == quality
  let direct_mode = use_default_1pass || use_cached_1pass
  let direct_probs = if use_default_1pass {
    state.default_probs
  } else {
    state.cached_probs
  }
  state.ensure_buffers(mb_w, mb_h)
  let pos_probs = state.pos_probs
  let p1 = state.p1_enc
  if direct_mode {
    p1.reset()
    for plane in 0..<4 {
      let src_plane = plane * 8 * 3 * 11
      let dst_plane = plane * 17 * 3 * 11
      for pos in 0..<17 {
        let band = if pos < 16 {
          coeff_bands.unsafe_get(pos).to_int()
        } else {
          7
        }
        pos_probs.unsafe_blit(
          dst_plane + pos * 33,
          direct_probs,
          src_plane + band * 33,
          33,
        )
      }
    }
  } else {
    state.tok_buf.reset(mb_total)
  }
  if is_rgba {
    @color.rgba_to_yuv420(
      pixels,
      src_stride,
      w,
      h,
      state.y_in,
      y_stride,
      state.u_in,
      state.v_in,
      uv_stride,
    )
  } else {
    @color.rgb_to_yuv420(
      pixels,
      src_stride,
      w,
      h,
      state.y_in,
      y_stride,
      state.u_in,
      state.v_in,
      uv_stride,
    )
  }
  let base_q = quality_to_quant_index(quality)
  let y_dc_q = dc_quant_table.unsafe_get(base_q).to_int()
  let y_ac_q = u16_table_get(ac_quant_table, base_q)
  let y2_dc_q = y_dc_q * 2
  let y2_ac_q = u16_table_get(y2_ac_quant_table, base_q)
  let mut uv_dc_q = y_dc_q
  if uv_dc_q > 132 {
    uv_dc_q = 132
  }
  let uv_ac_q = y_ac_q
  let m_y1 = @core.QuantMatrix::new(y_dc_q, y_ac_q, 96, 110, true)
  let m_y2 = @core.QuantMatrix::new(y2_dc_q, y2_ac_q, 96, 108, false)
  let m_uv = @core.QuantMatrix::new(uv_dc_q, uv_ac_q, 110, 115, false)
  let filter_level = clamp_int((base_q * 48 + 64) >> 7, 0, 63)
  let lambda_i4 = ((3 * y_ac_q * y_ac_q) >> 7).max(1)
  let lambda_i16 = (3 * y2_ac_q * y2_ac_q).max(1)

  let y_in = state.y_in
  let u_in = state.u_in
  let v_in = state.v_in
  let y_work = state.y_work
  let u_work = state.u_work
  let v_work = state.v_work
  let y_best = state.y_best
  let y_i4_work = state.y_i4_work
  let y_top = state.y_top
  let u_top = state.u_top
  let v_top = state.v_top
  let y_left = state.y_left
  let u_left = state.u_left
  let v_left = state.v_left
  let top_nz = state.top_nz
  let left_nz = state.left_nz
  let top_bmode = state.top_bmode
  let left_bmode = state.left_bmode
  let dct_tmp = state.dct_tmp
  let dq_tmp = state.dq_tmp
  let y_dc_in = state.y_dc_in
  let y2_dct = state.y2_dct
  let y2_q = state.y2_q
  let y2_dq = state.y2_dq
  let y_q_blocks = state.y_q_blocks
  let y_dq_blocks = state.y_dq_blocks
  let y_i4_q_blocks = state.y_i4_q_blocks
  let y_i4_bmodes = state.y_i4_bmodes
  let uv_q_blocks = state.uv_q_blocks
  let uv_dq_blocks = state.uv_dq_blocks
  let y1_nz = state.y1_nz
  let y_i4_nz = state.y_i4_nz
  let uv_nz = state.uv_nz
  let tok_buf = state.tok_buf
  let tok_stats = tok_buf.stats
  let mut tok_tokens = tok_buf.tokens
  let mut tok_cap = tok_tokens.length()

  let try_i4 = effort >= 2
  let mut skip_count = 0
  let qm18 : FixedArray[Int32] = [
    m_y1.iq_dc,
    m_y1.iq_ac,
    m_y1.bias_dc,
    m_y1.bias_ac,
    m_y1.q_dc,
    m_y1.q_ac,
    m_y2.iq_dc,
    m_y2.iq_ac,
    m_y2.bias_dc,
    m_y2.bias_ac,
    m_y2.q_dc,
    m_y2.q_ac,
    m_uv.iq_dc,
    m_uv.iq_ac,
    m_uv.bias_dc,
    m_uv.bias_ac,
    m_uv.q_dc,
    m_uv.q_ac,
  ]
  let mb_res : FixedArray[Int32] = FixedArray::make(4, 0)

  for mby in 0..<mb_h {
    left_nz.fill(0, start=0, end=9)
    for mbx in 0..<mb_w {
      let mb_idx = mby * mb_w + mbx
      if !direct_mode {
        if tok_buf.len + 25 * 320 > tok_cap {
          tok_buf.reserve(25 * 320)
          tok_tokens = tok_buf.tokens
          tok_cap = tok_tokens.length()
        }
        tok_buf.begin_mb()
      }
      @imp.vp8_encode_mb(
        mbx, mby, mb_w, try_i4, effort, lambda_i16, lambda_i4, y_in, u_in, v_in,
        y_stride, uv_stride, y_top, u_top, v_top, y_left, u_left, v_left, m_y1, m_y2,
        m_uv, qm18, y2_q, y_q_blocks, y_i4_q_blocks, uv_q_blocks, y1_nz, y_i4_nz,
        uv_nz, y_i4_bmodes, mb_res, y_work, y_best, y_i4_work, u_work, v_work, dct_tmp,
        dq_tmp, y_dc_in, y2_dct, y2_dq, y_dq_blocks, uv_dq_blocks,
      )
      let chosen_ymode = mb_res.unsafe_get(0)
      let best_uv_mode = mb_res.unsafe_get(1)
      let y2_nz = mb_res.unsafe_get(2)
      let y1_ac_mask = mb_res.unsafe_get(3)
      if chosen_ymode == B_PRED {
        for k in 0..<16 {
          state.mb_bmodes.unsafe_set(mb_idx * 16 + k, y_i4_bmodes.unsafe_get(k))
        }
      }
      state.mb_ymode.unsafe_set(mb_idx, chosen_ymode)
      state.mb_uvmode.unsafe_set(mb_idx, best_uv_mode)

      // --- Record or directly encode tokens & check if MB is completely skipped ---
      let tnz_off = mbx * 9
      if direct_mode {
        let mut uv_or = 0
        for k in 0..<8 {
          uv_or = uv_or | uv_nz.unsafe_get(k)
        }
        let mb_has_nz = if chosen_ymode != B_PRED {
          (y2_nz | y1_ac_mask | uv_or) != 0
        } else {
          let mut y4_or = 0
          for k in 0..<16 {
            y4_or = y4_or | y_i4_nz.unsafe_get(k)
          }
          (y4_or | uv_or) != 0
        }
        if !mb_has_nz {
          state.mb_skip.unsafe_set(mb_idx, true)
          skip_count += 1
          if chosen_ymode != B_PRED {
            top_nz.unsafe_set(tnz_off + 8, 0)
            left_nz.unsafe_set(8, 0)
          }
          for k in 0..<8 {
            top_nz.unsafe_set(tnz_off + k, 0)
            left_nz.unsafe_set(k, 0)
          }
        } else {
          state.mb_skip.unsafe_set(mb_idx, false)
          vp8_encode_mb_coeffs_direct(
            p1, pos_probs, chosen_ymode, y2_q, y2_nz, y_q_blocks, y1_nz, y_i4_q_blocks,
            y_i4_nz, uv_q_blocks, uv_nz, top_nz, left_nz, tnz_off,
          )
        }
      } else {
        let mut mb_has_nz = false
        if chosen_ymode != B_PRED {
          let cplx = top_nz.unsafe_get(tnz_off + 8) + left_nz.unsafe_get(8)
          let nz = tok_buf.record_block(
            tok_tokens, tok_stats, y2_q, 0, 1, 0, cplx, y2_nz,
          )
          if nz != 0 {
            mb_has_nz = true
          }
          top_nz.unsafe_set(tnz_off + 8, nz)
          left_nz.unsafe_set(8, nz)
          for by in 0..<4 {
            let mut lctx = left_nz.unsafe_get(by)
            for bx in 0..<4 {
              let i = by * 4 + bx
              let c = tok_buf.record_block(
                tok_tokens,
                tok_stats,
                y_q_blocks,
                i * 16,
                0,
                1,
                top_nz.unsafe_get(tnz_off + bx) + lctx,
                y1_nz.unsafe_get(i),
              )
              if c != 0 {
                mb_has_nz = true
              }
              lctx = c
              top_nz.unsafe_set(tnz_off + bx, c)
            }
            left_nz.unsafe_set(by, lctx)
          }
        } else {
          for by in 0..<4 {
            let mut lctx = left_nz.unsafe_get(by)
            for bx in 0..<4 {
              let i = by * 4 + bx
              let c = tok_buf.record_block(
                tok_tokens,
                tok_stats,
                y_i4_q_blocks,
                i * 16,
                3,
                0,
                top_nz.unsafe_get(tnz_off + bx) + lctx,
                y_i4_nz.unsafe_get(i),
              )
              if c != 0 {
                mb_has_nz = true
              }
              lctx = c
              top_nz.unsafe_set(tnz_off + bx, c)
            }
            left_nz.unsafe_set(by, lctx)
          }
        }
        for ch in 0..<2 {
          let t_base = tnz_off + 4 + ch * 2
          let l_base = 4 + ch * 2
          let blk_base = ch * 4
          for cy in 0..<2 {
            let mut lctx = left_nz.unsafe_get(l_base + cy)
            for cx in 0..<2 {
              let sub = cy * 2 + cx
              let blk_idx = blk_base + sub
              let c = tok_buf.record_block(
                tok_tokens,
                tok_stats,
                uv_q_blocks,
                blk_idx * 16,
                2,
                0,
                top_nz.unsafe_get(t_base + cx) + lctx,
                uv_nz.unsafe_get(blk_idx),
              )
              if c != 0 {
                mb_has_nz = true
              }
              lctx = c
              top_nz.unsafe_set(t_base + cx, c)
            }
            left_nz.unsafe_set(l_base + cy, lctx)
          }
        }
        let skipped = !mb_has_nz
        state.mb_skip.unsafe_set(mb_idx, skipped)
        if skipped {
          skip_count += 1
        }
      }
    }
  }
  if direct_mode {
    p1.finish()
  } else {
    tok_buf.end_mbs()
    tok_buf.finalize_probs()
    state.cached_probs.unsafe_blit(0, tok_buf.probs, 0, 1056)
    state.cached_updated.unsafe_blit(0, tok_buf.prob_updated, 0, 1056)
    state.has_cached_probs = true
    state.cached_quality = quality
  }

  // --- Encode Partition 0 ---
  let p0 = state.p0_enc
  p0.reset()
  p0.put_bits(0, 1) // color_space = 0
  p0.put_bits(0, 1) // pixel_type = 0
  p0.put_bits(0, 1) // segments_enabled = 0
  p0.put_bits(0, 1) // filter_type = 0 (normal)
  p0.put_bits(filter_level, 6)
  p0.put_bits(0, 3) // sharpness = 0
  p0.put_bits(0, 1) // lf_adj = 0
  p0.put_bits(0, 2) // 1 token partition
  p0.put_bits(base_q, 7)
  p0.put_optional_signed(false, 0, 4) // ydc_delta
  p0.put_optional_signed(false, 0, 4) // y2dc_delta
  p0.put_optional_signed(false, 0, 4) // y2ac_delta
  p0.put_optional_signed(false, 0, 4) // uvdc_delta
  p0.put_optional_signed(false, 0, 4) // uvac_delta
  p0.put_bits(0, 1) // refresh_entropy = 0

  if use_default_1pass {
    for i in 0..<1056 {
      p0.put_bit_0(coeff_update_probs.unsafe_get(i).to_int())
    }
  } else {
    let probs = if direct_mode { state.cached_probs } else { tok_buf.probs }
    let updated = if direct_mode {
      state.cached_updated
    } else {
      tok_buf.prob_updated
    }
    for i in 0..<1056 {
      let upd_p = coeff_update_probs.unsafe_get(i).to_int()
      if updated.unsafe_get(i) {
        p0.put_bit_1(upd_p)
        p0.put_bits(probs.unsafe_get(i), 8)
      } else {
        p0.put_bit_0(upd_p)
      }
    }
  }
  let prob_skip_false = clamp_int(
    ((mb_total - skip_count) * 256 + mb_total / 2) / mb_total,
    1,
    255,
  )
  let use_skip = skip_count > 0
  if use_skip {
    p0.put_bits(1, 1)
    p0.put_bits(prob_skip_false, 8)
  } else {
    p0.put_bits(0, 1)
  }

  top_bmode.fill(0, start=0, end=mb_w * 4)
  for mby in 0..<mb_h {
    left_bmode.fill(0, start=0, end=4)
    for mbx in 0..<mb_w {
      let mb_idx = mby * mb_w + mbx
      if use_skip {
        p0.put_bit(
          if state.mb_skip.unsafe_get(mb_idx) {
            1
          } else {
            0
          },
          prob_skip_false,
        )
      }
      let ym = state.mb_ymode.unsafe_get(mb_idx)
      vp8_write_ymode(p0, ym)
      if ym == B_PRED {
        let bmode_base = mb_idx * 16
        let top_base = mbx * 4
        for by in 0..<4 {
          let mut l_mode = left_bmode.unsafe_get(by)
          let row_base = bmode_base + by * 4
          for bx in 0..<4 {
            let t_mode = top_bmode.unsafe_get(top_base + bx)
            let bm = state.mb_bmodes.unsafe_get(row_base + bx)
            vp8_write_bmode(p0, (t_mode * 10 + l_mode) * 9, bm)
            l_mode = bm
            top_bmode.unsafe_set(top_base + bx, bm)
          }
          left_bmode.unsafe_set(by, l_mode)
        }
      } else {
        let bm = match ym {
          0 => B_DC_PRED
          1 => B_VE_PRED
          2 => B_HE_PRED
          _ => B_TM_PRED
        }
        for k in 0..<4 {
          left_bmode.unsafe_set(k, bm)
          top_bmode.unsafe_set(mbx * 4 + k, bm)
        }
      }
      let uvm = state.mb_uvmode.unsafe_get(mb_idx)
      vp8_write_uvmode(p0, uvm)
    }
  }
  p0.finish()

  // --- Encode Partition 1 (token stream) ---
  if !direct_mode {
    p1.reset()
    tok_buf.emit(p1, state.mb_skip)
    p1.finish()
  }

  // --- Assemble VP8 Frame into out_buf ---
  let p0_len = p0.buf.length()
  if p0_len > 524_287 {
    raise UnsupportedFeature
  }
  let p1_len = p1.buf.length()
  let out = state.out_buf
  out.clear()
  out.reserve(10 + p0_len + p1_len)
  let tag = ((p0_len << 5) | (1 << 4)).reinterpret_as_uint()
  out.write_uint24_le(tag)
  out.write_byte(b'\x9D')
  out.write_byte(b'\x01')
  out.write_byte(b'\x2A')
  out.write_uint16_le((w & 0x3FFF).to_uint16())
  out.write_uint16_le((h & 0x3FFF).to_uint16())
  out.write_fixedarray(p0.buf.raw_data(), 0, p0_len)
  out.write_fixedarray(p1.buf.raw_data(), 0, p1_len)
}
