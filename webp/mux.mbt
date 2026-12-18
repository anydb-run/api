// Animated WebP muxer (VP8X + ANIM + ANMF)

///|
/// Stateful animated WebP encoder supporting VP8 lossy and VP8L lossless frames,
/// dirty-rectangle cropping (`minimize_size`), and zero-copy `FixedArray[Byte]` input.
#unsafe_cycle_free
pub struct AnimEncoder {
  priv width : Int32
  priv height : Int32
  priv loop_count : Int32
  priv bg_color : UInt32
  priv minimize_size : Bool
  priv config : EncodeConfig
  priv vp8_enc : Vp8EncState?
  priv mut vp8l_enc : Vp8lEncState?
  priv out : @buf.ByteBuf
  priv mut has_alpha : Bool
  priv mut frame_count : Int32
  priv prev_canvas : FixedArray[Byte]
  priv mut alpha_plane : FixedArray[Byte]
  priv mut crop_buf : FixedArray[Byte]
}

///|
/// Header size before the first `ANMF` chunk: RIFF (12) + VP8X (18) + ANIM (14) = 44.
const ANIM_HEADER_SIZE : Int32 = 44

///|
/// Creates a new animated WebP encoder for the given canvas size and configuration.
pub fn AnimEncoder::AnimEncoder(
  width : Int32,
  height : Int32,
  loop_count~ : Int32 = 0,
  bg_color~ : UInt32 = 0U,
  minimize_size~ : Bool = true,
  config~ : EncodeConfig = EncodeConfig::lossy(),
) -> AnimEncoder raise WebpError {
  config.validate()
  let max_dim = if config.lossless { 16384 } else { 16383 }
  if width <= 0 || height <= 0 || width > max_dim || height > max_dim {
    raise InvalidDimensions
  }
  if loop_count < 0 || loop_count > 65535 {
    raise InvalidConfig
  }
  let canvas_bytes = if minimize_size { width * height * 4 } else { 0 }
  {
    width,
    height,
    loop_count,
    bg_color,
    minimize_size,
    config,
    vp8_enc: if config.lossless {
      None
    } else {
      Some(Vp8EncState::new())
    },
    vp8l_enc: if config.lossless {
      Some(Vp8lEncState::new())
    } else {
      None
    },
    out: alloc_anim_out(),
    has_alpha: false,
    frame_count: 0,
    prev_canvas: FixedArray::make(canvas_bytes, b'\x00'),
    alpha_plane: [],
    crop_buf: [],
  }
}

///|
fn AnimEncoder::get_vp8l_enc(self : AnimEncoder) -> Vp8lEncState {
  match self.vp8l_enc {
    Some(s) => s
    None => {
      let s = Vp8lEncState::new()
      self.vp8l_enc = Some(s)
      s
    }
  }
}

///|
fn AnimEncoder::encode_subframe(
  self : AnimEncoder,
  src : FixedArray[Byte],
  src_stride : Int32,
  is_rgba : Bool,
  fx : Int32,
  fy : Int32,
  fw : Int32,
  fh : Int32,
  duration_ms : Int32,
  blend : Bool,
  crop_inplace : Bool,
) -> Unit raise WebpError {
  let bpp = if is_rgba { 4 } else { 3 }
  // Encode frame payload directly
  let need_crop = fx != 0 || fy != 0 || fw != self.width
  let frame_pix = if need_crop && crop_inplace {
    let crop_stride = fw * bpp
    let need_bytes = crop_stride * fh
    if self.crop_buf.length() < need_bytes {
      self.crop_buf = FixedArray::make(need_bytes, b'\x00')
    }
    let cb = self.crop_buf
    for r = 0; r < fh; r = r + 1 {
      cb.unsafe_blit(
        r * crop_stride,
        src,
        (fy + r) * src_stride + fx * bpp,
        crop_stride,
      )
    }
    cb
  } else {
    src
  }
  let frame_stride = if need_crop && crop_inplace {
    fw * bpp
  } else {
    src_stride
  }
  let out = self.out
  let anmf_pos = write_anmf_head(out, fx, fy, fw, fh, duration_ms, blend)
  if self.config.lossless {
    let lenc = self.get_vp8l_enc()
    vp8l_encode_image(
      lenc,
      frame_pix,
      frame_stride,
      is_rgba,
      fw,
      fh,
      self.config.effort,
    )
    let pl = lenc.bw.buf
    let plen = pl.length()
    let pl_data = pl.raw_data()
    write_padded_chunk(out, FOURCC_VP8L, pl_data, plen)
    if plen >= 5 && (pl_data.unsafe_get(4).to_int() & 0x10) != 0 {
      self.has_alpha = true
    }
  } else {
    let mut frame_has_alpha = false
    if is_rgba {
      let total_px = fw * fh
      if self.alpha_plane.length() < total_px {
        self.alpha_plane = FixedArray::make(total_px, b'\xff')
      }
      let ap = self.alpha_plane
      if frame_stride == fw * 4 {
        frame_has_alpha = @imp.extract_alpha_plane(frame_pix, total_px, ap)
      } else {
        let mut alpha_and = 0xff
        let mut di = 0
        for r = 0; r < fh; r = r + 1 {
          let mut so = r * frame_stride + 3
          let end_di = di + fw
          while di < end_di {
            let a = frame_pix.unsafe_get(so)
            ap.unsafe_set(di, a)
            alpha_and = alpha_and & a.to_int()
            so += 4
            di += 1
          }
        }
        frame_has_alpha = alpha_and != 0xff
      }
    }
    if frame_has_alpha {
      self.has_alpha = true
      let ap_buf = vp8l_encode_alpha_plane(
        self.get_vp8l_enc(),
        self.alpha_plane,
        fw,
        fh,
        self.config.effort,
      )
      write_padded_chunk(out, FOURCC_ALPH, ap_buf.raw_data(), ap_buf.length())
    }
    let vp8_enc = self.vp8_enc.unwrap()
    vp8_encode_frame(
      vp8_enc,
      frame_pix,
      frame_stride,
      is_rgba,
      fw,
      fh,
      self.config.quality,
      self.config.effort,
      reuse_probs=self.frame_count > 0 && self.config.effort <= 1,
    )
    let vp8_buf = vp8_enc.out_buf
    write_padded_chunk(out, FOURCC_VP8, vp8_buf.raw_data(), vp8_buf.length())
  }
  patch_anmf_size(out, anmf_pos)
  self.frame_count += 1
}

///|
fn alloc_anim_out() -> @buf.ByteBuf {
  let out = @buf.ByteBuf(capacity=16384)
  for _ in 0..<ANIM_HEADER_SIZE {
    out.write_byte(b'\x00')
  }
  out
}

///|
fn write_anmf_head(
  out : @buf.ByteBuf,
  fx : Int32,
  fy : Int32,
  fw : Int32,
  fh : Int32,
  duration_ms : Int32,
  blend : Bool,
) -> Int32 {
  let anmf_pos = out.length()
  out.write_uint32_le(FOURCC_ANMF)
  out.write_uint32_le(0U)
  out.write_uint24_le((fx >> 1).reinterpret_as_uint())
  out.write_uint24_le((fy >> 1).reinterpret_as_uint())
  out.write_uint24_le((fw - 1).reinterpret_as_uint())
  out.write_uint24_le((fh - 1).reinterpret_as_uint())
  out.write_uint24_le(duration_ms.reinterpret_as_uint())
  let flags : Byte = if blend { b'\x00' } else { b'\x02' }
  out.write_byte(flags)
  anmf_pos
}

///|
fn write_padded_chunk(
  out : @buf.ByteBuf,
  fourcc : UInt32,
  src : FixedArray[Byte],
  len : Int32,
) -> Unit {
  out.write_uint32_le(fourcc)
  out.write_uint32_le(len.reinterpret_as_uint())
  out.write_fixedarray(src, 0, len)
  if (len & 1) != 0 {
    out.write_byte(b'\x00')
  }
}

///|
fn patch_anmf_size(out : @buf.ByteBuf, anmf_pos : Int32) -> Unit {
  let anmf_payload_len = out.length() - (anmf_pos + 8)
  out.patch_uint32_le(anmf_pos + 4, anmf_payload_len.reinterpret_as_uint())
}

///|
fn write_anim_header(
  out : @buf.ByteBuf,
  width : Int32,
  height : Int32,
  loop_count : Int32,
  bg_color : UInt32,
  has_alpha : Bool,
) -> Bytes {
  let d = out.raw_data()
  let total_len = out.length()
  // Write RIFF header at offset 0
  d.unsafe_write_uint32_le(0, FOURCC_RIFF)
  d.unsafe_write_uint32_le(4, (total_len - 8).reinterpret_as_uint())
  d.unsafe_write_uint32_le(8, FOURCC_WEBP)
  // Write VP8X chunk at offset 12
  d.unsafe_write_uint32_le(12, FOURCC_VP8X)
  d.unsafe_write_uint32_le(16, 10U)
  let vp8x_flags = VP8X_ANIM_FLAG |
    (if has_alpha { VP8X_ALPHA_FLAG } else { 0U })
  d.unsafe_write_uint32_le(20, vp8x_flags)
  let wm1 = (width - 1).reinterpret_as_uint()
  let hm1 = (height - 1).reinterpret_as_uint()
  d.unsafe_set(24, wm1.to_byte())
  d.unsafe_set(25, (wm1 >> 8).to_byte())
  d.unsafe_set(26, (wm1 >> 16).to_byte())
  d.unsafe_set(27, hm1.to_byte())
  d.unsafe_set(28, (hm1 >> 8).to_byte())
  d.unsafe_set(29, (hm1 >> 16).to_byte())
  // Write ANIM chunk at offset 30
  d.unsafe_write_uint32_le(30, FOURCC_ANIM)
  d.unsafe_write_uint32_le(34, 6U)
  d.unsafe_write_uint32_le(38, bg_color)
  d.unsafe_write_uint16_le(42, loop_count.to_uint16())
  out.to_bytes()
}

///|
/// Appends one animation frame from a `FixedArray[Byte]` buffer without extra input copies.
pub fn AnimEncoder::add_frame_fixedarray(
  self : AnimEncoder,
  pixels : FixedArray[Byte],
  layout : PixelLayout,
  duration_ms : Int32,
) -> Unit raise WebpError {
  if duration_ms < 0 || duration_ms > 0x00FF_FFFF {
    raise InvalidConfig
  }
  let w = self.width
  let h = self.height
  let is_rgba = match layout {
    Rgba8 => true
    Rgb8 => false
  }
  let bpp = if is_rgba { 4 } else { 3 }
  let expected_len = w * h * bpp
  if pixels.length() < expected_len {
    raise TruncatedInput
  }
  let stride = w * bpp
  if !self.minimize_size {
    self.encode_subframe(
      pixels, stride, is_rgba, 0, 0, w, h, duration_ms, false, false,
    )
    return
  }
  let prev = self.prev_canvas
  if self.frame_count == 0 {
    if is_rgba {
      prev.unsafe_blit(0, pixels, 0, w * h * 4)
    } else {
      let total = w * h
      for i = 0; i < total; i = i + 1 {
        let s = i * 3
        let d = i * 4
        prev.unsafe_set(d, pixels.unsafe_get(s))
        prev.unsafe_set(d + 1, pixels.unsafe_get(s + 1))
        prev.unsafe_set(d + 2, pixels.unsafe_get(s + 2))
        prev.unsafe_set(d + 3, b'\xff')
      }
    }
    self.encode_subframe(
      pixels, stride, is_rgba, 0, 0, w, h, duration_ms, false, false,
    )
    return
  }
  // Compute minimal bounding box of modified pixels relative to prev_canvas
  if is_rgba {
    let res4 : FixedArray[Int32] = FixedArray::make(4, 0)
    @imp.anim_diff_bbox_rgba(pixels, prev, w, h, res4)
    let fw = res4.unsafe_get(2)
    if fw > 0 {
      self.encode_subframe(
        pixels,
        stride,
        true,
        res4.unsafe_get(0),
        res4.unsafe_get(1),
        fw,
        res4.unsafe_get(3),
        duration_ms,
        false,
        true,
      )
    } else {
      // Identical frame: emit 1x1 non-blended patch preserving duration
      self.encode_subframe(
        pixels, stride, true, 0, 0, 1, 1, duration_ms, false, true,
      )
    }
  } else {
    let mut min_x = w
    let mut min_y = h
    let mut max_x = -1
    let mut max_y = -1
    let s_stride = w * 3
    let d_stride = w * 4
    for y = 0; y < h; y = y + 1 {
      let srow = y * s_stride
      let drow = y * d_stride
      let mut row_diff = false
      let mut so = srow
      let mut do_ = drow
      for x = 0; x < min_x; x = x + 1 {
        let d = (pixels.unsafe_get(so).to_int() ^ prev.unsafe_get(do_).to_int()) |
          (
            pixels.unsafe_get(so + 1).to_int() ^
            prev.unsafe_get(do_ + 1).to_int()
          ) |
          (
            pixels.unsafe_get(so + 2).to_int() ^
            prev.unsafe_get(do_ + 2).to_int()
          ) |
          (prev.unsafe_get(do_ + 3).to_int() ^ 0xff)
        if d != 0 {
          min_x = x
          if x > max_x {
            max_x = x
          }
          row_diff = true
          break
        }
        so += 3
        do_ += 4
      }
      if max_x < 0 {
        continue
      }
      let mut rx = w - 1
      let mut rso = srow + rx * 3
      let mut rdo = drow + rx * 4
      while rx > max_x {
        let d = (
            pixels.unsafe_get(rso).to_int() ^ prev.unsafe_get(rdo).to_int()
          ) |
          (
            pixels.unsafe_get(rso + 1).to_int() ^
            prev.unsafe_get(rdo + 1).to_int()
          ) |
          (
            pixels.unsafe_get(rso + 2).to_int() ^
            prev.unsafe_get(rdo + 2).to_int()
          ) |
          (prev.unsafe_get(rdo + 3).to_int() ^ 0xff)
        if d != 0 {
          max_x = rx
          row_diff = true
          break
        }
        rx -= 1
        rso -= 3
        rdo -= 4
      }
      if !row_diff {
        let mut mso = srow + min_x * 3
        let mut mdo = drow + min_x * 4
        for x = min_x; x <= max_x; x = x + 1 {
          let d = (
              pixels.unsafe_get(mso).to_int() ^ prev.unsafe_get(mdo).to_int()
            ) |
            (
              pixels.unsafe_get(mso + 1).to_int() ^
              prev.unsafe_get(mdo + 1).to_int()
            ) |
            (
              pixels.unsafe_get(mso + 2).to_int() ^
              prev.unsafe_get(mdo + 2).to_int()
            ) |
            (prev.unsafe_get(mdo + 3).to_int() ^ 0xff)
          if d != 0 {
            row_diff = true
            break
          }
          mso += 3
          mdo += 4
        }
      }
      if row_diff {
        if y < min_y {
          min_y = y
        }
        max_y = y
      }
    }
    if max_x >= 0 {
      let fx = min_x & -2
      let fy = min_y & -2
      let fw = max_x - fx + 1
      let fh = max_y - fy + 1
      for y = fy; y < fy + fh; y = y + 1 {
        let srow = y * w * 3
        let drow = y * w * 4
        for x = fx; x < fx + fw; x = x + 1 {
          let so = srow + x * 3
          let do_ = drow + x * 4
          prev.unsafe_set(do_, pixels.unsafe_get(so))
          prev.unsafe_set(do_ + 1, pixels.unsafe_get(so + 1))
          prev.unsafe_set(do_ + 2, pixels.unsafe_get(so + 2))
          prev.unsafe_set(do_ + 3, b'\xff')
        }
      }
      self.encode_subframe(
        pixels, stride, false, fx, fy, fw, fh, duration_ms, false, true,
      )
    } else {
      self.encode_subframe(
        pixels, stride, false, 0, 0, 1, 1, duration_ms, false, true,
      )
    }
  }
}

///|
/// Appends one animation frame from a `BytesView` buffer.
pub fn AnimEncoder::add_frame(
  self : AnimEncoder,
  pixels : BytesView,
  layout : PixelLayout,
  duration_ms : Int32,
) -> Unit raise WebpError {
  let bpp = match layout {
    Rgba8 => 4
    Rgb8 => 3
  }
  let need = self.width * self.height * bpp
  if pixels.length() < need {
    raise TruncatedInput
  }
  let tmp = FixedArray::make(need, b'\x00')
  tmp.blit_from_bytes(0, pixels.data(), pixels.start_offset(), need)
  self.add_frame_fixedarray(tmp, layout, duration_ms)
}

///|
/// Finalizes the RIFF/VP8X/ANIM container headers and returns the complete animated WebP bytes.
pub fn AnimEncoder::finalize(self : AnimEncoder) -> Bytes raise WebpError {
  if self.frame_count == 0 {
    raise InvalidConfig
  }
  write_anim_header(
    self.out,
    self.width,
    self.height,
    self.loop_count,
    self.bg_color,
    self.has_alpha,
  )
}

///|
/// Lightweight lossy-only animated WebP encoder for opaque RGB8 frames.
/// Avoids allocating or linking VP8L lossless, alpha, and dirty-rect state.
#unsafe_cycle_free
pub struct Vp8AnimEncoder {
  priv width : Int32
  priv height : Int32
  priv loop_count : Int32
  priv bg_color : UInt32
  priv quality : Int32
  priv effort : Int32
  priv vp8_enc : Vp8EncState
  priv out : @buf.ByteBuf
  priv mut frame_count : Int32
}

///|
/// Creates a lossy-only RGB8 animated WebP encoder.
pub fn Vp8AnimEncoder::Vp8AnimEncoder(
  width : Int32,
  height : Int32,
  quality~ : Int32 = 75,
  effort~ : Int32 = 1,
  loop_count~ : Int32 = 0,
  bg_color~ : UInt32 = 0U,
) -> Vp8AnimEncoder raise WebpError {
  if quality < 0 ||
    quality > 100 ||
    effort < 0 ||
    effort > 6 ||
    loop_count < 0 ||
    loop_count > 65535 {
    raise InvalidConfig
  }
  if width <= 0 || height <= 0 || width > 16383 || height > 16383 {
    raise InvalidDimensions
  }
  {
    width,
    height,
    loop_count,
    bg_color,
    quality,
    effort,
    vp8_enc: Vp8EncState::new(),
    out: alloc_anim_out(),
    frame_count: 0,
  }
}

///|
/// Appends one opaque RGB8 frame from a `FixedArray[Byte]` buffer.
pub fn Vp8AnimEncoder::add_frame_rgb_fixedarray(
  self : Vp8AnimEncoder,
  pixels : FixedArray[Byte],
  duration_ms : Int32,
) -> Unit raise WebpError {
  if duration_ms < 0 || duration_ms > 0x00FF_FFFF {
    raise InvalidConfig
  }
  let w = self.width
  let h = self.height
  let stride = w * 3
  if pixels.length() < stride * h {
    raise TruncatedInput
  }
  let out = self.out
  let anmf_pos = write_anmf_head(out, 0, 0, w, h, duration_ms, false)
  vp8_encode_frame(
    self.vp8_enc,
    pixels,
    stride,
    false,
    w,
    h,
    self.quality,
    self.effort,
    reuse_probs=self.frame_count > 0 && self.effort <= 1,
  )
  let vp8_buf = self.vp8_enc.out_buf
  write_padded_chunk(out, FOURCC_VP8, vp8_buf.raw_data(), vp8_buf.length())
  patch_anmf_size(out, anmf_pos)
  self.frame_count += 1
}

///|
/// Finalizes the RIFF/VP8X/ANIM container headers and returns the animated WebP bytes.
pub fn Vp8AnimEncoder::finalize(self : Vp8AnimEncoder) -> Bytes raise WebpError {
  if self.frame_count == 0 {
    raise InvalidConfig
  }
  write_anim_header(
    self.out,
    self.width,
    self.height,
    self.loop_count,
    self.bg_color,
    false,
  )
}
