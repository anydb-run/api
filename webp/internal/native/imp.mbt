///|
/// Native C/SIMD bindings and FFI wrappers for VP8 & VP8L DSP, bitstream, and lossless kernels.
#borrow(rgba, alpha)
extern "c" fn c_extract_alpha(
  rgba : FixedArray[Byte],
  total : Int32,
  alpha : FixedArray[Byte],
) -> Int32 = "webp_extract_alpha_c"

///|
#borrow(a, b)
extern "c" fn c_sse16x16(
  a : FixedArray[Byte],
  a_off : Int32,
  a_stride : Int32,
  b : FixedArray[Byte],
  b_off : Int32,
  b_stride : Int32,
) -> Int32 = "webp_sse16x16_c"

///|
#borrow(a, b)
extern "c" fn c_sse8x8(
  a : FixedArray[Byte],
  a_off : Int32,
  a_stride : Int32,
  b : FixedArray[Byte],
  b_off : Int32,
  b_stride : Int32,
) -> Int32 = "webp_sse8x8_c"

///|
#borrow(dst)
extern "c" fn c_pred16x16(
  mode : Int32,
  dst : FixedArray[Byte],
  off : Int32,
  stride : Int32,
  has_top : Int32,
  has_left : Int32,
) -> Unit = "webp_pred16x16_c"

///|
#borrow(dst)
extern "c" fn c_pred8x8(
  mode : Int32,
  dst : FixedArray[Byte],
  off : Int32,
  stride : Int32,
  has_top : Int32,
  has_left : Int32,
) -> Unit = "webp_pred8x8_c"

///|
#borrow(pixels)
extern "c" fn c_filter_v_edge(
  pixels : FixedArray[Byte],
  point : Int32,
  stride : Int32,
  count : Int32,
  is_mb_edge : Int32,
  hev_thresh : Int32,
  interior_limit : Int32,
  edge_limit : Int32,
) -> Unit = "webp_filter_v_edge_c"

///|
#borrow(pixels)
extern "c" fn c_filter_h_edge(
  pixels : FixedArray[Byte],
  point : Int32,
  stride : Int32,
  count : Int32,
  is_mb_edge : Int32,
  hev_thresh : Int32,
  interior_limit : Int32,
  edge_limit : Int32,
) -> Unit = "webp_filter_h_edge_c"

///|
#borrow(pixels)
extern "c" fn c_simple_filter_v_edge(
  pixels : FixedArray[Byte],
  point : Int32,
  stride : Int32,
  edge_limit : Int32,
) -> Unit = "webp_simple_filter_v_edge_c"

///|
#borrow(pixels)
extern "c" fn c_simple_filter_h_edge(
  pixels : FixedArray[Byte],
  point : Int32,
  stride : Int32,
  edge_limit : Int32,
) -> Unit = "webp_simple_filter_h_edge_c"

///|
#borrow(in_coeffs, sharpen, out_q, out_dq)
extern "c" fn c_quantize_block(
  in_coeffs : FixedArray[Int32],
  in_off : Int32,
  iq_dc : Int32,
  iq_ac : Int32,
  bias_dc : Int32,
  bias_ac : Int32,
  q_dc : Int32,
  q_ac : Int32,
  sharpen : FixedArray[Int32],
  out_q : FixedArray[Int32],
  q_off : Int32,
  out_dq : FixedArray[Int32],
  dq_off : Int32,
) -> Int32 = "webp_quantize_block_c"

///|
#borrow(src, ref_buf, out)
extern "c" fn c_fdct4x4(
  src : FixedArray[Byte],
  src_off : Int32,
  src_stride : Int32,
  ref_buf : FixedArray[Byte],
  ref_off : Int32,
  ref_stride : Int32,
  out : FixedArray[Int32],
  out_off : Int32,
) -> Unit = "webp_fdct4x4_c"

///|
#borrow(dst)
extern "c" fn c_idct4x4_dc_add(
  dc : Int32,
  dst : FixedArray[Byte],
  off : Int32,
  stride : Int32,
) -> Unit = "webp_idct4x4_dc_add_c"

///|
#borrow(coeffs, dst)
extern "c" fn c_idct4x4_add(
  coeffs : FixedArray[Int32],
  c_off : Int32,
  dst : FixedArray[Byte],
  dst_off : Int32,
  stride : Int32,
) -> Unit = "webp_idct4x4_add_c"

///|
#borrow(data, st_i32, st_u64, probs, out)
extern "c" fn c_vp8_read_coeffs(
  data : Bytes,
  end : Int32,
  st_i32 : FixedArray[Int32],
  st_u64 : FixedArray[UInt64],
  probs : FixedArray[Int32],
  plane_base : Int32,
  first : Int32,
  complexity : Int32,
  dq_dc : Int32,
  dq_ac : Int32,
  out : FixedArray[Int32],
  out_off : Int32,
) -> Int32 = "webp_vp8_read_coeffs_c"

///|
#borrow(pixels)
extern "c" fn c_vp8l_apply_subtract_green(
  pixels : FixedArray[UInt32],
  total : Int32,
) -> Unit = "webp_vp8l_apply_subtract_green_c"

///|
#borrow(pixels)
extern "c" fn c_vp8l_subtract_green_fwd(
  pixels : FixedArray[UInt32],
  total : Int32,
) -> Unit = "webp_vp8l_subtract_green_fwd_c"

///|
#borrow(pixels, tdata)
extern "c" fn c_vp8l_apply_cross_color(
  pixels : FixedArray[UInt32],
  width : Int32,
  height : Int32,
  bits : Int32,
  txsize : Int32,
  tdata : FixedArray[UInt32],
) -> Unit = "webp_vp8l_apply_cross_color_c"

///|
#borrow(pixels, tdata)
extern "c" fn c_vp8l_apply_predictor(
  pixels : FixedArray[UInt32],
  width : Int32,
  height : Int32,
  bits : Int32,
  txsize : Int32,
  tdata : FixedArray[UInt32],
) -> Unit = "webp_vp8l_apply_predictor_c"

///|
#borrow(pixels, out)
extern "c" fn c_vp8l_argb_to_out(
  pixels : FixedArray[UInt32],
  n : Int32,
  out : FixedArray[Byte],
  want_rgba : Int32,
) -> Unit = "webp_vp8l_argb_to_out_c"

///|
#borrow(src, argb)
extern "c" fn c_vp8l_rgb_to_argb(
  src : FixedArray[Byte],
  src_stride : Int32,
  is_rgba : Int32,
  width : Int32,
  height : Int32,
  argb : FixedArray[UInt32],
) -> Int32 = "webp_vp8l_rgb_to_argb_c"

///|
#borrow(src, costs)
extern "c" fn c_vp8l_eval_pred_tile_costs(
  src : FixedArray[UInt32],
  width : Int32,
  ys : Int32,
  y1 : Int32,
  xs : Int32,
  x1 : Int32,
  step : Int32,
  effort : Int32,
  costs : FixedArray[Int32],
) -> Unit = "webp_vp8l_eval_pred_tile_costs_c"

///|
#borrow(src, dst)
extern "c" fn c_vp8l_enc_pred_mode0_span(
  src : FixedArray[UInt32],
  dst : FixedArray[UInt32],
  row : Int32,
  x_start : Int32,
  block_end : Int32,
) -> Unit = "webp_vp8l_enc_pred_mode0_span_c"

///|
#borrow(src, dst)
extern "c" fn c_vp8l_enc_pred_mode1_span(
  src : FixedArray[UInt32],
  dst : FixedArray[UInt32],
  row : Int32,
  x_start : Int32,
  block_end : Int32,
) -> Unit = "webp_vp8l_enc_pred_mode1_span_c"

///|
#borrow(src, dst)
extern "c" fn c_vp8l_enc_pred_mode2_span(
  src : FixedArray[UInt32],
  dst : FixedArray[UInt32],
  row : Int32,
  prev : Int32,
  x_start : Int32,
  block_end : Int32,
) -> Unit = "webp_vp8l_enc_pred_mode2_span_c"

///|
#borrow(src, dst)
extern "c" fn c_vp8l_enc_pred_mode7_span(
  src : FixedArray[UInt32],
  dst : FixedArray[UInt32],
  row : Int32,
  prev : Int32,
  x_start : Int32,
  block_end : Int32,
) -> Unit = "webp_vp8l_enc_pred_mode7_span_c"

///|
#borrow(src, dst)
extern "c" fn c_vp8l_enc_pred_mode11_span(
  src : FixedArray[UInt32],
  dst : FixedArray[UInt32],
  row : Int32,
  prev : Int32,
  x_start : Int32,
  block_end : Int32,
) -> Unit = "webp_vp8l_enc_pred_mode11_span_c"

///|
#borrow(src, dst)
extern "c" fn c_vp8l_enc_pred_mode12_span(
  src : FixedArray[UInt32],
  dst : FixedArray[UInt32],
  row : Int32,
  prev : Int32,
  x_start : Int32,
  block_end : Int32,
) -> Unit = "webp_vp8l_enc_pred_mode12_span_c"

///|
#borrow(br_data, br_i32, br_u64, color_cache, pixels, tg_tbl, tr_tbl, tb_tbl, ta_tbl, td_tbl)
extern "c" fn c_vp8l_decode_single_group(
  br_data : Bytes,
  br_end : Int32,
  br_i32 : FixedArray[Int32],
  br_u64 : FixedArray[UInt64],
  cur_width : Int32,
  packed_total : Int32,
  use_color_cache : Int32,
  cache_shift : Int32,
  color_cache_size : Int32,
  color_cache : FixedArray[UInt32],
  pixels : FixedArray[UInt32],
  tg_tbl : FixedArray[Int32],
  tg_triv : Int32,
  tg_sym : Int32,
  tr_tbl : FixedArray[Int32],
  tr_triv : Int32,
  tr_sym : Int32,
  tb_tbl : FixedArray[Int32],
  tb_triv : Int32,
  tb_sym : Int32,
  ta_tbl : FixedArray[Int32],
  ta_triv : Int32,
  ta_sym : Int32,
  td_tbl : FixedArray[Int32],
  td_triv : Int32,
  td_sym : Int32,
) -> Int32 = "webp_vp8l_decode_single_group_c"

///|
#borrow(br_data, br_i32, br_u64, alpha, tg_tbl, td_tbl)
extern "c" fn c_vp8l_decode_alpha_fast(
  br_data : Bytes,
  br_end : Int32,
  br_i32 : FixedArray[Int32],
  br_u64 : FixedArray[UInt64],
  width : Int32,
  total : Int32,
  alpha : FixedArray[Byte],
  tg_tbl : FixedArray[Int32],
  tg_triv : Int32,
  tg_sym : Int32,
  td_tbl : FixedArray[Int32],
  td_triv : Int32,
  td_sym : Int32,
) -> Int32 = "webp_vp8l_decode_alpha_fast_c"

///|
#borrow(alpha)
extern "c" fn c_vp8l_apply_alpha_filter(
  alpha : FixedArray[Byte],
  width : Int32,
  height : Int32,
  filter : Int32,
) -> Unit = "webp_vp8l_apply_alpha_filter_c"

///|
#borrow(pixels, head, chain, color_cache, cache_valid, tok_sym, tok_val, tok_ds, tok_de, freq_g, freq_r, freq_b, freq_a, freq_d)
extern "c" fn c_vp8l_lz77_collect(
  pixels : FixedArray[UInt32],
  width : Int32,
  height : Int32,
  effort : Int32,
  use_cache : Int32,
  cache_bits : Int32,
  head : FixedArray[Int32],
  hbase : Int32,
  chain : FixedArray[Int32],
  color_cache : FixedArray[UInt32],
  cache_valid : FixedArray[Byte],
  tok_sym : FixedArray[Int32],
  tok_val : FixedArray[UInt32],
  tok_ds : FixedArray[Int32],
  tok_de : FixedArray[Int32],
  freq_g : FixedArray[Int32],
  freq_r : FixedArray[Int32],
  freq_b : FixedArray[Int32],
  freq_a : FixedArray[Int32],
  freq_d : FixedArray[Int32],
) -> Int32 = "webp_vp8l_lz77_collect_c"

///|
#borrow(y_cache, u_cache, v_cache, row_lf, lf_params)
extern "c" fn c_vp8_filter_mb_row(
  y_cache : FixedArray[Byte],
  u_cache : FixedArray[Byte],
  v_cache : FixedArray[Byte],
  row_lf : FixedArray[Int32],
  lf_params : FixedArray[Int32],
  mb_w : Int32,
  mby : Int32,
  y_stride : Int32,
  uv_stride : Int32,
  simple : Int32,
) -> Unit = "webp_vp8_filter_mb_row_c"

///|
#borrow(y_in, u_in, v_in, y_top, u_top, v_top, y_left, u_left, v_left, qm, y1_sharpen, zero_sharpen, y2_q, y_q_blocks, y_i4_q_blocks, uv_q_blocks, y1_nz, y_i4_nz, uv_nz, y_i4_bmodes, mb_res)
extern "c" fn c_vp8_encode_mb(
  mbx : Int32,
  mby : Int32,
  mb_w : Int32,
  try_i4 : Int32,
  effort : Int32,
  lambda_i16 : Int32,
  lambda_i4 : Int32,
  y_in : FixedArray[Byte],
  u_in : FixedArray[Byte],
  v_in : FixedArray[Byte],
  y_stride : Int32,
  uv_stride : Int32,
  y_top : FixedArray[Byte],
  y_top_len : Int32,
  u_top : FixedArray[Byte],
  v_top : FixedArray[Byte],
  y_left : FixedArray[Byte],
  u_left : FixedArray[Byte],
  v_left : FixedArray[Byte],
  qm : FixedArray[Int32],
  y1_sharpen : FixedArray[Int32],
  zero_sharpen : FixedArray[Int32],
  y2_q : FixedArray[Int32],
  y_q_blocks : FixedArray[Int32],
  y_i4_q_blocks : FixedArray[Int32],
  uv_q_blocks : FixedArray[Int32],
  y1_nz : FixedArray[Int32],
  y_i4_nz : FixedArray[Int32],
  uv_nz : FixedArray[Int32],
  y_i4_bmodes : FixedArray[Int32],
  mb_res : FixedArray[Int32],
) -> Unit = "webp_vp8_encode_mb_c"

///|
#borrow(data, st_i32, st_u64, probs, dq_params, top_nz, left_nz, bmodes, coeffs, y2_dc, y_cache, u_cache, v_cache)
extern "c" fn c_vp8_decode_mb(
  data : Bytes,
  end : Int32,
  st_i32 : FixedArray[Int32],
  st_u64 : FixedArray[UInt64],
  probs : FixedArray[Int32],
  dq_params : FixedArray[Int32],
  y_mode : Int32,
  uv_mode : Int32,
  coeffs_skipped : Int32,
  has_top : Int32,
  has_left : Int32,
  tnz_off : Int32,
  top_nz : FixedArray[Int32],
  left_nz : FixedArray[Int32],
  bmodes : FixedArray[Int32],
  coeffs : FixedArray[Int32],
  y2_dc : FixedArray[Int32],
  y_cache : FixedArray[Byte],
  y_base : Int32,
  y_stride : Int32,
  u_cache : FixedArray[Byte],
  v_cache : FixedArray[Byte],
  uv_base : Int32,
  uv_stride : Int32,
) -> Int32 = "webp_vp8_decode_mb_c"

///|
#borrow(src, dst, modes)
extern "c" fn c_vp8l_enc_apply_predictor(
  src : FixedArray[UInt32],
  dst : FixedArray[UInt32],
  width : Int32,
  height : Int32,
  bits : Int32,
  txsize : Int32,
  modes : FixedArray[UInt32],
) -> Unit = "webp_vp8l_enc_apply_predictor_c"

///|
#borrow(tok_sym, tok_val, tok_ds, tok_de, len_g, code_g, len_r, code_r, len_b, code_b, len_a, code_a, len_d, code_d, out_buf, st_i32, st_u64)
extern "c" fn c_vp8l_write_tokens(
  num_toks : Int32,
  tok_sym : FixedArray[Int32],
  tok_val : FixedArray[UInt32],
  tok_ds : FixedArray[Int32],
  tok_de : FixedArray[Int32],
  len_g : FixedArray[Int32],
  code_g : FixedArray[UInt32],
  len_r : FixedArray[Int32],
  code_r : FixedArray[UInt32],
  len_b : FixedArray[Int32],
  code_b : FixedArray[UInt32],
  len_a : FixedArray[Int32],
  code_a : FixedArray[UInt32],
  len_d : FixedArray[Int32],
  code_d : FixedArray[UInt32],
  out_buf : FixedArray[Byte],
  st_i32 : FixedArray[Int32],
  st_u64 : FixedArray[UInt64],
) -> Unit = "webp_vp8l_write_tokens_c"

///|
#borrow(br_data, br_i32, br_u64, color_cache, pixels, huff_image, tbl_flat, grp_meta)
extern "c" fn c_vp8l_decode_multi_group(
  br_data : Bytes,
  br_end : Int32,
  br_i32 : FixedArray[Int32],
  br_u64 : FixedArray[UInt64],
  cur_width : Int32,
  packed_total : Int32,
  use_color_cache : Int32,
  cache_shift : Int32,
  color_cache_size : Int32,
  color_cache : FixedArray[UInt32],
  pixels : FixedArray[UInt32],
  huffman_bits : Int32,
  huff_xsize : Int32,
  huff_image : FixedArray[UInt32],
  tbl_flat : FixedArray[Int32],
  grp_meta : FixedArray[Int32],
) -> Int32 = "webp_vp8l_decode_multi_group_c"

///|
#borrow(pixels, prev, res4)
extern "c" fn c_anim_diff_bbox_rgba(
  pixels : FixedArray[Byte],
  prev : FixedArray[Byte],
  w : Int32,
  h : Int32,
  res4 : FixedArray[Int32],
) -> Unit = "webp_anim_diff_bbox_rgba_c"

///|
#borrow(src, canvas)
extern "c" fn c_anim_blend_rect(
  src : FixedArray[Byte],
  canvas : FixedArray[Byte],
  cw : Int32,
  fx : Int32,
  fy : Int32,
  fw : Int32,
  fh : Int32,
  dst_is_rgba : Int32,
) -> Unit = "webp_anim_blend_rect_c"

///|
/// Extracts the alpha channel of RGBA `pixels` into `alpha` and reports whether any pixel is translucent.
#inline
pub fn extract_alpha_plane(
  rgba : FixedArray[Byte],
  total : Int32,
  alpha : FixedArray[Byte],
) -> Bool {
  c_extract_alpha(rgba, total, alpha) != 0
}

///|
/// Computes the sum of squared errors between two 16×16 blocks.
#inline
pub fn sse16x16(
  a : FixedArray[Byte],
  a_off : Int32,
  a_stride : Int32,
  b : FixedArray[Byte],
  b_off : Int32,
  b_stride : Int32,
) -> Int32 {
  c_sse16x16(a, a_off, a_stride, b, b_off, b_stride)
}

///|
/// Computes the sum of squared errors between two 8×8 blocks.
#inline
pub fn sse8x8(
  a : FixedArray[Byte],
  a_off : Int32,
  a_stride : Int32,
  b : FixedArray[Byte],
  b_off : Int32,
  b_stride : Int32,
) -> Int32 {
  c_sse8x8(a, a_off, a_stride, b, b_off, b_stride)
}

///|
/// Generates VP8 16×16 intra prediction block for `mode`.
#inline
pub fn pred16x16(
  mode : Int32,
  dst : FixedArray[Byte],
  off : Int32,
  stride : Int32,
  has_top : Bool,
  has_left : Bool,
) -> Unit {
  c_pred16x16(
    mode,
    dst,
    off,
    stride,
    if has_top {
      1
    } else {
      0
    },
    if has_left {
      1
    } else {
      0
    },
  )
}

///|
/// Generates VP8 8×8 chroma intra prediction block for `mode`.
#inline
pub fn pred8x8(
  mode : Int32,
  dst : FixedArray[Byte],
  off : Int32,
  stride : Int32,
  has_top : Bool,
  has_left : Bool,
) -> Unit {
  c_pred8x8(
    mode,
    dst,
    off,
    stride,
    if has_top {
      1
    } else {
      0
    },
    if has_left {
      1
    } else {
      0
    },
  )
}

///|
/// Applies the VP8 normal loop filter across a vertical edge.
#inline
pub fn filter_v_edge(
  pixels : FixedArray[Byte],
  point : Int32,
  stride : Int32,
  count : Int32,
  is_mb_edge : Bool,
  hev_thresh : Int32,
  interior_limit : Int32,
  edge_limit : Int32,
) -> Unit {
  c_filter_v_edge(
    pixels,
    point,
    stride,
    count,
    if is_mb_edge {
      1
    } else {
      0
    },
    hev_thresh,
    interior_limit,
    edge_limit,
  )
}

///|
/// Applies the VP8 normal loop filter across a horizontal edge.
#inline
pub fn filter_h_edge(
  pixels : FixedArray[Byte],
  point : Int32,
  stride : Int32,
  count : Int32,
  is_mb_edge : Bool,
  hev_thresh : Int32,
  interior_limit : Int32,
  edge_limit : Int32,
) -> Unit {
  c_filter_h_edge(
    pixels,
    point,
    stride,
    count,
    if is_mb_edge {
      1
    } else {
      0
    },
    hev_thresh,
    interior_limit,
    edge_limit,
  )
}

///|
/// Applies the VP8 simple loop filter across a vertical edge.
#inline
pub fn simple_filter_v_edge(
  pixels : FixedArray[Byte],
  point : Int32,
  stride : Int32,
  edge_limit : Int32,
) -> Unit {
  c_simple_filter_v_edge(pixels, point, stride, edge_limit)
}

///|
/// Applies the VP8 simple loop filter across a horizontal edge.
#inline
pub fn simple_filter_h_edge(
  pixels : FixedArray[Byte],
  point : Int32,
  stride : Int32,
  edge_limit : Int32,
) -> Unit {
  c_simple_filter_h_edge(pixels, point, stride, edge_limit)
}

///|
/// Quantizes a 4×4 DCT block and writes quantized and dequantized coefficients.
#inline
pub fn quantize_block(
  in_coeffs : FixedArray[Int32],
  in_off : Int32,
  m : @core.QuantMatrix,
  out_q : FixedArray[Int32],
  q_off : Int32,
  out_dq : FixedArray[Int32],
  dq_off : Int32,
) -> Int32 {
  c_quantize_block(
    in_coeffs,
    in_off,
    m.iq_dc,
    m.iq_ac,
    m.bias_dc,
    m.bias_ac,
    m.q_dc,
    m.q_ac,
    m.sharpen,
    out_q,
    q_off,
    out_dq,
    dq_off,
  )
}

///|
/// Computes the forward 4×4 DCT of `(src - ref_buf)`.
#inline
pub fn fdct4x4(
  src : FixedArray[Byte],
  src_off : Int32,
  src_stride : Int32,
  ref_buf : FixedArray[Byte],
  ref_off : Int32,
  ref_stride : Int32,
  out : FixedArray[Int32],
  out_off : Int32,
) -> Unit {
  c_fdct4x4(
    src, src_off, src_stride, ref_buf, ref_off, ref_stride, out, out_off,
  )
}

///|
/// Adds a DC-only inverse 4×4 DCT residual to `dst`.
#inline
pub fn idct4x4_dc_add(
  dc : Int32,
  dst : FixedArray[Byte],
  off : Int32,
  stride : Int32,
) -> Unit {
  c_idct4x4_dc_add(dc, dst, off, stride)
}

///|
/// Adds an inverse 4×4 DCT residual to `dst`.
#inline
pub fn idct4x4_add(
  coeffs : FixedArray[Int32],
  c_off : Int32,
  dst : FixedArray[Byte],
  dst_off : Int32,
  stride : Int32,
) -> Unit {
  c_idct4x4_add(coeffs, c_off, dst, dst_off, stride)
}

///|
let native_ffi_i32 : FixedArray[Int32] = FixedArray::make(4, 0)

///|
let native_ffi_u64 : FixedArray[UInt64] = FixedArray::make(1, 0UL)

///|
/// Decodes and dequantizes coefficients for one 4×4 VP8 block.
#inline
pub fn vp8_read_coeffs(
  dec : @core.BoolDecoder,
  probs : FixedArray[Int32],
  plane_base : Int32,
  first : Int32,
  complexity : Int32,
  dq_dc : Int32,
  dq_ac : Int32,
  out : FixedArray[Int32],
  out_off : Int32,
) -> Int32 {
  let st_i32 = native_ffi_i32
  let st_u64 = native_ffi_u64
  st_i32.unsafe_set(0, dec.pos)
  st_i32.unsafe_set(1, dec.range)
  st_i32.unsafe_set(2, dec.bits)
  st_i32.unsafe_set(3, if dec.eof { 1 } else { 0 })
  st_u64.unsafe_set(0, dec.value)
  let ret = c_vp8_read_coeffs(
    dec.data,
    dec.end,
    st_i32,
    st_u64,
    probs,
    plane_base,
    first,
    complexity,
    dq_dc,
    dq_ac,
    out,
    out_off,
  )
  dec.pos = st_i32.unsafe_get(0)
  dec.range = st_i32.unsafe_get(1)
  dec.bits = st_i32.unsafe_get(2)
  dec.eof = st_i32.unsafe_get(3) != 0
  dec.value = st_u64.unsafe_get(0)
  ret
}

///|
/// Applies inverse VP8L subtract-green across a span of ARGB pixels.
#inline
pub fn vp8l_apply_subtract_green_span(
  pixels : FixedArray[UInt32],
  total : Int32,
) -> Unit {
  c_vp8l_apply_subtract_green(pixels, total)
}

///|
/// Applies forward VP8L subtract-green across a span of ARGB pixels.
#inline
pub fn vp8l_apply_subtract_green_fwd_span(
  pixels : FixedArray[UInt32],
  total : Int32,
) -> Unit {
  c_vp8l_subtract_green_fwd(pixels, total)
}

///|
/// Applies the inverse VP8L cross-color transform in place across `pixels`.
#inline
pub fn vp8l_apply_cross_color(
  pixels : FixedArray[UInt32],
  width : Int32,
  height : Int32,
  bits : Int32,
  xsize : Int32,
  data : FixedArray[UInt32],
) -> Unit {
  c_vp8l_apply_cross_color(pixels, width, height, bits, xsize, data)
}

///|
/// Applies inverse VP8L predictor transforms across image rows.
#inline
pub fn vp8l_apply_predictor(
  pixels : FixedArray[UInt32],
  width : Int32,
  height : Int32,
  bits : Int32,
  xsize : Int32,
  data : FixedArray[UInt32],
) -> Unit {
  c_vp8l_apply_predictor(pixels, width, height, bits, xsize, data)
}

///|
/// Converts packed ARGB pixels into interleaved RGB or RGBA bytes.
#inline
pub fn vp8l_argb_to_out(
  pixels : FixedArray[UInt32],
  n : Int32,
  out : FixedArray[Byte],
  want_rgba : Bool,
) -> Unit {
  c_vp8l_argb_to_out(pixels, n, out, if want_rgba { 1 } else { 0 })
}

///|
/// Packs interleaved RGB or RGBA input rows into ARGB words.
#inline
pub fn vp8l_rgb_to_argb(
  pixels : FixedArray[Byte],
  src_stride : Int32,
  is_rgba : Bool,
  width : Int32,
  height : Int32,
  argb : FixedArray[UInt32],
) -> Bool {
  c_vp8l_rgb_to_argb(
    pixels,
    src_stride,
    if is_rgba {
      1
    } else {
      0
    },
    width,
    height,
    argb,
  ) !=
  0
}

///|
/// Accumulates VP8L spatial predictor mode bit-cost estimates over a tile.
#inline
pub fn vp8l_eval_pred_tile_costs(
  src : FixedArray[UInt32],
  width : Int32,
  ys : Int32,
  y1 : Int32,
  xs : Int32,
  x1 : Int32,
  step : Int32,
  effort : Int32,
  costs : FixedArray[Int32],
) -> Unit {
  c_vp8l_eval_pred_tile_costs(src, width, ys, y1, xs, x1, step, effort, costs)
}

///|
/// Computes forward VP8L predictor mode 0 residuals for `[start..end)`.
#inline
pub fn vp8l_enc_pred_mode0_span(
  src : FixedArray[UInt32],
  dst : FixedArray[UInt32],
  row : Int32,
  x_start : Int32,
  block_end : Int32,
) -> Unit {
  c_vp8l_enc_pred_mode0_span(src, dst, row, x_start, block_end)
}

///|
/// Computes forward VP8L predictor mode 1 residuals for `[start..end)`.
#inline
pub fn vp8l_enc_pred_mode1_span(
  src : FixedArray[UInt32],
  dst : FixedArray[UInt32],
  row : Int32,
  x_start : Int32,
  block_end : Int32,
) -> Unit {
  c_vp8l_enc_pred_mode1_span(src, dst, row, x_start, block_end)
}

///|
/// Computes forward VP8L predictor mode 2 residuals for `[start..end)`.
#inline
pub fn vp8l_enc_pred_mode2_span(
  src : FixedArray[UInt32],
  dst : FixedArray[UInt32],
  row : Int32,
  prev : Int32,
  x_start : Int32,
  block_end : Int32,
) -> Unit {
  c_vp8l_enc_pred_mode2_span(src, dst, row, prev, x_start, block_end)
}

///|
/// Computes forward VP8L predictor mode 7 residuals for `[start..end)`.
#inline
pub fn vp8l_enc_pred_mode7_span(
  src : FixedArray[UInt32],
  dst : FixedArray[UInt32],
  row : Int32,
  prev : Int32,
  x_start : Int32,
  block_end : Int32,
) -> Unit {
  c_vp8l_enc_pred_mode7_span(src, dst, row, prev, x_start, block_end)
}

///|
/// Computes forward VP8L predictor mode 11 residuals for `[start..end)`.
#inline
pub fn vp8l_enc_pred_mode11_span(
  src : FixedArray[UInt32],
  dst : FixedArray[UInt32],
  row : Int32,
  prev : Int32,
  x_start : Int32,
  block_end : Int32,
) -> Unit {
  c_vp8l_enc_pred_mode11_span(src, dst, row, prev, x_start, block_end)
}

///|
/// Computes forward VP8L predictor mode 12 residuals for `[start..end)`.
#inline
pub fn vp8l_enc_pred_mode12_span(
  src : FixedArray[UInt32],
  dst : FixedArray[UInt32],
  row : Int32,
  prev : Int32,
  x_start : Int32,
  block_end : Int32,
) -> Unit {
  c_vp8l_enc_pred_mode12_span(src, dst, row, prev, x_start, block_end)
}

///|
/// Decodes a single-Huffman-group VP8L pixel stream into `pixels`.
pub fn vp8l_decode_single_group(
  br : @core.Vp8lBitReader,
  cur_width : Int32,
  packed_total : Int32,
  use_color_cache : Bool,
  cache_shift : Int32,
  color_cache_size : Int32,
  color_cache : FixedArray[UInt32],
  pixels : FixedArray[UInt32],
  tbl_g : @core.HuffTable,
  tbl_r : @core.HuffTable,
  tbl_b : @core.HuffTable,
  tbl_a : @core.HuffTable,
  tbl_d : @core.HuffTable,
) -> Int32 {
  let br_i32 = native_ffi_i32
  let br_u64 = native_ffi_u64
  br_i32.unsafe_set(0, br.pos)
  br_i32.unsafe_set(1, br.bits)
  br_u64.unsafe_set(0, br.buf)
  let rc = c_vp8l_decode_single_group(
    br.data,
    br.end,
    br_i32,
    br_u64,
    cur_width,
    packed_total,
    if use_color_cache {
      1
    } else {
      0
    },
    cache_shift,
    color_cache_size,
    color_cache,
    pixels,
    tbl_g.table,
    if tbl_g.is_trivial {
      1
    } else {
      0
    },
    tbl_g.trivial_sym,
    tbl_r.table,
    if tbl_r.is_trivial {
      1
    } else {
      0
    },
    tbl_r.trivial_sym,
    tbl_b.table,
    if tbl_b.is_trivial {
      1
    } else {
      0
    },
    tbl_b.trivial_sym,
    tbl_a.table,
    if tbl_a.is_trivial {
      1
    } else {
      0
    },
    tbl_a.trivial_sym,
    tbl_d.table,
    if tbl_d.is_trivial {
      1
    } else {
      0
    },
    tbl_d.trivial_sym,
  )
  br.pos = br_i32.unsafe_get(0)
  br.bits = br_i32.unsafe_get(1)
  br.buf = br_u64.unsafe_get(0)
  rc
}

///|
/// Decodes a WebP ALPH sub-bitstream into `alpha`.
pub fn vp8l_decode_alpha_fast(
  br : @core.Vp8lBitReader,
  tbl_g : @core.HuffTable,
  tbl_d : @core.HuffTable,
  width : Int32,
  total : Int32,
  alpha : FixedArray[Byte],
) -> Int32 {
  let br_i32 = native_ffi_i32
  let br_u64 = native_ffi_u64
  br_i32.unsafe_set(0, br.pos)
  br_i32.unsafe_set(1, br.bits)
  br_u64.unsafe_set(0, br.buf)
  let rc = c_vp8l_decode_alpha_fast(
    br.data,
    br.end,
    br_i32,
    br_u64,
    width,
    total,
    alpha,
    tbl_g.table,
    if tbl_g.is_trivial {
      1
    } else {
      0
    },
    tbl_g.trivial_sym,
    tbl_d.table,
    if tbl_d.is_trivial {
      1
    } else {
      0
    },
    tbl_d.trivial_sym,
  )
  br.pos = br_i32.unsafe_get(0)
  br.bits = br_i32.unsafe_get(1)
  br.buf = br_u64.unsafe_get(0)
  rc
}

///|
/// Applies in-place ALPH predictor filtering to the decoded `alpha` plane.
#inline
pub fn vp8l_apply_alpha_filter(
  alpha : FixedArray[Byte],
  width : Int32,
  height : Int32,
  filter : Int32,
) -> Unit {
  c_vp8l_apply_alpha_filter(alpha, width, height, filter)
}

///|
/// Collects VP8L LZ77 matches, color-cache hits, and frequency histograms.
#inline
pub fn vp8l_lz77_collect(
  pixels : FixedArray[UInt32],
  width : Int32,
  height : Int32,
  effort : Int32,
  use_cache : Bool,
  cache_bits : Int32,
  head : FixedArray[Int32],
  hbase : Int32,
  chain : FixedArray[Int32],
  color_cache : FixedArray[UInt32],
  cache_valid : FixedArray[Byte],
  tok_sym : FixedArray[Int32],
  tok_val : FixedArray[UInt32],
  tok_ds : FixedArray[Int32],
  tok_de : FixedArray[Int32],
  freq_g : FixedArray[Int32],
  freq_r : FixedArray[Int32],
  freq_b : FixedArray[Int32],
  freq_a : FixedArray[Int32],
  freq_d : FixedArray[Int32],
) -> Int32 {
  c_vp8l_lz77_collect(
    pixels,
    width,
    height,
    effort,
    if use_cache {
      1
    } else {
      0
    },
    cache_bits,
    head,
    hbase,
    chain,
    color_cache,
    cache_valid,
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
}

///|
let native_zero_sharpen : FixedArray[Int32] = FixedArray::make(16, 0)

///|
/// Applies the VP8 loop filter across one macroblock row in `y_cache`, `u_cache`, and `v_cache`.
#inline
pub fn vp8_filter_mb_row(
  y_cache : FixedArray[Byte],
  u_cache : FixedArray[Byte],
  v_cache : FixedArray[Byte],
  row_lf : FixedArray[Int32],
  lf_params : FixedArray[Int32],
  mb_w : Int32,
  mby : Int32,
  y_stride : Int32,
  uv_stride : Int32,
  simple : Bool,
) -> Unit {
  c_vp8_filter_mb_row(
    y_cache,
    u_cache,
    v_cache,
    row_lf,
    lf_params,
    mb_w,
    mby,
    y_stride,
    uv_stride,
    if simple {
      1
    } else {
      0
    },
  )
}

///|
/// Encodes one VP8 macroblock using native C/SIMD kernels.
#inline
pub fn vp8_encode_mb(
  mbx : Int32,
  mby : Int32,
  mb_w : Int32,
  try_i4 : Bool,
  effort : Int32,
  lambda_i16 : Int32,
  lambda_i4 : Int32,
  y_in : FixedArray[Byte],
  u_in : FixedArray[Byte],
  v_in : FixedArray[Byte],
  y_stride : Int32,
  uv_stride : Int32,
  y_top : FixedArray[Byte],
  u_top : FixedArray[Byte],
  v_top : FixedArray[Byte],
  y_left : FixedArray[Byte],
  u_left : FixedArray[Byte],
  v_left : FixedArray[Byte],
  m_y1 : @core.QuantMatrix,
  _m_y2 : @core.QuantMatrix,
  _m_uv : @core.QuantMatrix,
  qm : FixedArray[Int32],
  y2_q : FixedArray[Int32],
  y_q_blocks : FixedArray[Int32],
  y_i4_q_blocks : FixedArray[Int32],
  uv_q_blocks : FixedArray[Int32],
  y1_nz : FixedArray[Int32],
  y_i4_nz : FixedArray[Int32],
  uv_nz : FixedArray[Int32],
  y_i4_bmodes : FixedArray[Int32],
  mb_res : FixedArray[Int32],
  _y_work : FixedArray[Byte],
  _y_best : FixedArray[Byte],
  _y_i4_work : FixedArray[Byte],
  _u_work : FixedArray[Byte],
  _v_work : FixedArray[Byte],
  _dct_tmp : FixedArray[Int32],
  _dq_tmp : FixedArray[Int32],
  _y_dc_in : FixedArray[Int32],
  _y2_dct : FixedArray[Int32],
  _y2_dq : FixedArray[Int32],
  _y_dq_blocks : FixedArray[Int32],
  _uv_dq_blocks : FixedArray[Int32],
) -> Unit {
  c_vp8_encode_mb(
    mbx,
    mby,
    mb_w,
    if try_i4 {
      1
    } else {
      0
    },
    effort,
    lambda_i16,
    lambda_i4,
    y_in,
    u_in,
    v_in,
    y_stride,
    uv_stride,
    y_top,
    y_top.length(),
    u_top,
    v_top,
    y_left,
    u_left,
    v_left,
    qm,
    m_y1.sharpen,
    native_zero_sharpen,
    y2_q,
    y_q_blocks,
    y_i4_q_blocks,
    uv_q_blocks,
    y1_nz,
    y_i4_nz,
    uv_nz,
    y_i4_bmodes,
    mb_res,
  )
}

///|
/// Decodes and reconstructs one VP8 macroblock, returning 1 if non-zero, 0 if skipped, or -1 on EOF.
#inline
pub fn vp8_decode_mb(
  dec : @core.BoolDecoder,
  probs : FixedArray[Int32],
  dq_params : FixedArray[Int32],
  y_mode : Int32,
  uv_mode : Int32,
  coeffs_skipped : Bool,
  has_top : Bool,
  has_left : Bool,
  tnz_off : Int32,
  top_nz : FixedArray[Int32],
  left_nz : FixedArray[Int32],
  bmodes : FixedArray[Int32],
  coeffs : FixedArray[Int32],
  y2_dc : FixedArray[Int32],
  y_cache : FixedArray[Byte],
  y_base : Int32,
  y_stride : Int32,
  u_cache : FixedArray[Byte],
  v_cache : FixedArray[Byte],
  uv_base : Int32,
  uv_stride : Int32,
) -> Int32 {
  let st_i32 = native_ffi_i32
  let st_u64 = native_ffi_u64
  st_i32.unsafe_set(0, dec.pos)
  st_i32.unsafe_set(1, dec.range)
  st_i32.unsafe_set(2, dec.bits)
  st_i32.unsafe_set(3, if dec.eof { 1 } else { 0 })
  st_u64.unsafe_set(0, dec.value)
  let rc = c_vp8_decode_mb(
    dec.data,
    dec.end,
    st_i32,
    st_u64,
    probs,
    dq_params,
    y_mode,
    uv_mode,
    if coeffs_skipped {
      1
    } else {
      0
    },
    if has_top {
      1
    } else {
      0
    },
    if has_left {
      1
    } else {
      0
    },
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
  dec.pos = st_i32.unsafe_get(0)
  dec.range = st_i32.unsafe_get(1)
  dec.bits = st_i32.unsafe_get(2)
  dec.eof = st_i32.unsafe_get(3) != 0
  dec.value = st_u64.unsafe_get(0)
  rc
}

///|
/// Applies forward VP8L spatial prediction across image rows.
#inline
pub fn vp8l_enc_apply_predictor(
  src : FixedArray[UInt32],
  dst : FixedArray[UInt32],
  width : Int32,
  height : Int32,
  bits : Int32,
  txsize : Int32,
  modes : FixedArray[UInt32],
) -> Unit {
  c_vp8l_enc_apply_predictor(src, dst, width, height, bits, txsize, modes)
}

///|
/// Serializes collected VP8L entropy tokens into pre-reserved `out_buf`, updating `st_i32` (`[out_pos, used]`) and `st_u64` (`[acc]`).
#inline
pub fn vp8l_write_tokens(
  num_toks : Int32,
  tok_sym : FixedArray[Int32],
  tok_val : FixedArray[UInt32],
  tok_ds : FixedArray[Int32],
  tok_de : FixedArray[Int32],
  len_g : FixedArray[Int32],
  code_g : FixedArray[UInt32],
  len_r : FixedArray[Int32],
  code_r : FixedArray[UInt32],
  len_b : FixedArray[Int32],
  code_b : FixedArray[UInt32],
  len_a : FixedArray[Int32],
  code_a : FixedArray[UInt32],
  len_d : FixedArray[Int32],
  code_d : FixedArray[UInt32],
  out_buf : FixedArray[Byte],
  st_i32 : FixedArray[Int32],
  st_u64 : FixedArray[UInt64],
) -> Unit {
  c_vp8l_write_tokens(
    num_toks, tok_sym, tok_val, tok_ds, tok_de, len_g, code_g, len_r, code_r, len_b,
    code_b, len_a, code_a, len_d, code_d, out_buf, st_i32, st_u64,
  )
}

///|
/// Decodes a multi-Huffman-group VP8L pixel stream into `pixels`. Returns 0 on success or an error code.
pub fn vp8l_decode_multi_group(
  br : @core.Vp8lBitReader,
  cur_width : Int32,
  packed_total : Int32,
  use_color_cache : Bool,
  cache_shift : Int32,
  color_cache_size : Int32,
  color_cache : FixedArray[UInt32],
  pixels : FixedArray[UInt32],
  huffman_bits : Int32,
  huff_xsize : Int32,
  huff_image : FixedArray[UInt32],
  tbl_flat : FixedArray[Int32],
  grp_meta : FixedArray[Int32],
) -> Int32 {
  let br_i32 = native_ffi_i32
  let br_u64 = native_ffi_u64
  br_i32.unsafe_set(0, br.pos)
  br_i32.unsafe_set(1, br.bits)
  br_u64.unsafe_set(0, br.buf)
  let rc = c_vp8l_decode_multi_group(
    br.data,
    br.end,
    br_i32,
    br_u64,
    cur_width,
    packed_total,
    if use_color_cache {
      1
    } else {
      0
    },
    cache_shift,
    color_cache_size,
    color_cache,
    pixels,
    huffman_bits,
    huff_xsize,
    huff_image,
    tbl_flat,
    grp_meta,
  )
  br.pos = br_i32.unsafe_get(0)
  br.bits = br_i32.unsafe_get(1)
  br.buf = br_u64.unsafe_get(0)
  rc
}

///|
/// Computes the even-aligned dirty RGBA bounding box relative to `prev`, updates `prev` in place, and writes `{fx, fy, fw, fh}` to `res4`.
#inline
pub fn anim_diff_bbox_rgba(
  pixels : FixedArray[Byte],
  prev : FixedArray[Byte],
  w : Int32,
  h : Int32,
  res4 : FixedArray[Int32],
) -> Unit {
  c_anim_diff_bbox_rgba(pixels, prev, w, h, res4)
}

///|
/// Alpha-blends a decoded RGBA subframe `src` (`fw`×`fh`) over `canvas` (`cw`) at `(fx, fy)`.
#inline
pub fn anim_blend_rect(
  src : FixedArray[Byte],
  canvas : FixedArray[Byte],
  cw : Int32,
  fx : Int32,
  fy : Int32,
  fw : Int32,
  fh : Int32,
  dst_is_rgba : Bool,
) -> Unit {
  c_anim_blend_rect(
    src,
    canvas,
    cw,
    fx,
    fy,
    fw,
    fh,
    if dst_is_rgba {
      1
    } else {
      0
    },
  )
}
