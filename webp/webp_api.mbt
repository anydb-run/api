///|
// Top-level static WebP encode & decode APIs

///|
const MAX_SCRATCH_RETAIN_BYTES : Int32 = 4_194_304

///|
#unsafe_cycle_free
priv struct SharedWebpScratch {
  mut vp8_enc : Vp8EncState?
  mut vp8l_enc : Vp8lEncState?
  mut vp8_dec : Vp8DecState?
  mut vp8l_dec : Vp8lDecState?
  mut alpha_plane : FixedArray[Byte]
  mut input_buf : FixedArray[Byte]
}

///|
let shared_webp_scratch : SharedWebpScratch = {
  vp8_enc: None,
  vp8l_enc: None,
  vp8_dec: None,
  vp8l_dec: None,
  alpha_plane: [],
  input_buf: [],
}

///|
fn get_shared_vp8_enc() -> Vp8EncState {
  match shared_webp_scratch.vp8_enc {
    Some(s) => s
    None => {
      let s = Vp8EncState::new()
      shared_webp_scratch.vp8_enc = Some(s)
      s
    }
  }
}

///|
fn get_shared_vp8l_enc() -> Vp8lEncState {
  match shared_webp_scratch.vp8l_enc {
    Some(s) => s
    None => {
      let s = Vp8lEncState::new()
      shared_webp_scratch.vp8l_enc = Some(s)
      s
    }
  }
}

///|
fn get_shared_vp8_dec() -> Vp8DecState {
  match shared_webp_scratch.vp8_dec {
    Some(s) => s
    None => {
      let s = Vp8DecState::new()
      shared_webp_scratch.vp8_dec = Some(s)
      s
    }
  }
}

///|
fn get_shared_vp8l_dec() -> Vp8lDecState {
  match shared_webp_scratch.vp8l_dec {
    Some(s) => s
    None => {
      let s = Vp8lDecState::new()
      shared_webp_scratch.vp8l_dec = Some(s)
      s
    }
  }
}

///|
fn shrink_shared_scratch_if_huge() -> Unit {
  if shared_webp_scratch.alpha_plane.length() > MAX_SCRATCH_RETAIN_BYTES {
    shared_webp_scratch.alpha_plane = []
  }
  if shared_webp_scratch.input_buf.length() > MAX_SCRATCH_RETAIN_BYTES {
    shared_webp_scratch.input_buf = []
  }
  if shared_webp_scratch.vp8_enc is Some(enc) &&
    enc.out_buf.capacity() > MAX_SCRATCH_RETAIN_BYTES {
    shared_webp_scratch.vp8_enc = None
  }
  if shared_webp_scratch.vp8l_enc is Some(lenc) &&
    (
      lenc.bw.buf.capacity() > MAX_SCRATCH_RETAIN_BYTES ||
      lenc.argb.length() > 1_048_576
    ) {
    shared_webp_scratch.vp8l_enc = None
  }
  if shared_webp_scratch.vp8_dec is Some(dec) &&
    dec.out_buf.length() > MAX_SCRATCH_RETAIN_BYTES {
    shared_webp_scratch.vp8_dec = None
  }
  if shared_webp_scratch.vp8l_dec is Some(ldec) &&
    ldec.out_buf.length() > MAX_SCRATCH_RETAIN_BYTES {
    shared_webp_scratch.vp8l_dec = None
  }
}

///|
fn borrow_input_buf(pixels : BytesView, need : Int32) -> FixedArray[Byte] {
  if shared_webp_scratch.input_buf.length() < need {
    shared_webp_scratch.input_buf = FixedArray::make(need, b'\x00')
  }
  let buf = shared_webp_scratch.input_buf
  buf.blit_from_bytes(0, pixels.data(), pixels.start_offset(), need)
  buf
}

///|
fn validate_image_input(
  buf_len : Int32,
  width : Int32,
  height : Int32,
  bpp : Int32,
  config : EncodeConfig,
) -> Unit raise WebpError {
  let max_dim = if config.lossless { 16384 } else { 16383 }
  if width <= 0 || height <= 0 || width > max_dim || height > max_dim {
    raise InvalidDimensions
  }
  config.validate()
  if buf_len.to_int64() < width.to_int64() * height.to_int64() * bpp.to_int64() {
    raise TruncatedInput
  }
}

///|
/// Encodes a tightly packed `RGB8` `FixedArray[Byte]` image into a WebP bitstream.
pub fn encode_rgb_fixedarray(
  pixels : FixedArray[Byte],
  width : Int32,
  height : Int32,
  config~ : EncodeConfig = EncodeConfig::lossy(),
) -> Bytes raise WebpError {
  validate_image_input(pixels.length(), width, height, 3, config)
  if config.lossless {
    let enc = get_shared_vp8l_enc()
    vp8l_encode_image(
      enc,
      pixels,
      width * 3,
      false,
      width,
      height,
      config.effort,
    )
    let out = write_single_chunk_webp(FOURCC_VP8L, enc.bw.buf)
    shrink_shared_scratch_if_huge()
    out
  } else {
    let enc = get_shared_vp8_enc()
    vp8_encode_frame(
      enc,
      pixels,
      width * 3,
      false,
      width,
      height,
      config.quality,
      config.effort,
    )
    let out = write_single_chunk_webp(FOURCC_VP8, enc.out_buf)
    shrink_shared_scratch_if_huge()
    out
  }
}

///|
/// Encodes a tightly packed `RGBA8` `FixedArray[Byte]` image into a WebP bitstream.
/// Uses `VP8L` when `config.lossless` is true, or `VP8X + ALPH + VP8` when alpha is non-opaque.
pub fn encode_rgba_fixedarray(
  pixels : FixedArray[Byte],
  width : Int32,
  height : Int32,
  config~ : EncodeConfig = EncodeConfig::lossy(),
) -> Bytes raise WebpError {
  validate_image_input(pixels.length(), width, height, 4, config)
  if config.lossless {
    let enc = get_shared_vp8l_enc()
    vp8l_encode_image(
      enc,
      pixels,
      width * 4,
      true,
      width,
      height,
      config.effort,
    )
    let out = write_single_chunk_webp(FOURCC_VP8L, enc.bw.buf)
    shrink_shared_scratch_if_huge()
    out
  } else {
    let total = width * height
    if shared_webp_scratch.alpha_plane.length() < total {
      shared_webp_scratch.alpha_plane = FixedArray::make(total, b'\xff')
    }
    let alpha = shared_webp_scratch.alpha_plane
    let has_alpha = @imp.extract_alpha_plane(pixels, total, alpha)
    let enc = get_shared_vp8_enc()
    vp8_encode_frame(
      enc,
      pixels,
      width * 4,
      true,
      width,
      height,
      config.quality,
      config.effort,
    )
    let out = if has_alpha {
      let lenc = get_shared_vp8l_enc()
      let ap = vp8l_encode_alpha_plane(
        lenc,
        alpha,
        width,
        height,
        config.effort,
      )
      write_vp8x_alpha_webp(width, height, ap, enc.out_buf)
    } else {
      write_single_chunk_webp(FOURCC_VP8, enc.out_buf)
    }
    shrink_shared_scratch_if_huge()
    out
  }
}

///|
/// Encodes tightly packed `RGB8` `BytesView` into a static WebP image.
pub fn encode_rgb(
  pixels : BytesView,
  width : Int32,
  height : Int32,
  config~ : EncodeConfig = EncodeConfig::lossy(),
) -> Bytes raise WebpError {
  validate_image_input(pixels.length(), width, height, 3, config)
  let need = width * height * 3
  let buf = borrow_input_buf(pixels, need)
  encode_rgb_fixedarray(buf, width, height, config~)
}

///|
/// Encodes tightly packed `RGBA8` `BytesView` into a static WebP image.
pub fn encode_rgba(
  pixels : BytesView,
  width : Int32,
  height : Int32,
  config~ : EncodeConfig = EncodeConfig::lossy(),
) -> Bytes raise WebpError {
  validate_image_input(pixels.length(), width, height, 4, config)
  let need = width * height * 4
  let buf = borrow_input_buf(pixels, need)
  encode_rgba_fixedarray(buf, width, height, config~)
}

///|
/// Decodes any static or animated WebP file (decoding frame 0 for animations)
/// into the requested `PixelLayout`.
pub fn decode(
  data : BytesView,
  layout~ : PixelLayout = Rgba8,
) -> DecodedImage raise WebpError {
  let demux = Demuxer(data)
  let is_rgba = match layout {
    Rgba8 => true
    Rgb8 => false
  }
  let info = demux.frame_info(0)
  let bs_start = info.bitstream.start_offset()
  let bs_end = bs_start + info.bitstream.length()
  let (w, h, has_a, _, buf) = decode_sub_bitstream(
    get_shared_vp8_dec,
    get_shared_vp8l_dec,
    demux.data,
    bs_start,
    bs_end,
    is_rgba,
  )
  let bpp = if is_rgba { 4 } else { 3 }
  let res : DecodedImage = {
    width: w,
    height: h,
    has_alpha: has_a || demux.has_alpha,
    pixels: copy_fixed_bytes(buf, w * h * bpp),
  }
  shrink_shared_scratch_if_huge()
  res
}

///|
/// Decodes a WebP image into tightly packed `RGB8` pixels.
pub fn decode_rgb(data : BytesView) -> DecodedImage raise WebpError {
  decode(data, layout=Rgb8)
}

///|
/// Decodes a WebP image into tightly packed `RGBA8` pixels.
pub fn decode_rgba(data : BytesView) -> DecodedImage raise WebpError {
  decode(data, layout=Rgba8)
}
