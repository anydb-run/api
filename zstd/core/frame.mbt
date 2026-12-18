///|
/// Parsed RFC 8878 §3.1.1.1 Zstandard frame header metadata.
#derive(Eq, Debug)
pub(all) struct FrameHeader {
  window_size : Int64
  content_size : Int64?
  has_checksum : Bool
  single_segment : Bool
  header_len : Int32
  dict_id : UInt32
}

///|
fn read_le16(src : BytesView, off : Int32) -> UInt32 {
  src.unsafe_get(off).to_uint() | (src.unsafe_get(off + 1).to_uint() << 8)
}

///|
fn read_le32(src : BytesView, off : Int32) -> UInt32 {
  src.unsafe_get(off).to_uint() |
  (src.unsafe_get(off + 1).to_uint() << 8) |
  (src.unsafe_get(off + 2).to_uint() << 16) |
  (src.unsafe_get(off + 3).to_uint() << 24)
}

///|
fn read_le64(src : BytesView, off : Int32) -> Int64 {
  let lo = read_le32(src, off).to_int64() & 0xFFFFFFFFL
  let hi = read_le32(src, off + 4).to_int64() & 0xFFFFFFFFL
  lo | (hi << 32)
}

///|
/// Parses an RFC 8878 Zstandard frame header starting at `src[0]`.
pub fn parse_frame_header(src : BytesView) -> FrameHeader raise ZstdError {
  if src.length() < 5 {
    raise CorruptData("frame too short for magic + descriptor")
  }
  let magic = read_le32(src, 0)
  if magic != ZSTD_MAGIC {
    raise CorruptData("invalid zstd magic")
  }
  let fhd = src.unsafe_get(4).to_int()
  // Reserved bit 3 must be 0 per RFC 8878 §3.1.1.1.1
  if (fhd & 0x08) != 0 {
    raise CorruptData("reserved frame header bit is non-zero")
  }
  let fcs_flag = (fhd >> 6) & 0x03
  let single_segment = (fhd & 0x20) != 0
  let has_checksum = (fhd & 0x04) != 0
  let did_flag = fhd & 0x03

  let mut pos : Int32 = 5
  let mut raw_window : Int64 = 0L
  if !single_segment {
    if pos >= src.length() {
      raise CorruptData("truncated window descriptor")
    }
    let wd = src.unsafe_get(pos).to_int()
    pos += 1
    let exponent = wd >> 3
    let mantissa = wd & 0x07
    let window_base = 1L << (10 + exponent)
    let window_add = (window_base >> 3) * mantissa.to_int64()
    raw_window = window_base + window_add
  }

  let did_len : Int32 = match did_flag {
    0 => 0
    1 => 1
    2 => 2
    _ => 4
  }
  if pos + did_len > src.length() {
    raise CorruptData("truncated dictionary id")
  }
  let dict_id : UInt32 = match did_flag {
    0 => 0U
    1 => src.unsafe_get(pos).to_uint()
    2 => read_le16(src, pos)
    _ => read_le32(src, pos)
  }
  pos += did_len

  let fcs_len : Int32 = match fcs_flag {
    0 => if single_segment { 1 } else { 0 }
    1 => 2
    2 => 4
    _ => 8
  }
  if pos + fcs_len > src.length() {
    raise CorruptData("truncated frame content size")
  }
  let content_size : Int64? = match fcs_flag {
    0 =>
      if single_segment {
        Some(src.unsafe_get(pos).to_int().to_int64())
      } else {
        None
      }
    1 => Some((read_le16(src, pos) + 256U).to_int64())
    2 => Some(read_le32(src, pos).to_int64() & 0xFFFFFFFFL)
    _ => {
      let u = read_le64(src, pos)
      if u < 0L {
        raise OutputTooLarge(u)
      }
      Some(u)
    }
  }
  pos += fcs_len

  let window_size = if single_segment {
    match content_size {
      Some(cs) => cs
      None => 0L
    }
  } else {
    raw_window
  }
  {
    window_size,
    content_size,
    has_checksum,
    single_segment,
    header_len: pos,
    dict_id,
  }
}
