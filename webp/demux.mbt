// WebP RIFF/VP8X/ANIM/ANMF demuxer and stateful animation compositor

///|
#inline
fn bytes_read_u24_plus1(data : Bytes, off : Int32) -> Int32 {
  @buf.read_uint24_le(data, off) + 1
}

///|
/// Decodes one single-frame bitstream payload (`VP8 ` or optional `ALPH` + `VP8 `, or `VP8L`)
/// into `out_buf` (with `out_buf` resized inside `vp8_dec`/`vp8l_dec`), returning `(w, h, has_alpha)`.
fn copy_fixed_bytes(src : FixedArray[Byte], n : Int32) -> Bytes {
  if n <= 0 {
    return b""
  }
  let out = FixedArray::make(n, b'\x00')
  out.unsafe_blit(0, src, 0, n)
  out.unsafe_reinterpret_as_bytes()
}

///|
fn decode_sub_bitstream(
  get_vp8_dec : () -> Vp8DecState,
  get_vp8l_dec : () -> Vp8lDecState,
  data : Bytes,
  start : Int32,
  end : Int32,
  is_rgba : Bool,
  allow_rgb_opaque~ : Bool = false,
) -> (Int32, Int32, Bool, Bool, FixedArray[Byte]) raise WebpError {
  let mut alph_start = -1
  let mut alph_len = 0
  let mut vp8_start = -1
  let mut vp8_len = 0
  let mut vp8l_start = -1
  let mut vp8l_len = 0
  let mut pos = start
  while pos + 8 <= end {
    let fourcc = @buf.read_uint32_le(data, pos)
    let len_u = @buf.read_uint32_le(data, pos + 4)
    if len_u > 0x7FFF_FFFFU {
      raise InvalidHeader
    }
    let len = len_u.reinterpret_as_int()
    let payload_start = pos + 8
    if len > end - payload_start {
      raise TruncatedInput
    }
    if fourcc == FOURCC_ALPH {
      alph_start = payload_start
      alph_len = len
    } else if fourcc == FOURCC_VP8 {
      vp8_start = payload_start
      vp8_len = len
    } else if fourcc == FOURCC_VP8L {
      vp8l_start = payload_start
      vp8l_len = len
    }
    let after = payload_start + len
    let pad = len & 1
    pos = if pad != 0 && end - after >= 1 { after + 1 } else { after }
  }
  if vp8l_start >= 0 {
    let vp8l_dec = get_vp8l_dec()
    let (w, h, has_a) = vp8l_decode_frame(
      vp8l_dec, data, vp8l_start, vp8l_len, is_rgba,
    )
    return (w, h, has_a, is_rgba, vp8l_dec.out_buf)
  }
  if vp8_start >= 0 {
    let vp8_dec = get_vp8_dec()
    let out_is_rgba = if allow_rgb_opaque && alph_start < 0 {
      false
    } else {
      is_rgba
    }
    let (w, h) = vp8_decode_frame(
      vp8_dec, data, vp8_start, vp8_len, out_is_rgba,
    )
    let out = vp8_dec.out_buf
    if alph_start >= 0 {
      let alpha = vp8l_decode_alpha_chunk(
        vp8_dec, data, alph_start, alph_len, w, h,
      )
      if out_is_rgba {
        let total = w * h
        let mut i = 0
        while i + 4 <= total {
          let o = i * 4
          out.unsafe_set(o + 3, alpha.unsafe_get(i))
          out.unsafe_set(o + 7, alpha.unsafe_get(i + 1))
          out.unsafe_set(o + 11, alpha.unsafe_get(i + 2))
          out.unsafe_set(o + 15, alpha.unsafe_get(i + 3))
          i += 4
        }
        while i < total {
          out.unsafe_set(i * 4 + 3, alpha.unsafe_get(i))
          i += 1
        }
      }
      return (w, h, true, out_is_rgba, out)
    }
    return (w, h, false, out_is_rgba, out)
  }
  raise InvalidHeader
}

///|
/// Parsed container-level WebP demuxer providing static and animated frame metadata.
#unsafe_cycle_free
pub struct Demuxer {
  priv data : Bytes
  width : Int32
  height : Int32
  has_alpha : Bool
  is_animated : Bool
  loop_count : Int32
  bg_color : UInt32
  priv frames : Array[AnimFrameInfo]
}

///|
/// Parses a WebP RIFF container into a `Demuxer` without decoding pixel bitstreams.
pub fn Demuxer::Demuxer(data : BytesView) -> Demuxer raise WebpError {
  let raw = data.data()
  let base = data.start_offset()
  let riff_end = parse_riff_header(data)
  let chunks = scan_chunks(raw, base + 12, base + riff_end)
  if chunks.length() == 0 {
    raise InvalidHeader
  }
  let mut width = 0
  let mut height = 0
  let mut has_alpha = false
  let mut is_animated = false
  let mut loop_count = 0
  let mut bg_color = 0U
  let frames : Array[AnimFrameInfo] = []
  let first = chunks[0]
  if first.fourcc == FOURCC_VP8X {
    if first.len < 10 {
      raise InvalidHeader
    }
    let flags = @buf.read_uint32_le(raw, first.start)
    has_alpha = (flags & VP8X_ALPHA_FLAG) != 0U
    is_animated = (flags & VP8X_ANIM_FLAG) != 0U
    width = bytes_read_u24_plus1(raw, first.start + 4)
    height = bytes_read_u24_plus1(raw, first.start + 7)
    if width <= 0 || height <= 0 || width > 16384 || height > 16384 {
      raise InvalidDimensions
    }
    if is_animated {
      for i = 1; i < chunks.length(); i = i + 1 {
        let c = chunks[i]
        if c.fourcc == FOURCC_ANIM {
          if c.len < 6 {
            raise InvalidHeader
          }
          bg_color = @buf.read_uint32_le(raw, c.start)
          loop_count = @buf.read_uint16_le(raw, c.start + 4)
        } else if c.fourcc == FOURCC_ANMF {
          if c.len < 16 {
            raise InvalidHeader
          }
          let fx = @buf.read_uint24_le(raw, c.start) * 2
          let fy = @buf.read_uint24_le(raw, c.start + 3) * 2
          let fw = bytes_read_u24_plus1(raw, c.start + 6)
          let fh = bytes_read_u24_plus1(raw, c.start + 9)
          let dur = @buf.read_uint24_le(raw, c.start + 12)
          let f_flags = raw.unsafe_get(c.start + 15).to_int()
          let dispose_bg = (f_flags & 1) != 0
          let blend = (f_flags & 2) == 0
          if fx + fw > width || fy + fh > height {
            raise InvalidDimensions
          }
          frames.push({
            x: fx,
            y: fy,
            width: fw,
            height: fh,
            duration_ms: dur,
            blend,
            dispose_bg,
            bitstream: raw[c.start + 16:c.start + c.len],
          })
        }
      }
      if frames.length() == 0 {
        raise InvalidHeader
      }
    } else {
      // Static VP8X (e.g. ALPH + VP8 or VP8L)
      let mut s_start = -1
      let mut s_end = -1
      for i = 1; i < chunks.length(); i = i + 1 {
        let c = chunks[i]
        if c.fourcc == FOURCC_ALPH ||
          c.fourcc == FOURCC_VP8 ||
          c.fourcc == FOURCC_VP8L {
          if s_start < 0 {
            s_start = c.start - 8
          }
          s_end = c.start + c.len
        }
      }
      if s_start < 0 {
        raise InvalidHeader
      }
      frames.push({
        x: 0,
        y: 0,
        width,
        height,
        duration_ms: 0,
        blend: false,
        dispose_bg: false,
        bitstream: raw[s_start:s_end],
      })
    }
  } else if first.fourcc == FOURCC_VP8 {
    if first.len < 10 {
      raise TruncatedInput
    }
    if raw.unsafe_get(first.start + 3) != b'\x9d' ||
      raw.unsafe_get(first.start + 4) != b'\x01' ||
      raw.unsafe_get(first.start + 5) != b'\x2a' {
      raise InvalidHeader
    }
    width = @buf.read_uint16_le(raw, first.start + 6) & 0x3FFF
    height = @buf.read_uint16_le(raw, first.start + 8) & 0x3FFF
    if width <= 0 || height <= 0 || width > 16384 || height > 16384 {
      raise InvalidDimensions
    }
    frames.push({
      x: 0,
      y: 0,
      width,
      height,
      duration_ms: 0,
      blend: false,
      dispose_bg: false,
      bitstream: raw[first.start - 8:first.start + first.len],
    })
  } else if first.fourcc == FOURCC_VP8L {
    if first.len < 5 {
      raise TruncatedInput
    }
    if raw.unsafe_get(first.start) != b'\x2f' {
      raise InvalidHeader
    }
    let wbits = @buf.read_uint32_le(raw, first.start + 1)
    width = (wbits & 0x3FFFU).reinterpret_as_int() + 1
    height = ((wbits >> 14) & 0x3FFFU).reinterpret_as_int() + 1
    has_alpha = ((wbits >> 28) & 1U) != 0U
    frames.push({
      x: 0,
      y: 0,
      width,
      height,
      duration_ms: 0,
      blend: false,
      dispose_bg: false,
      bitstream: raw[first.start - 8:first.start + first.len],
    })
  } else {
    raise InvalidHeader
  }
  {
    data: raw,
    width,
    height,
    has_alpha,
    is_animated,
    loop_count,
    bg_color,
    frames,
  }
}

///|
/// Returns the number of frames in the WebP container.
pub fn Demuxer::frame_count(self : Demuxer) -> Int32 {
  self.frames.length()
}

///|
/// Returns container metadata and raw subchunk slice for frame `index`.
pub fn Demuxer::frame_info(
  self : Demuxer,
  index : Int32,
) -> AnimFrameInfo raise WebpError {
  if index < 0 || index >= self.frames.length() {
    raise InvalidConfig
  }
  self.frames[index]
}

///|
/// Decodes raw pixels of frame `index` without animation compositing.
pub fn Demuxer::decode_frame_pixels(
  self : Demuxer,
  index : Int32,
  layout : PixelLayout,
) -> DecodedImage raise WebpError {
  let info = self.frame_info(index)
  let is_rgba = match layout {
    Rgba8 => true
    Rgb8 => false
  }
  let mut vp8_dec_opt : Vp8DecState? = None
  let mut vp8l_dec_opt : Vp8lDecState? = None
  let get_vp8 = fn() -> Vp8DecState {
    match vp8_dec_opt {
      Some(s) => s
      None => {
        let s = Vp8DecState::new()
        vp8_dec_opt = Some(s)
        s
      }
    }
  }
  let get_vp8l = fn() -> Vp8lDecState {
    match vp8l_dec_opt {
      Some(s) => s
      None => {
        let s = Vp8lDecState::new()
        vp8l_dec_opt = Some(s)
        s
      }
    }
  }
  let bs = info.bitstream
  let bs_start = bs.start_offset()
  let (w, h, has_a, _, buf) = decode_sub_bitstream(
    get_vp8,
    get_vp8l,
    bs.data(),
    bs_start,
    bs_start + bs.length(),
    is_rgba,
  )
  let bpp = if is_rgba { 4 } else { 3 }
  {
    width: w,
    height: h,
    has_alpha: has_a,
    pixels: copy_fixed_bytes(buf, w * h * bpp),
  }
}

///|
/// Stateful animated WebP decoder that composites frames onto an internal canvas.
#unsafe_cycle_free
pub struct AnimDecoder {
  priv demux : Demuxer
  priv layout : PixelLayout
  priv canvas : FixedArray[Byte]
  priv mut vp8_dec : Vp8DecState?
  priv mut vp8l_dec : Vp8lDecState?
  priv mut index : Int32
}

///|
/// Creates an animated WebP decoder initialized before frame 0.
pub fn AnimDecoder::AnimDecoder(
  data : BytesView,
  layout~ : PixelLayout = Rgba8,
) -> AnimDecoder raise WebpError {
  let demux = Demuxer(data)
  let bpp = match layout {
    Rgba8 => 4
    Rgb8 => 3
  }
  let canvas_bytes = demux.width.to_int64() *
    demux.height.to_int64() *
    bpp.to_int64()
  if canvas_bytes <= 0L || canvas_bytes > 268_435_456L {
    raise InvalidDimensions
  }
  let canvas = FixedArray::make(canvas_bytes.to_int(), b'\x00')
  let dec : AnimDecoder = {
    demux,
    layout,
    canvas,
    vp8_dec: None,
    vp8l_dec: None,
    index: 0,
  }
  dec.reset()
  dec
}

///|
/// Returns the canvas width in pixels.
pub fn AnimDecoder::width(self : AnimDecoder) -> Int32 {
  self.demux.width
}

///|
/// Returns the canvas height in pixels.
pub fn AnimDecoder::height(self : AnimDecoder) -> Int32 {
  self.demux.height
}

///|
/// Returns the total number of frames in the animation.
pub fn AnimDecoder::frame_count(self : AnimDecoder) -> Int32 {
  self.demux.frame_count()
}

///|
/// Returns the animation loop count (`0` means infinite).
pub fn AnimDecoder::loop_count(self : AnimDecoder) -> Int32 {
  self.demux.loop_count
}

///|
fn AnimDecoder::fill_rect_bg(
  self : AnimDecoder,
  x0 : Int32,
  y0 : Int32,
  rw : Int32,
  rh : Int32,
) -> Unit {
  let bg = self.demux.bg_color
  let bg_b = (bg & 0xffU).to_byte()
  let bg_g = ((bg >> 8) & 0xffU).to_byte()
  let bg_r = ((bg >> 16) & 0xffU).to_byte()
  let bg_a = (bg >> 24).to_byte()
  let cw = self.demux.width
  let c = self.canvas
  match self.layout {
    Rgba8 =>
      for y = y0; y < y0 + rh; y = y + 1 {
        let row = y * cw
        for x = x0; x < x0 + rw; x = x + 1 {
          let o = (row + x) * 4
          c.unsafe_set(o, bg_r)
          c.unsafe_set(o + 1, bg_g)
          c.unsafe_set(o + 2, bg_b)
          c.unsafe_set(o + 3, bg_a)
        }
      }
    Rgb8 =>
      for y = y0; y < y0 + rh; y = y + 1 {
        let row = y * cw
        for x = x0; x < x0 + rw; x = x + 1 {
          let o = (row + x) * 3
          c.unsafe_set(o, bg_r)
          c.unsafe_set(o + 1, bg_g)
          c.unsafe_set(o + 2, bg_b)
        }
      }
  }
}

///|
/// Resets the decoder canvas and rewinds to frame 0.
pub fn AnimDecoder::reset(self : AnimDecoder) -> Unit {
  self.index = 0
  self.fill_rect_bg(0, 0, self.demux.width, self.demux.height)
}

///|
/// Decodes and composites the next animation frame, returning `None` after the last frame.
pub fn AnimDecoder::next_frame(
  self : AnimDecoder,
) -> DecodedFrame? raise WebpError {
  let nframes = self.demux.frame_count()
  if self.index >= nframes {
    return None
  }
  // Handle previous frame disposal before compositing current frame
  if self.index > 0 {
    let prev = self.demux.frames[self.index - 1]
    if prev.dispose_bg {
      self.fill_rect_bg(prev.x, prev.y, prev.width, prev.height)
    }
  }
  let info = self.demux.frames[self.index]
  let is_rgba = match self.layout {
    Rgba8 => true
    Rgb8 => false
  }
  let decode_rgba = is_rgba || info.blend
  // Decode frame subchunks directly from container `data` without extra slice copy
  let bs_start = info.bitstream.start_offset()
  let bs_end = bs_start + info.bitstream.length()
  let get_vp8 = fn() -> Vp8DecState {
    match self.vp8_dec {
      Some(s) => s
      None => {
        let s = Vp8DecState::new()
        self.vp8_dec = Some(s)
        s
      }
    }
  }
  let get_vp8l = fn() -> Vp8lDecState {
    match self.vp8l_dec {
      Some(s) => s
      None => {
        let s = Vp8lDecState::new()
        self.vp8l_dec = Some(s)
        s
      }
    }
  }
  let (fw, fh, has_a, out_is_rgba, src) = decode_sub_bitstream(
    get_vp8,
    get_vp8l,
    self.demux.data,
    bs_start,
    bs_end,
    decode_rgba,
    allow_rgb_opaque=!is_rgba && info.blend,
  )
  if fw != info.width || fh != info.height {
    raise InvalidDimensions
  }
  let cw = self.demux.width
  let fx = info.x
  let fy = info.y
  let c = self.canvas
  if is_rgba {
    if !info.blend {
      for r = 0; r < fh; r = r + 1 {
        c.unsafe_blit(((fy + r) * cw + fx) * 4, src, r * fw * 4, fw * 4)
      }
    } else {
      @imp.anim_blend_rect(src, c, cw, fx, fy, fw, fh, true)
    }
  } else if !out_is_rgba {
    for r = 0; r < fh; r = r + 1 {
      c.unsafe_blit(((fy + r) * cw + fx) * 3, src, r * fw * 3, fw * 3)
    }
  } else if !has_a {
    for r = 0; r < fh; r = r + 1 {
      let mut so = r * fw * 4
      let mut do_ = ((fy + r) * cw + fx) * 3
      for _ in 0..<fw {
        c.unsafe_set(do_, src.unsafe_get(so))
        c.unsafe_set(do_ + 1, src.unsafe_get(so + 1))
        c.unsafe_set(do_ + 2, src.unsafe_get(so + 2))
        so += 4
        do_ += 3
      }
    }
  } else {
    @imp.anim_blend_rect(src, c, cw, fx, fy, fw, fh, false)
  }
  self.index += 1
  let bpp = if is_rgba { 4 } else { 3 }
  let snapshot = copy_fixed_bytes(c, cw * self.demux.height * bpp)
  Some({ duration_ms: info.duration_ms, pixels: snapshot, })
}
