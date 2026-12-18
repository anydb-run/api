// ihash: hardware-accelerated AES hash, streaming Hasher, and seekable XOF/CTR Stream

///|
/// Computes a 32-bit digest of `data` with optional 64-bit `seed`.
pub fn hash32(data : BytesView, seed~ : UInt64 = 0UL) -> UInt32 {
  (@imp.hash64_bytes_impl(data.data(), data.start_offset(), data.length(), seed) &
  0xFFFF_FFFFUL).to_uint()
}

///|
/// Computes a 64-bit digest of `data` with optional 64-bit `seed`.
pub fn hash64(data : BytesView, seed~ : UInt64 = 0UL) -> UInt64 {
  @imp.hash64_bytes_impl(data.data(), data.start_offset(), data.length(), seed)
}

///|
/// Computes a 128-bit digest (16-byte little-endian `Bytes`) of `data` with optional 64-bit `seed`.
pub fn hash128(data : BytesView, seed~ : UInt64 = 0UL) -> Bytes {
  let out = FixedArray::make(16, b'\x00')
  @imp.hash128_bytes_impl(
    data.data(),
    data.start_offset(),
    data.length(),
    seed,
    out,
  )
  out.unsafe_reinterpret_as_bytes()
}

///|
/// Computes a 256-bit root digest (32-byte little-endian `Bytes`) of `data` with optional 64-bit `seed`.
pub fn hash256(data : BytesView, seed~ : UInt64 = 0UL) -> Bytes {
  let out = FixedArray::make(32, b'\x00')
  @imp.hash256_bytes_impl(
    data.data(),
    data.start_offset(),
    data.length(),
    seed,
    out,
  )
  out.unsafe_reinterpret_as_bytes()
}

///|
/// Computes a 64-bit digest over `data[off..off+len]` in a `FixedArray[Byte]`.
pub fn hash64_fixedarray(
  data : FixedArray[Byte],
  off : Int32,
  len : Int32,
  seed~ : UInt64 = 0UL,
) -> UInt64 {
  if len <= 0 || off < 0 || off > data.length() || len > data.length() - off {
    return hash64(b"", seed~)
  }
  @imp.hash64_fixed_impl(data, off, len, seed)
}

///|
/// Computes a 256-bit digest over `data[off..off+len]` into `out` (`>= 32` bytes).
pub fn hash256_fixedarray(
  data : FixedArray[Byte],
  off : Int32,
  len : Int32,
  out : FixedArray[Byte],
  seed~ : UInt64 = 0UL,
) -> Unit {
  if out.length() < 32 {
    abort("hash256_fixedarray requires at least 32 bytes in output buffer")
  }
  if len <= 0 || off < 0 || off > data.length() || len > data.length() - off {
    @imp.hash256_bytes_impl(b"", 0, 0, seed, out)
    return
  }
  @imp.hash256_fixed_impl(data, off, len, seed, out)
}

///|
/// Streaming incremental hasher matching Rust `ihash::IHasher`.
#unsafe_cycle_free
pub struct Hasher {
  priv seed : UInt64
  priv mut state : UInt64
}

///|
/// Creates a new streaming hasher initialized with optional `seed`.
pub fn Hasher::Hasher(seed~ : UInt64 = 0UL) -> Hasher {
  { seed, state: seed ^ k_short[0], }
}

///|
/// Resets the hasher state back to its initial seed.
pub fn Hasher::reset(self : Hasher) -> Unit {
  self.state = self.seed ^ k_short[0]
}

///|
/// Feeds a single byte into the hasher.
pub fn Hasher::write_byte(self : Hasher, val : Byte) -> Unit {
  let x = (self.state ^ val.to_uint64()) * k_short[1]
  self.state = x ^ (x >> 32)
}

///|
/// Feeds a 16-bit unsigned integer into the hasher.
pub fn Hasher::write_uint16(self : Hasher, val : UInt16) -> Unit {
  self.state = mum_fold(self.state ^ val.to_uint64(), k_short[4])
}

///|
/// Feeds a 32-bit unsigned integer into the hasher.
pub fn Hasher::write_uint32(self : Hasher, val : UInt32) -> Unit {
  self.state = mum_fold(self.state ^ val.to_uint64(), k_short[5])
}

///|
/// Feeds a 64-bit unsigned integer into the hasher.
pub fn Hasher::write_uint64(self : Hasher, val : UInt64) -> Unit {
  self.state = mum_fold(self.state ^ val, k_short[1])
}

///|
/// Feeds a 128-bit unsigned integer split as `(lo, hi)` 64-bit words.
pub fn Hasher::write_uint128(self : Hasher, lo : UInt64, hi : UInt64) -> Unit {
  self.state = mum_fold(lo ^ self.state, hi ^ k_short[6])
}

///|
#inline
fn rotl64(v : UInt64, n : Int32) -> UInt64 {
  (v << n) | (v >> (64 - n))
}

///|
/// Feeds a `BytesView` into the hasher without copying.
pub fn Hasher::update(self : Hasher, view : BytesView) -> Unit {
  let buf = view.data()
  let off = view.start_offset()
  let len = view.length()
  let l = len.to_uint64()
  let acc = self.state ^ l
  if len > 64 {
    self.state = @imp.hash64_bytes_impl(buf, off, len, acc)
    return
  }
  if len > 16 {
    let k = k_short[1]
    let acc1 = acc + k
    let s0 = mum_fold(
      @buf.read_uint64_le(buf, off) ^ acc,
      @buf.read_uint64_le(buf, off + len - 16) ^ k,
    )
    let s1 = mum_fold(
      @buf.read_uint64_le(buf, off + 8) ^ acc1,
      @buf.read_uint64_le(buf, off + len - 8) ^ k,
    )
    if len > 32 {
      let s2 = mum_fold(
        @buf.read_uint64_le(buf, off + 16) ^ acc,
        @buf.read_uint64_le(buf, off + len - 32) ^ (k + l),
      )
      let s3 = mum_fold(
        @buf.read_uint64_le(buf, off + 24) ^ acc1,
        @buf.read_uint64_le(buf, off + len - 24) ^ (k - l),
      )
      self.state = (s0 + s2) ^ rotl64(s1 + s3, 29)
    } else {
      self.state = s0 ^ rotl64(s1, 29)
    }
    return
  }
  let (w0, w1) = if len >= 8 {
    (@buf.read_uint64_le(buf, off), @buf.read_uint64_le(buf, off + len - 8))
  } else if len >= 4 {
    (
      @buf.read_uint32_le(buf, off).to_uint64(),
      @buf.read_uint32_le(buf, off + len - 4).to_uint64() << 32,
    )
  } else if len > 0 {
    let v = buf.unsafe_get(off).to_uint64() |
      (buf.unsafe_get(off + (len >> 1)).to_uint64() << 8) |
      (buf.unsafe_get(off + len - 1).to_uint64() << 16)
    (v, 0UL)
  } else {
    (0UL, 0UL)
  }
  self.state = mum_fold(w0 ^ self.state ^ l, w1 ^ (k_short[1] + l))
}

///|
/// Returns the finalized 64-bit digest.
pub fn Hasher::finalize(self : Hasher) -> UInt64 {
  self.state
}

///|
/// Returns the finalized 128-bit digest as `(lo, hi)`.
pub fn Hasher::finalize_uint128(self : Hasher) -> (UInt64, UInt64) {
  let lo = self.state
  (lo, mum_fold(lo ^ k_short[10], k_short[11]))
}

///|
/// Seekable deterministic keystream & XOF reader backed by the 256-bit root digest.
#unsafe_cycle_free
pub struct Stream {
  priv root : FixedArray[Byte]
  priv mut pos : UInt64
  priv blk_scratch : FixedArray[Byte]
  priv u64_scratch : FixedArray[Byte]
}

///|
/// Creates a stream seeded by `hash256(data, seed~)`.
pub fn Stream::Stream(data : BytesView, seed~ : UInt64 = 0UL) -> Stream {
  let root = FixedArray::make(32, b'\x00')
  @imp.hash256_bytes_impl(
    data.data(),
    data.start_offset(),
    data.length(),
    seed,
    root,
  )
  {
    root,
    pos: 0UL,
    blk_scratch: FixedArray::make(16, b'\x00'),
    u64_scratch: FixedArray::make(8, b'\x00'),
  }
}

///|
/// Creates a stream directly from a precomputed 32-byte root digest.
pub fn Stream::from_root(root : Bytes) -> Stream {
  let r = FixedArray::make(32, b'\x00')
  let n = if root.length() < 32 { root.length() } else { 32 }
  r.blit_from_bytes(0, root, 0, n)
  {
    root: r,
    pos: 0UL,
    blk_scratch: FixedArray::make(16, b'\x00'),
    u64_scratch: FixedArray::make(8, b'\x00'),
  }
}

///|
/// Returns the 32-byte root digest backing this stream.
pub fn Stream::root(self : Stream) -> Bytes {
  Bytes::from_array(self.root)
}

///|
/// Returns the current byte offset in the stream.
pub fn Stream::position(self : Stream) -> UInt64 {
  self.pos
}

///|
/// Seeks in constant time to byte offset `pos`.
pub fn Stream::seek(self : Stream, pos : UInt64) -> Unit {
  self.pos = pos
}

///|
/// Returns an independent child stream derived from the current root and `label`.
pub fn Stream::fork(self : Stream, label : BytesView) -> Stream {
  let h = FixedArray::make(32, b'\x00')
  let llen = label.length()
  let msg = FixedArray::make(32 + llen, b'\x00')
  msg.unsafe_blit(0, self.root, 0, 32)
  if llen > 0 {
    msg.blit_from_bytesview(32, label)
  }
  @imp.hash256_fixed_impl(msg, 0, msg.length(), 0UL, h)
  {
    root: h,
    pos: 0UL,
    blk_scratch: FixedArray::make(16, b'\x00'),
    u64_scratch: FixedArray::make(8, b'\x00'),
  }
}

///|
#inline
fn apply_fixed_slice(
  dst : FixedArray[Byte],
  dst_off : Int32,
  src : FixedArray[Byte],
  src_off : Int32,
  len : Int32,
  do_xor : Bool,
) -> Unit {
  if do_xor {
    for i = 0; i < len; i = i + 1 {
      dst.unsafe_set(
        dst_off + i,
        (dst.unsafe_get(dst_off + i).to_int() ^
        src.unsafe_get(src_off + i).to_int()).to_byte(),
      )
    }
  } else {
    dst.unsafe_blit(dst_off, src, src_off, len)
  }
}

///|
fn stream_range_impl(
  self : Stream,
  dst : FixedArray[Byte],
  offset : Int32,
  length : Int32,
  do_xor : Bool,
) -> Unit {
  if length <= 0 ||
    offset < 0 ||
    offset > dst.length() ||
    length > dst.length() - offset {
    return
  }
  let mut p = offset
  let mut rem = length
  if self.pos < 32UL {
    let head = self.pos.to_int()
    let avail = 32 - head
    let take = if avail < rem { avail } else { rem }
    apply_fixed_slice(dst, p, self.root, head, take, do_xor)
    self.pos += take.to_uint64()
    p += take
    rem -= take
    if rem == 0 {
      return
    }
  }
  let rel = self.pos - 32UL
  let mut counter = rel >> 4
  let head_off = (rel & 15UL).to_int()
  if head_off != 0 {
    let blk = self.blk_scratch
    @imp.ctr_blocks_impl(self.root, counter, blk, 0, 16, false)
    let avail = 16 - head_off
    let take = if avail < rem { avail } else { rem }
    apply_fixed_slice(dst, p, blk, head_off, take, do_xor)
    self.pos += take.to_uint64()
    counter += 1UL
    p += take
    rem -= take
  }
  let full_len = rem & -16
  if full_len > 0 {
    @imp.ctr_blocks_impl(self.root, counter, dst, p, full_len, do_xor)
    counter += (full_len >> 4).to_uint64()
    self.pos += full_len.to_uint64()
    p += full_len
    rem -= full_len
  }
  if rem > 0 {
    let blk = self.blk_scratch
    @imp.ctr_blocks_impl(self.root, counter, blk, 0, 16, false)
    apply_fixed_slice(dst, p, blk, 0, rem, do_xor)
    self.pos += rem.to_uint64()
  }
}

///|
/// Fills `dst[offset..offset+length]` with keystream bytes and advances `pos`.
pub fn Stream::fill(
  self : Stream,
  dst : FixedArray[Byte],
  offset~ : Int32 = 0,
  length~ : Int32 = dst.length() - offset,
) -> Unit {
  stream_range_impl(self, dst, offset, length, false)
}

///|
/// Encrypts/decrypts `buf[offset..offset+length]` in place via XOR and advances `pos`.
pub fn Stream::xor_in_place(
  self : Stream,
  buf : FixedArray[Byte],
  offset~ : Int32 = 0,
  length~ : Int32 = buf.length() - offset,
) -> Unit {
  stream_range_impl(self, buf, offset, length, true)
}

///|
/// Fills `dst[offset..offset+length]` with little-endian 64-bit unsigned words and advances `pos`.
pub fn Stream::fill_uint64(
  self : Stream,
  dst : FixedArray[UInt64],
  offset~ : Int32 = 0,
  length~ : Int32 = dst.length() - offset,
) -> Unit {
  if length <= 0 ||
    offset < 0 ||
    offset > dst.length() ||
    length > dst.length() - offset {
    return
  }
  let mut idx = offset
  let mut rem = length
  if (self.pos & 7UL) == 0UL {
    while rem > 0 && (self.pos < 32UL || ((self.pos - 32UL) & 15UL) != 0UL) {
      let w = if self.pos <= 24UL {
        let head = self.pos.to_int()
        let v = @buf.fixedarray_read_uint64_le(self.root, head)
        self.pos += 8UL
        v
      } else {
        self.next_uint64()
      }
      dst.unsafe_set(idx, w)
      idx += 1
      rem -= 1
    }
    let mut even = rem & -2
    while even > 0 {
      let max_chunk_u64 = 134_217_728
      let chunk = if even > max_chunk_u64 { max_chunk_u64 } else { even }
      if @imp.ctr_fill_u64_fast_impl(
          self.root,
          (self.pos - 32UL) >> 4,
          dst,
          idx,
          chunk,
        ) {
        self.pos += chunk.to_uint64() * 8UL
        idx += chunk
        rem -= chunk
        even -= chunk
      } else {
        break
      }
    }
  }
  while rem > 0 {
    dst.unsafe_set(idx, self.next_uint64())
    idx += 1
    rem -= 1
  }
}

///|
/// Reads the next little-endian 64-bit unsigned word and advances by 8 bytes.
pub fn Stream::next_uint64(self : Stream) -> UInt64 {
  let tmp = self.u64_scratch
  self.fill(tmp, offset=0, length=8)
  @buf.fixedarray_read_uint64_le(tmp, 0)
}
