///|
const LEN_ESC : Byte = b'\xFF'

///|
/// Columnar length encoder using compact byte lengths with 64-bit escape column.
#unsafe_cycle_free
pub struct LenEnc {
  priv small : ByteBuf
  priv large : U64Buf
}

///|
/// Creates a new `LenEnc`.
pub fn LenEnc::new() -> LenEnc {
  { small: ByteBuf::new(), large: U64Buf::new(), }
}

///|
/// Reserves capacity for `n` length entries.
#inline
pub fn LenEnc::reserve(self : LenEnc, n : Int32) -> Unit {
  self.small.reserve(n)
}

///|
/// Pushes a single non-negative length `n`.
#inline
pub fn LenEnc::push(self : LenEnc, n : Int32) -> Unit {
  if n < 255 {
    self.small.push(n.to_byte())
  } else {
    self.small.push(LEN_ESC)
    self.large.push(n.to_uint64())
  }
}

///|
/// Appends encoded length columns into `out` and resets state.
pub fn LenEnc::collect(self : LenEnc, out : Out) -> Unit {
  pack_byte(self.small.data, 0, self.small.len, out.buf, out.esc)
  self.small.clear()
  if self.large.len > 0 {
    pack_u64_slice(
      self.large.vals,
      self.large.len,
      false,
      out.buf,
      out.esc,
      out.plane,
    )
    self.large.clear()
  }
}

///|
/// Columnar length decoder paired with overflow escape validation.
#unsafe_cycle_free
pub struct LenDec {
  priv small_buf : ByteBuf
  priv mut small_col : ByteCol
  priv mut small_pos : Int32
  priv mut large_vals : FixedArray[UInt64]
  priv mut large_pos : Int32
  priv mut total_sum : Int32
}

///|
/// Creates a new `LenDec`.
pub fn LenDec::new() -> LenDec {
  {
    small_buf: ByteBuf::new(),
    small_col: ByteCol::empty(),
    small_pos: 0,
    large_vals: [],
    large_pos: 0,
    total_sum: 0,
  }
}

///|
/// Reads `n` length entries from `inp` and verifies total element count <= `inp.cap`.
pub fn LenDec::populate(
  self : LenDec,
  inp : In,
  n : Int32,
) -> Unit raise IcodeError {
  let (col, bound) = unpack_byte(inp, n, self.small_buf)
  self.small_col = col
  self.small_pos = 0
  self.large_pos = 0
  let (sum0, max_b) = @simd.simd_sum_and_max(col.data, col.off, n)
  let mut sum = sum0
  let may_have_esc = match bound {
    Some(m) => m == LEN_ESC
    None => true
  }
  if may_have_esc && max_b == LEN_ESC {
    let mut esc = 0
    for i in 0..<n {
      if col.data.unsafe_get(col.off + i) == LEN_ESC {
        esc += 1
      }
    }
    if self.large_vals.length() < esc {
      self.large_vals = FixedArray::make(esc, 0UL)
    }
    unpack_u64_slice(inp, esc, self.large_vals, inp.scratch)
    sum = sum - esc.to_uint64() * 255UL
    for i in 0..<esc {
      let value = self.large_vals.unsafe_get(i)
      if value < 255UL {
        raise Packing
      }
      let next_sum = sum + value
      sum = if next_sum < sum { 0xFFFF_FFFF_FFFF_FFFFUL } else { next_sum }
    }
  }
  if sum > inp.cap.to_uint64() {
    raise Len
  }
  self.total_sum = sum.to_int()
}

///|
/// Returns the total decoded length sum for downstream element population.
#inline
pub fn LenDec::sum(self : LenDec) -> Int32 {
  self.total_sum
}

///|
/// Returns the next length entry.
#inline
pub fn LenDec::next(self : LenDec) -> Int32 {
  let b = self.small_col.data.unsafe_get(self.small_col.off + self.small_pos)
  self.small_pos += 1
  if b < LEN_ESC {
    b.to_int()
  } else {
    let v = self.large_vals.unsafe_get(self.large_pos)
    self.large_pos += 1
    v.to_int()
  }
}

///|
fn LenDec::at(self : LenDec, idx : Int32, large_cursor : Ref[Int32]) -> Int32 {
  let b = self.small_col.data.unsafe_get(self.small_col.off + idx)
  if b < LEN_ESC {
    b.to_int()
  } else {
    let v = self.large_vals.unsafe_get(large_cursor.val)
    large_cursor.val += 1
    v.to_int()
  }
}
