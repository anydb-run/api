///|
/// Streaming or buffered HTTP request body reader.
pub(open) trait BodyReader {
  /// Read the next body chunk, or `None` when EOF is reached.
  async fn read_chunk(Self) -> Bytes? raise HttpError

  /// Read the full remaining body up to `max_len` bytes, raising `BodyTooLarge` if exceeded.
  async fn read_all(Self, max_len~ : Int32) -> Bytes raise HttpError
}

///|
/// In-memory `BodyReader` backed by a fixed `Bytes` slice.
pub struct BytesBody {
  priv data : Bytes
  priv mut offset : Int32
}

///|
/// Create a `BytesBody` from raw bytes.
pub fn BytesBody::BytesBody(data : Bytes) -> BytesBody {
  { data, offset: 0, }
}

///|
pub impl BodyReader for BytesBody with fn read_chunk(self) {
  let len = self.data.length()
  if self.offset >= len {
    None
  } else {
    let chunk = if self.offset == 0 {
      self.data
    } else {
      self.data[self.offset:].to_owned()
    }
    self.offset = len
    Some(chunk)
  }
}

///|
pub impl BodyReader for BytesBody with fn read_all(self, max_len~) {
  let len = self.data.length()
  let rem = len - self.offset
  if rem > max_len {
    raise BodyTooLarge(max_len)
  }
  if rem <= 0 {
    b""
  } else {
    let out = if self.offset == 0 {
      self.data
    } else {
      self.data[self.offset:].to_owned()
    }
    self.offset = len
    out
  }
}

///|
pub extend BytesBody with BodyReader::{read_chunk, read_all}

///|
/// Collect remaining chunks, returning a single chunk directly. A caller
/// sharing an allocation budget can reserve space before retaining each chunk.
pub async fn collect_body(
  reader : &BodyReader,
  max_len~ : Int32,
  reserve~ : (Int32) -> Unit raise HttpError = _ => (),
) -> Bytes raise HttpError {
  guard reader.read_chunk() is Some(first) else { return b"" }
  guard first.length() <= max_len else { raise BodyTooLarge(max_len) }
  reserve(first.length())
  guard reader.read_chunk() is Some(second) else { return first }
  guard second.length() <= max_len - first.length() else {
    raise BodyTooLarge(max_len)
  }
  reserve(second.length())
  let out = Buffer(capacity=first.length() + second.length())
  out.write_bytesview(first)
  out.write_bytesview(second)
  while reader.read_chunk() is Some(chunk) {
    guard chunk.length() <= max_len - out.length() else {
      raise BodyTooLarge(max_len)
    }
    reserve(chunk.length())
    out.write_bytesview(chunk)
  }
  out.to_bytes()
}
