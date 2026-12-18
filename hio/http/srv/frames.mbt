///|
/// Send a batch of already framed binary messages, preserving the byte stream.
/// Frame boundaries must be encoded in the payload. HTTP chunks, TLS records
/// and socket reads may split or combine them. The caller controls latency
/// by passing only frames that are ready now. Large frames bypass the scratch.
pub async fn write_frames(
  sink : &RespSink,
  frames : ArrayView[Bytes],
) -> Bool raise HttpError {
  // Leave room for H1 chunk framing or an H2 frame header in 16 KiB.
  let limit = 16384 - 9
  let mut pos = 0
  while pos < frames.length() {
    if sink.is_closed() {
      return false
    }
    let first = frames[pos]
    if first.is_empty() {
      pos += 1
      continue
    }
    let mut size = first.length()
    let mut end = pos + 1
    while end < frames.length() && frames[end].length() <= limit - size {
      size += frames[end].length()
      end += 1
    }
    if end == pos + 1 {
      pos = end
      if !sink.write_chunk(first) {
        return false
      }
    } else {
      // A sink may retain the complete Bytes via BytesView::to_owned.
      // Give each batch its own immutable backing array.
      let batch = FixedArray::make(size, b'\x00')
      let mut off = 0
      while pos < end {
        let frame = frames[pos]
        batch.blit_from_bytes(off, frame, 0, frame.length())
        off += frame.length()
        pos += 1
      }
      if !sink.write_chunk(batch.unsafe_reinterpret_as_bytes()) {
        return false
      }
    }
  }
  !sink.is_closed()
}
