///|
const FOURCC_RIFF : UInt32 = 0x46464952U // "RIFF"

///|
const FOURCC_WEBP : UInt32 = 0x50424557U // "WEBP"

///|
const FOURCC_VP8 : UInt32 = 0x20385056U // "VP8 "

///|
const FOURCC_VP8L : UInt32 = 0x4C385056U // "VP8L"

///|
const FOURCC_VP8X : UInt32 = 0x58385056U // "VP8X"

///|
const FOURCC_ALPH : UInt32 = 0x48504C41U // "ALPH"

///|
const FOURCC_ANIM : UInt32 = 0x4D494E41U // "ANIM"

///|
const FOURCC_ANMF : UInt32 = 0x464D4E41U // "ANMF"

///|
const VP8X_ANIM_FLAG : UInt32 = 0x02U

///|
const VP8X_ALPHA_FLAG : UInt32 = 0x10U

///|
fn write_single_chunk_webp(fourcc : UInt32, payload : @buf.ByteBuf) -> Bytes {
  let payload_len = payload.length()
  let pad = payload_len & 1
  let total = 12 + 8 + payload_len + pad
  let riff_size = (4 + 8 + payload_len + pad).reinterpret_as_uint()
  let out = FixedArray::make(total, b'\x00')
  out.unsafe_write_uint32_le(0, FOURCC_RIFF)
  out.unsafe_write_uint32_le(4, riff_size)
  out.unsafe_write_uint32_le(8, FOURCC_WEBP)
  out.unsafe_write_uint32_le(12, fourcc)
  out.unsafe_write_uint32_le(16, payload_len.reinterpret_as_uint())
  if payload_len > 0 {
    out.unsafe_blit(20, payload.raw_data(), 0, payload_len)
  }
  out.unsafe_reinterpret_as_bytes()
}

///|
fn write_vp8x_alpha_webp(
  width : Int32,
  height : Int32,
  alpha_payload : @buf.ByteBuf,
  vp8_payload : @buf.ByteBuf,
) -> Bytes {
  let a_len = alpha_payload.length()
  let a_pad = a_len & 1
  let v_len = vp8_payload.length()
  let v_pad = v_len & 1
  let total = 12 + 18 + 8 + a_len + a_pad + 8 + v_len + v_pad
  let riff_size = (total - 8).reinterpret_as_uint()
  let out = FixedArray::make(total, b'\x00')
  out.unsafe_write_uint32_le(0, FOURCC_RIFF)
  out.unsafe_write_uint32_le(4, riff_size)
  out.unsafe_write_uint32_le(8, FOURCC_WEBP)
  // VP8X chunk (10 bytes payload)
  out.unsafe_write_uint32_le(12, FOURCC_VP8X)
  out.unsafe_write_uint32_le(16, 10U)
  out.unsafe_write_uint32_le(20, VP8X_ALPHA_FLAG)
  let wm1 = (width - 1).reinterpret_as_uint()
  let hm1 = (height - 1).reinterpret_as_uint()
  out.unsafe_set(24, wm1.to_byte())
  out.unsafe_set(25, (wm1 >> 8).to_byte())
  out.unsafe_set(26, (wm1 >> 16).to_byte())
  out.unsafe_set(27, hm1.to_byte())
  out.unsafe_set(28, (hm1 >> 8).to_byte())
  out.unsafe_set(29, (hm1 >> 16).to_byte())
  // ALPH chunk
  out.unsafe_write_uint32_le(30, FOURCC_ALPH)
  out.unsafe_write_uint32_le(34, a_len.reinterpret_as_uint())
  if a_len > 0 {
    out.unsafe_blit(38, alpha_payload.raw_data(), 0, a_len)
  }
  // VP8 chunk
  let v_off = 38 + a_len + a_pad
  out.unsafe_write_uint32_le(v_off, FOURCC_VP8)
  out.unsafe_write_uint32_le(v_off + 4, v_len.reinterpret_as_uint())
  if v_len > 0 {
    out.unsafe_blit(v_off + 8, vp8_payload.raw_data(), 0, v_len)
  }
  out.unsafe_reinterpret_as_bytes()
}

///|
/// Validates RIFF/WEBP header and returns the end offset relative to `data` start.
fn parse_riff_header(data : BytesView) -> Int32 raise WebpError {
  if data.length() < 12 {
    raise TruncatedInput
  }
  if @buf.read_uint32_le(data, 0) != FOURCC_RIFF ||
    @buf.read_uint32_le(data, 8) != FOURCC_WEBP {
    raise InvalidHeader
  }
  let riff_size = @buf.read_uint32_le(data, 4).reinterpret_as_int()
  if riff_size < 4 {
    raise InvalidHeader
  }
  if riff_size > data.length() - 8 {
    raise TruncatedInput
  }
  8 + riff_size
}

///|
#unsafe_cycle_free
priv struct ParsedChunk {
  fourcc : UInt32
  start : Int32
  len : Int32
}

///|
/// Iterates top-level chunks in a RIFF/WEBP container starting at `offset = 12`.
fn scan_chunks(
  data : Bytes,
  start : Int32,
  end : Int32,
) -> Array[ParsedChunk] raise WebpError {
  let chunks : Array[ParsedChunk] = []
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
    chunks.push({ fourcc, start: payload_start, len, })
    let after = payload_start + len
    let pad = len & 1
    pos = if pad != 0 && end - after >= 1 { after + 1 } else { after }
  }
  chunks
}
