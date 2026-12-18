///|
/// HTTP request methods.
#derive(Eq, Debug)
pub(all) enum Method {
  Get
  Post
  Put
  Delete
  Patch
  Head
  Options
  Other(String)
}

///|
/// Parse an HTTP method token (case-sensitive per RFC 9110, normalized for standard verbs).
pub fn Method::parse(raw : StringView) -> Method {
  match raw.length() {
    3 =>
      if raw == "GET" {
        Get
      } else if raw == "PUT" {
        Put
      } else {
        Other(raw.to_owned())
      }
    4 =>
      if raw == "POST" {
        Post
      } else if raw == "HEAD" {
        Head
      } else {
        Other(raw.to_owned())
      }
    5 => if raw == "PATCH" { Patch } else { Other(raw.to_owned()) }
    6 => if raw == "DELETE" { Delete } else { Other(raw.to_owned()) }
    7 => if raw == "OPTIONS" { Options } else { Other(raw.to_owned()) }
    _ => Other(raw.to_owned())
  }
}

///|
fn bytes_to_ascii_string(raw : BytesView) -> String {
  let len = raw.length()
  if len <= 0 || len > 0x3FFF_FFFF {
    return ""
  }
  let out = FixedArray::make(len * 2, b'\x00')
  let data = raw.data()
  let base = raw.start_offset()
  let mut i = 0
  while i + 4 <= len {
    let w32 = data.unsafe_read_uint32_le(base + i)
    if (w32 & 0x8080_8080U) == 0U {
      let w = w32.to_uint64()
      let u = (w & 0xFFUL) |
        ((w & 0xFF00UL) << 8) |
        ((w & 0x00FF_0000UL) << 16) |
        ((w & 0xFF00_0000UL) << 24)
      out.unsafe_write_uint64_le(i * 2, u)
      i += 4
    } else {
      for j in 0..<4 {
        let b = raw.unsafe_get(i + j)
        out.unsafe_set((i + j) * 2, if b < b'\x80' { b } else { b'?' })
      }
      i += 4
    }
  }
  while i < len {
    let b = raw.unsafe_get(i)
    out.unsafe_set(i * 2, if b < b'\x80' { b } else { b'?' })
    i += 1
  }
  out.unsafe_reinterpret_as_bytes().to_unchecked_string()
}

///|
/// Parse an HTTP method directly from raw ASCII wire bytes without String allocation for standard verbs.
pub fn Method::parse_bytes(raw : BytesView) -> Method {
  let len = raw.length()
  match len {
    3 =>
      if raw.unsafe_get(0) == b'G' &&
        raw.unsafe_get(1) == b'E' &&
        raw.unsafe_get(2) == b'T' {
        Get
      } else if raw.unsafe_get(0) == b'P' &&
        raw.unsafe_get(1) == b'U' &&
        raw.unsafe_get(2) == b'T' {
        Put
      } else {
        Other(bytes_to_ascii_string(raw))
      }
    4 =>
      if raw.unsafe_get(0) == b'P' &&
        raw.unsafe_get(1) == b'O' &&
        raw.unsafe_get(2) == b'S' &&
        raw.unsafe_get(3) == b'T' {
        Post
      } else if raw.unsafe_get(0) == b'H' &&
        raw.unsafe_get(1) == b'E' &&
        raw.unsafe_get(2) == b'A' &&
        raw.unsafe_get(3) == b'D' {
        Head
      } else {
        Other(bytes_to_ascii_string(raw))
      }
    5 =>
      if raw.unsafe_get(0) == b'P' &&
        raw.unsafe_get(1) == b'A' &&
        raw.unsafe_get(2) == b'T' &&
        raw.unsafe_get(3) == b'C' &&
        raw.unsafe_get(4) == b'H' {
        Patch
      } else {
        Other(bytes_to_ascii_string(raw))
      }
    6 =>
      if raw.unsafe_get(0) == b'D' &&
        raw.unsafe_get(1) == b'E' &&
        raw.unsafe_get(2) == b'L' &&
        raw.unsafe_get(3) == b'E' &&
        raw.unsafe_get(4) == b'T' &&
        raw.unsafe_get(5) == b'E' {
        Delete
      } else {
        Other(bytes_to_ascii_string(raw))
      }
    7 =>
      if raw.unsafe_get(0) == b'O' &&
        raw.unsafe_get(1) == b'P' &&
        raw.unsafe_get(2) == b'T' &&
        raw.unsafe_get(3) == b'I' &&
        raw.unsafe_get(4) == b'O' &&
        raw.unsafe_get(5) == b'N' &&
        raw.unsafe_get(6) == b'S' {
        Options
      } else {
        Other(bytes_to_ascii_string(raw))
      }
    _ => Other(bytes_to_ascii_string(raw))
  }
}

///|
/// Return the canonical uppercase wire name of this HTTP method.
pub fn Method::to_string(self : Method) -> String {
  match self {
    Get => "GET"
    Post => "POST"
    Put => "PUT"
    Delete => "DELETE"
    Patch => "PATCH"
    Head => "HEAD"
    Options => "OPTIONS"
    Other(s) => s
  }
}

///|
pub impl Show for Method with fn output(self, logger) {
  logger.write_string(self.to_string())
}
