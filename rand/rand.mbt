// Fast, seekable, forkable PRNG backed by 4 KiB buffered @ihash.Stream

///|
const WORD_LEN : Int32 = 512

///|
const BUF_LEN : Int32 = WORD_LEN * 8

///|
const BUF_END : Int32 = (WORD_LEN + 1) * 8

///|
/// High-throughput seekable PRNG backed by a buffered `@ihash.Stream`.
#unsafe_cycle_free
pub struct Rng {
  priv stream : @ihash.Stream
  priv words : FixedArray[UInt64]
  priv mut byte_idx : Int32
  priv mut byte_avail : Int32
}

///|
/// Creates a new `Rng` from an optional 64-bit `seed` (default `0`).
pub fn Rng::Rng(seed~ : UInt64 = 0UL) -> Rng {
  Rng::from_stream(Stream(b"", seed~))
}

///|
/// Creates a deterministic `Rng` seeded by arbitrary `seed` bytes.
pub fn Rng::from_bytes(seed : BytesView) -> Rng {
  Rng::from_stream(Stream(seed))
}

///|
/// Wraps an existing `@ihash.Stream` into a buffered `Rng`.
pub fn Rng::from_stream(stream : @ihash.Stream) -> Rng {
  {
    stream,
    words: FixedArray::make(WORD_LEN + 1, 0UL),
    byte_idx: BUF_END,
    byte_avail: 0,
  }
}

///|
#inline(never)
fn Rng::refill(self : Rng) -> Unit {
  if self.byte_avail > 0 {
    self.words.unsafe_set(0, self.words.unsafe_get(WORD_LEN))
    self.stream.fill_uint64(self.words, offset=1, length=WORD_LEN)
    self.byte_idx = 8 - self.byte_avail
    self.byte_avail = self.byte_avail + BUF_LEN
  } else {
    self.stream.fill_uint64(self.words, offset=1, length=WORD_LEN)
    self.byte_idx = 8
    self.byte_avail = BUF_LEN
  }
}

///|
#inline
fn copy_words_to_bytes(
  words : FixedArray[UInt64],
  byte_off : Int32,
  dst : FixedArray[Byte],
  dst_off : Int32,
  len : Int32,
) -> Unit {
  let mut w_off = byte_off
  let mut d_off = dst_off
  let mut rem = len
  while rem > 0 {
    let wi = w_off >> 3
    let bo = w_off & 7
    if bo == 0 && rem >= 8 {
      @buf.fixedarray_write_uint64_le(dst, d_off, words.unsafe_get(wi))
      w_off += 8
      d_off += 8
      rem -= 8
    } else {
      dst.unsafe_set(
        d_off,
        ((words.unsafe_get(wi) >> (bo * 8)) & 0xFFUL).to_byte(),
      )
      w_off += 1
      d_off += 1
      rem -= 1
    }
  }
}

///|
#inline(never)
fn Rng::u64_unaligned(self : Rng, idx : Int32) -> UInt64 {
  let wi = idx >> 3
  let shift = (idx & 7) * 8
  (self.words.unsafe_get(wi) >> shift) |
  (self.words.unsafe_get(wi + 1) << (64 - shift))
}

///|
/// Returns the next uniformly random 64-bit unsigned integer.
#inline
pub fn Rng::uint64(self : Rng) -> UInt64 {
  if self.byte_avail < 8 {
    self.refill()
  }
  let idx = self.byte_idx
  self.byte_idx = idx + 8
  self.byte_avail -= 8
  if (idx & 7) == 0 {
    self.words.unsafe_get(idx >> 3)
  } else {
    self.u64_unaligned(idx)
  }
}

///|
/// Returns the next uniformly random 32-bit unsigned integer.
#inline
pub fn Rng::uint32(self : Rng) -> UInt32 {
  if self.byte_avail < 4 {
    self.refill()
  }
  let idx = self.byte_idx
  let wi = idx >> 3
  let bo = idx & 7
  let shift = bo * 8
  let w = if bo <= 4 {
    self.words.unsafe_get(wi) >> shift
  } else {
    (self.words.unsafe_get(wi) >> shift) |
    (self.words.unsafe_get(wi + 1) << (64 - shift))
  }
  self.byte_idx = idx + 4
  self.byte_avail -= 4
  (w & 0xFFFF_FFFFUL).to_uint()
}

///|
/// Returns the next uniformly random signed 64-bit integer.
pub fn Rng::int64(self : Rng) -> Int64 {
  self.uint64().reinterpret_as_int64()
}

///|
/// Returns the next uniformly random signed 32-bit integer.
pub fn Rng::int32(self : Rng) -> Int32 {
  self.uint32().reinterpret_as_int()
}

///|
/// Returns a uniformly random boolean (`false` or `true`).
pub fn Rng::boolean(self : Rng) -> Bool {
  (self.uint32() & 1U) != 0U
}

///|
/// Returns a uniformly distributed `Float` in `[0.0, 1.0)`.
pub fn Rng::float(self : Rng) -> Float {
  Float::from_int((self.uint32() >> 8).reinterpret_as_int()) / 16777216.0F
}

///|
/// Returns a uniformly distributed `Double` in `[0.0, 1.0)`.
#inline
pub fn Rng::double(self : Rng) -> Double {
  (self.uint64() >> 11).to_double() * (1.0 / 9007199254740992.0)
}

///|
/// Returns an unbiased uniform `UInt32` in `[0, bound)` (returns `0` if `bound <= 1`).
#inline
pub fn Rng::uint32_range(self : Rng, bound : UInt32) -> UInt32 {
  if bound <= 1U {
    return 0U
  }
  let b64 = bound.to_uint64()
  let mut m = self.uint32().to_uint64() * b64
  let mut l = m & 0xFFFF_FFFFUL
  if l < b64 {
    let t = (0x1_0000_0000UL - b64) % b64
    while l < t {
      m = self.uint32().to_uint64() * b64
      l = m & 0xFFFF_FFFFUL
    }
  }
  (m >> 32).to_uint()
}

///|
#inline
fn mul64_wide(a : UInt64, b : UInt64) -> (UInt64, UInt64) {
  let a0 = a & 0xFFFF_FFFFUL
  let a1 = a >> 32
  let b0 = b & 0xFFFF_FFFFUL
  let b1 = b >> 32
  let p00 = a0 * b0
  let p01 = a0 * b1
  let p10 = a1 * b0
  let p11 = a1 * b1
  let mid = (p00 >> 32) + (p01 & 0xFFFF_FFFFUL) + (p10 & 0xFFFF_FFFFUL)
  let lo = (p00 & 0xFFFF_FFFFUL) | ((mid & 0xFFFF_FFFFUL) << 32)
  let hi = p11 + (p01 >> 32) + (p10 >> 32) + (mid >> 32)
  (lo, hi)
}

///|
/// Returns an unbiased uniform `UInt64` in `[0, bound)` (returns `0` if `bound <= 1`).
pub fn Rng::uint64_range(self : Rng, bound : UInt64) -> UInt64 {
  if bound <= 1UL {
    return 0UL
  }
  let (l0, h0) = mul64_wide(self.uint64(), bound)
  let mut lo = l0
  let mut hi = h0
  if lo < bound {
    let t = (0UL - bound) % bound
    while lo < t {
      let (l1, h1) = mul64_wide(self.uint64(), bound)
      lo = l1
      hi = h1
    }
  }
  hi
}

///|
/// Returns an unbiased uniform `Int32` in `[lo, hi)` (returns `lo` if `hi <= lo`).
pub fn Rng::int32_range(self : Rng, lo : Int32, hi : Int32) -> Int32 {
  if hi <= lo {
    return lo
  }
  let span = (hi.to_int64() - lo.to_int64()).to_uint()
  (lo.to_int64() + self.uint32_range(span).to_int64()).to_int()
}

///|
/// Fills `dst[offset..offset+length]` with random bytes from the underlying keystream.
pub fn Rng::fill_fixedarray(
  self : Rng,
  dst : FixedArray[Byte],
  offset~ : Int32 = 0,
  length~ : Int32 = dst.length() - offset,
) -> Unit {
  if length <= 0 ||
    offset < 0 ||
    offset > dst.length() ||
    length > dst.length() - offset {
    return
  }
  let mut p = offset
  let mut rem = length
  if self.byte_avail > 0 {
    let take = if self.byte_avail < rem { self.byte_avail } else { rem }
    copy_words_to_bytes(self.words, self.byte_idx, dst, p, take)
    self.byte_idx += take
    self.byte_avail -= take
    p += take
    rem -= take
  }
  if rem >= BUF_LEN {
    self.stream.fill(dst, offset=p, length=rem)
  } else if rem > 0 {
    self.stream.fill_uint64(self.words, offset=1, length=WORD_LEN)
    copy_words_to_bytes(self.words, 8, dst, p, rem)
    self.byte_idx = 8 + rem
    self.byte_avail = BUF_LEN - rem
  }
}

///|
/// Allocates and returns a `Bytes` value of `len` random bytes.
pub fn Rng::fill_bytes(self : Rng, len : Int32) -> Bytes {
  if len <= 0 {
    return b""
  }
  let out = FixedArray::make(len, b'\x00')
  self.fill_fixedarray(out, offset=0, length=len)
  out.unsafe_reinterpret_as_bytes()
}

///|
/// Shuffles `arr` in place using unbiased Fisher-Yates.
pub fn[T] Rng::shuffle(self : Rng, arr : Array[T]) -> Unit {
  let n = arr.length()
  let mut i = n - 1
  while i > 0 {
    let j = self
      .uint32_range((i + 1).reinterpret_as_uint())
      .reinterpret_as_int()
    let tmp = arr[i]
    arr[i] = arr[j]
    arr[j] = tmp
    i -= 1
  }
}

///|
/// Selects a uniformly random element from `arr`, or `None` if empty.
pub fn[T] Rng::choose(self : Rng, arr : ArrayView[T]) -> T? {
  if arr.is_empty() {
    return None
  }
  let i = self
    .uint32_range(arr.length().reinterpret_as_uint())
    .reinterpret_as_int()
  Some(arr[i])
}

///|
/// Forks an independent child `Rng` keyed by `label`.
pub fn Rng::fork(self : Rng, label : BytesView) -> Rng {
  Rng::from_stream(self.stream.fork(label))
}

///|
/// Seeks the underlying stream cursor to byte offset `pos` and resets buffer state.
pub fn Rng::seek(self : Rng, pos : UInt64) -> Unit {
  self.stream.seek(pos)
  self.byte_idx = BUF_END
  self.byte_avail = 0
}

///|
/// Integrates `Rng` with MoonBit stdlib `@random.Source`.
pub impl @random.Source for Rng with fn next(self) {
  self.uint64()
}
