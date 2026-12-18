///|
const PROTOCOL_VERSION_3 : Int32 = 196608

///|
/// 8-byte PostgreSQL `SSLRequest` startup packet.
pub const SSL_REQUEST_BYTES : Bytes = b"\x00\x00\x00\x08\x04\xd2\x16\x2f"

///|
const HEADER_LEN : Int32 = 5

///|
const MAX_FRAME_LEN : Int32 = 0x3fffffff

///|
/// Decoded PostgreSQL Wire v3 frame (`tag` byte and `payload` bytes).
#derive(Eq, Debug)
pub struct Frame {
  tag : Byte
  payload : Bytes
}

///|
/// Encode a PostgreSQL Wire v3 frame with 1-byte `tag`, 4-byte length, and `payload`.
pub fn encode_frame(tag : Byte, payload : BytesView) -> Bytes {
  let out = @buf.ByteBuf(capacity=HEADER_LEN + payload.length())
  out.write_byte(tag)
  out.write_uint32_be((4 + payload.length()).reinterpret_as_uint())
  out.write_bytesview(payload)
  out.to_bytes()
}

///|
fn write_cstring_into(out : @buf.ByteBuf, text : String) -> Unit {
  out.write_string_utf8(text)
  out.write_byte(b'\x00')
}

///|
/// Incremental PostgreSQL Wire v3 backend frame decoder backed by `@buf.ReadBuf`
/// for amortized O(N) parsing and bounded idle memory.
pub struct Decoder {
  priv buf : @buf.ReadBuf
}

///|
/// Create an empty incremental wire frame decoder.
pub fn Decoder::Decoder() -> Decoder {
  { buf: ReadBuf(), }
}

///|
/// Return the number of unconsumed bytes currently buffered in the decoder.
pub fn Decoder::pending_length(self : Decoder) -> Int32 {
  self.buf.length()
}

///|
/// Append incoming bytes into the decoder buffer without allocating a `Frame` array.
pub fn Decoder::push(self : Decoder, chunk : BytesView) -> Unit {
  self.buf.push(chunk)
}

///|
fn Decoder::ready_frame_len(self : Decoder) -> Int32? raise ProtoError {
  if self.buf.length() < HEADER_LEN {
    return None
  }
  let total_len = self.buf.read_int32_be(1)
  if total_len < 4 || total_len > MAX_FRAME_LEN {
    raise ProtoError("invalid PostgreSQL frame length: \{total_len}")
  }
  let frame_bytes = 1 + total_len
  if self.buf.length() < frame_bytes {
    None
  } else {
    Some(frame_bytes)
  }
}

///|
/// Peek the tag byte of the next complete buffered frame without consuming it.
pub fn Decoder::peek_tag(self : Decoder) -> Byte? raise ProtoError {
  if self.ready_frame_len() is Some(_) {
    Some(self.buf.at(0))
  } else {
    None
  }
}

///|
/// Zero-copy decode and consume the next complete frame from the buffer,
/// invoking `f(tag, payload)` over an ephemeral `BytesView` into the read buffer.
pub fn Decoder::next_frame_with(
  self : Decoder,
  f : (Byte, BytesView) -> Unit raise,
) -> Bool raise {
  guard self.ready_frame_len() is Some(frame_bytes) else { return false }
  let tag = self.buf.at(0)
  let payload_len = frame_bytes - HEADER_LEN
  let payload = self.buf.bytes_view(5, payload_len)
  defer self.buf.consume(frame_bytes)
  f(tag, payload)
  true
}

///|
/// Decode and consume the next complete frame from the buffer, if available.
pub fn Decoder::next_frame(self : Decoder) -> Frame? raise ProtoError {
  guard self.ready_frame_len() is Some(frame_bytes) else { return None }
  let tag = self.buf.at(0)
  let payload_len = frame_bytes - HEADER_LEN
  let payload = self.buf.slice_bytes(5, payload_len)
  self.buf.consume(frame_bytes)
  Some({ tag, payload, })
}

///|
/// Append `chunk` and drain all complete frames currently available into an array.
pub fn Decoder::feed(
  self : Decoder,
  chunk : BytesView,
) -> Array[Frame] raise ProtoError {
  self.push(chunk)
  let frames : Array[Frame] = []
  while self.next_frame() is Some(frame) {
    frames.push(frame)
  }
  frames
}
