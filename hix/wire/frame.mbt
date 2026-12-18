///|
/// Errors raised while decoding a binary RPC response frame.
#derive(Eq, Debug)
pub(all) suberror FrameError {
  Truncated
  Overflow
  NonMinimalVarint
  BadState(Byte)
}

///|
/// Returns a human-readable description for `FrameError`.
pub fn FrameError::message(self : FrameError) -> String {
  match self {
    Truncated => "truncated frame"
    Overflow => "varint overflow"
    NonMinimalVarint => "non-minimal varint"
    BadState(b) => "invalid frame state: " + b.to_int().to_string()
  }
}

///|
/// Single RPC response frame: `[uvarint call_id][u8 state][uvarint payload_len][payload]`.
#derive(Eq, Debug)
pub(all) struct Frame {
  call_id : UInt32
  state : State
  payload : Bytes
}

///|
/// Construct a `Frame`.
pub fn Frame::Frame(call_id : UInt32, state : State, payload : Bytes) -> Frame {
  { call_id, state, payload, }
}

///|
#inline
fn uvarint_len(v : UInt64) -> Int32 {
  if v < 0x80UL {
    1
  } else if v < 0x4000UL {
    2
  } else if v < 0x20_0000UL {
    3
  } else if v < 0x1000_0000UL {
    4
  } else if v < 0x8_0000_0000UL {
    5
  } else {
    let mut x = v >> 35
    let mut n = 5
    while x > 0UL {
      n += 1
      x = x >> 7
    }
    n
  }
}

///|
#inline
fn write_uvarint_fixed(
  dst : FixedArray[Byte],
  pos : Int32,
  val : UInt64,
) -> Int32 {
  if val < 0x80UL {
    dst.unsafe_set(pos, val.to_byte())
    return pos + 1
  }
  let mut p = pos
  let mut v = val
  for ;; {
    let low = (v & 0x7FUL).to_int()
    v = v >> 7
    if v == 0UL {
      dst.unsafe_set(p, low.to_byte())
      return p + 1
    } else {
      dst.unsafe_set(p, (low | 0x80).to_byte())
      p += 1
    }
  }
}

///|
#inline(never)
fn decode_uvarint_slow_bytes(
  raw : Bytes,
  pos : Int32,
  end : Int32,
) -> (UInt64, Int32) raise FrameError {
  let mut cur = pos
  let mut acc = 0UL
  let mut shift = 0
  for ;; {
    if cur >= end {
      raise Truncated
    }
    let b = raw.unsafe_get(cur)
    cur += 1
    if shift == 63 && b > b'\x01' {
      raise Overflow
    }
    let low = (b.to_int() & 0x7F).to_uint64()
    if (b.to_int() & 0x80) == 0 {
      if shift > 0 && low == 0UL {
        raise NonMinimalVarint
      }
      acc = acc | (low << shift)
      return (acc, cur)
    }
    acc = acc | (low << shift)
    shift += 7
    if shift > 63 {
      raise Overflow
    }
  }
}

///|
#inline
fn decode_uvarint_bytes(
  raw : Bytes,
  pos : Int32,
  end : Int32,
) -> (UInt64, Int32) raise FrameError {
  if pos >= end {
    raise Truncated
  }
  let b0 = raw.unsafe_get(pos)
  if b0 < b'\x80' {
    return (b0.to_uint64(), pos + 1)
  }
  decode_uvarint_slow_bytes(raw, pos, end)
}

///|
#inline
fn write_frame_at(
  dst : FixedArray[Byte],
  pos : Int32,
  cid_u64 : UInt64,
  state : State,
  payload : Bytes,
  plen : Int32,
) -> Unit {
  let mut p = write_uvarint_fixed(dst, pos, cid_u64)
  dst.unsafe_set(p, state.to_byte())
  p += 1
  p = write_uvarint_fixed(dst, p, plen.to_uint64())
  if plen > 0 {
    dst.blit_from_bytes(p, payload, 0, plen)
  }
}

///|
/// Append this frame's wire encoding to `out`.
pub fn Frame::encode_into(self : Frame, out : @buf.ByteBuf) -> Unit {
  let cid_u64 = self.call_id.to_uint64()
  let plen = self.payload.length()
  let total = uvarint_len(cid_u64) + 1 + uvarint_len(plen.to_uint64()) + plen
  out.reserve(total)
  let base = out.length()
  write_frame_at(out.raw_data(), base, cid_u64, self.state, self.payload, plen)
  out.set_length(base + total)
}

///|
/// Encode this frame into a fresh `Bytes` with a single exact allocation.
pub fn Frame::encode(self : Frame) -> Bytes {
  let cid_u64 = self.call_id.to_uint64()
  let plen = self.payload.length()
  let total = uvarint_len(cid_u64) + 1 + uvarint_len(plen.to_uint64()) + plen
  let out = FixedArray::make(total, b'\x00')
  write_frame_at(out, 0, cid_u64, self.state, self.payload, plen)
  out.unsafe_reinterpret_as_bytes()
}

///|
#inline
fn decode_frame_header(
  raw : Bytes,
  abs_pos : Int32,
  abs_end : Int32,
) -> (UInt32, State, Int32, Int32) raise FrameError {
  let (cid_u64, p1) = decode_uvarint_bytes(raw, abs_pos, abs_end)
  if cid_u64 > 0xFFFF_FFFFUL {
    raise Overflow
  }
  if p1 >= abs_end {
    raise Truncated
  }
  let state_byte = raw.unsafe_get(p1)
  let p2 = p1 + 1
  let state = match State::from_byte(state_byte) {
    Some(s) => s
    None => raise BadState(state_byte)
  }
  let (plen_u64, p3) = decode_uvarint_bytes(raw, p2, abs_end)
  let rem = abs_end - p3
  if plen_u64 > rem.to_uint64() {
    if plen_u64 > 0x7FFF_FFFFUL {
      raise Overflow
    }
    raise Truncated
  }
  (cid_u64.to_uint(), state, p3, plen_u64.to_int())
}

///|
#inline
fn copy_payload(data : Bytes, p3 : Int32, plen : Int32) -> Bytes {
  if plen == 0 {
    b""
  } else {
    let dst = FixedArray::make(plen, b'\x00')
    dst.blit_from_bytes(0, data, p3, plen)
    dst.unsafe_reinterpret_as_bytes()
  }
}

///|
/// Decode one frame starting at `pos` as zero-copy `(call_id, state, payload_view, next_pos)`.
pub fn Frame::decode_view(
  raw : BytesView,
  pos : Int32,
) -> (UInt32, State, BytesView, Int32) raise FrameError {
  if pos < 0 {
    raise Truncated
  }
  let base = raw.start_offset()
  let abs_end = base + raw.length()
  let (call_id, state, p3, plen) = decode_frame_header(
    raw.data(),
    base + pos,
    abs_end,
  )
  let rel_p3 = p3 - base
  (call_id, state, raw[rel_p3:rel_p3 + plen], rel_p3 + plen)
}

///|
/// Decode one frame starting at `pos`, returning `(frame, next_pos)`.
pub fn Frame::decode(
  raw : BytesView,
  pos : Int32,
) -> (Frame, Int32) raise FrameError {
  if pos < 0 {
    raise Truncated
  }
  let base = raw.start_offset()
  let abs_end = base + raw.length()
  let data = raw.data()
  let (call_id, state, p3, plen) = decode_frame_header(
    data,
    base + pos,
    abs_end,
  )
  ({ call_id, state, payload: copy_payload(data, p3, plen), }, p3 - base + plen)
}

///|
/// Iterate over all concatenated frames in `raw` without copying payloads.
/// Stops early if `on_frame` returns `false`.
pub fn iter_frames_view(
  raw : BytesView,
  on_frame : (UInt32, State, BytesView) -> Bool,
) -> Unit raise FrameError {
  let data = raw.data()
  let base = raw.start_offset()
  let abs_end = base + raw.length()
  let mut cur = base
  while cur < abs_end {
    let (call_id, state, p3, plen) = decode_frame_header(data, cur, abs_end)
    let rel_p3 = p3 - base
    let cont = on_frame(call_id, state, raw[rel_p3:rel_p3 + plen])
    cur = p3 + plen
    if !cont {
      break
    }
  }
}

///|
/// Decode all concatenated response frames from `raw`.
pub fn decode_frames(raw : BytesView) -> Array[Frame] raise FrameError {
  let total = raw.length()
  let est = (total >> 4) + 1
  let out : Array[Frame] = Array(capacity=est)
  let data = raw.data()
  let base = raw.start_offset()
  let abs_end = base + total
  let mut cur = base
  while cur < abs_end {
    let (call_id, state, p3, plen) = decode_frame_header(data, cur, abs_end)
    out.push({ call_id, state, payload: copy_payload(data, p3, plen), })
    cur = p3 + plen
  }
  out
}
