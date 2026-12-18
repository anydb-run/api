///|
/// Extracts the alpha channel of RGBA `pixels` into `alpha` and reports whether any pixel is translucent.
#inline
pub fn extract_alpha_plane(
  pixels : FixedArray[Byte],
  total : Int32,
  alpha : FixedArray[Byte],
) -> Bool {
  @portable.extract_alpha_plane(pixels, total, alpha)
}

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
  @portable.vp8_read_coeffs(
    dec, probs, plane_base, first, complexity, dq_dc, dq_ac, out, out_off,
  )
}

///|
/// Applies inverse VP8L predictor transforms across image rows.
#inline
pub fn vp8l_apply_predictor(
  pixels : FixedArray[UInt32],
  width : Int32,
  height : Int32,
  bits : Int32,
  txsize : Int32,
  tdata : FixedArray[UInt32],
) -> Unit {
  @portable.vp8l_apply_predictor_with(
    pixels, width, height, bits, txsize, tdata, vp8l_pred_mode0_span, vp8l_pred_mode1_span,
    vp8l_pred_mode2_span, vp8l_pred_mode3_span, vp8l_pred_mode4_span,
  )
}

///|
/// Applies the inverse VP8L cross-color transform in place across `pixels`.
#inline
pub fn vp8l_apply_cross_color(
  pixels : FixedArray[UInt32],
  width : Int32,
  height : Int32,
  bits : Int32,
  txsize : Int32,
  tdata : FixedArray[UInt32],
) -> Unit {
  @portable.vp8l_apply_cross_color(pixels, width, height, bits, txsize, tdata)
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
  @portable.vp8l_argb_to_out(pixels, n, out, want_rgba)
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
  @portable.vp8l_rgb_to_argb(pixels, src_stride, is_rgba, width, height, argb)
}

///|
/// Decodes a single-Huffman-group VP8L pixel stream into `pixels`.
#inline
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
  @portable.vp8l_decode_single_group(
    br, cur_width, packed_total, use_color_cache, cache_shift, color_cache_size,
    color_cache, pixels, tbl_g, tbl_r, tbl_b, tbl_a, tbl_d,
  )
}

///|
/// Decodes a WebP ALPH sub-bitstream into `alpha`.
#inline
pub fn vp8l_decode_alpha_fast(
  br : @core.Vp8lBitReader,
  tbl_g : @core.HuffTable,
  tbl_d : @core.HuffTable,
  width : Int32,
  total : Int32,
  alpha : FixedArray[Byte],
) -> Int32 {
  @portable.vp8l_decode_alpha_fast(br, tbl_g, tbl_d, width, total, alpha)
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
  @portable.vp8l_apply_alpha_filter(alpha, width, height, filter)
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
  @portable.vp8l_lz77_collect(
    pixels, width, height, effort, use_cache, cache_bits, head, hbase, chain, color_cache,
    cache_valid, tok_sym, tok_val, tok_ds, tok_de, freq_g, freq_r, freq_b, freq_a,
    freq_d,
  )
}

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
  @portable.vp8_filter_mb_row_with(
    y_cache, u_cache, v_cache, row_lf, lf_params, mb_w, mby, y_stride, uv_stride,
    simple, filter_h_edge, filter_v_edge, simple_filter_h_edge, simple_filter_v_edge,
  )
}

///|
/// Encodes one VP8 macroblock.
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
  m_y2 : @core.QuantMatrix,
  m_uv : @core.QuantMatrix,
  _qm : FixedArray[Int32],
  y2_q : FixedArray[Int32],
  y_q_blocks : FixedArray[Int32],
  y_i4_q_blocks : FixedArray[Int32],
  uv_q_blocks : FixedArray[Int32],
  y1_nz : FixedArray[Int32],
  y_i4_nz : FixedArray[Int32],
  uv_nz : FixedArray[Int32],
  y_i4_bmodes : FixedArray[Int32],
  mb_res : FixedArray[Int32],
  y_work : FixedArray[Byte],
  y_best : FixedArray[Byte],
  y_i4_work : FixedArray[Byte],
  u_work : FixedArray[Byte],
  v_work : FixedArray[Byte],
  dct_tmp : FixedArray[Int32],
  dq_tmp : FixedArray[Int32],
  y_dc_in : FixedArray[Int32],
  y2_dct : FixedArray[Int32],
  y2_dq : FixedArray[Int32],
  y_dq_blocks : FixedArray[Int32],
  uv_dq_blocks : FixedArray[Int32],
) -> Unit {
  @portable.vp8_encode_mb_with(
    mbx, mby, mb_w, try_i4, effort, lambda_i16, lambda_i4, y_in, u_in, v_in, y_stride,
    uv_stride, y_top, u_top, v_top, y_left, u_left, v_left, m_y1, m_y2, m_uv, y2_q,
    y_q_blocks, y_i4_q_blocks, uv_q_blocks, y1_nz, y_i4_nz, uv_nz, y_i4_bmodes, mb_res,
    y_work, y_best, y_i4_work, u_work, v_work, dct_tmp, dq_tmp, y_dc_in, y2_dct,
    y2_dq, y_dq_blocks, uv_dq_blocks, pred16x16, sse16x16, pred8x8, sse8x8, fdct4x4,
    quantize_block, idct4x4_add, idct4x4_dc_add,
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
  @portable.vp8_decode_mb_with(
    dec, probs, dq_params, y_mode, uv_mode, coeffs_skipped, has_top, has_left, tnz_off,
    top_nz, left_nz, bmodes, coeffs, y2_dc, y_cache, y_base, y_stride, u_cache, v_cache,
    uv_base, uv_stride, vp8_read_coeffs, pred16x16, pred8x8, idct4x4_add, idct4x4_dc_add,
  )
}

///|
/// Applies forward VP8L spatial prediction across image rows using V128 span callbacks.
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
  @portable.vp8l_enc_apply_predictor_with(
    src, dst, width, height, bits, txsize, modes, vp8l_enc_pred_mode0_span, vp8l_enc_pred_mode1_span,
    vp8l_enc_pred_mode2_span, vp8l_enc_pred_mode7_span, vp8l_enc_pred_mode11_span,
    vp8l_enc_pred_mode12_span,
  )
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
  @portable.vp8l_write_tokens(
    num_toks, tok_sym, tok_val, tok_ds, tok_de, len_g, code_g, len_r, code_r, len_b,
    code_b, len_a, code_a, len_d, code_d, out_buf, st_i32, st_u64,
  )
}

///|
/// Decodes a multi-Huffman-group VP8L pixel stream into `pixels`. Returns 0 on success or an error code.
#inline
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
  @portable.vp8l_decode_multi_group(
    br, cur_width, packed_total, use_color_cache, cache_shift, color_cache_size,
    color_cache, pixels, huffman_bits, huff_xsize, huff_image, tbl_flat, grp_meta,
  )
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
  @portable.anim_diff_bbox_rgba(pixels, prev, w, h, res4)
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
  @portable.anim_blend_rect(src, canvas, cw, fx, fy, fw, fh, dst_is_rgba)
}
