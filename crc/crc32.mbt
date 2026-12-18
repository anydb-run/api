///|
/// Slicing-by-4 32-bit CRC implementations for IEEE 802.3 (`0xEDB88320`)
/// and Castagnoli CRC32C (`0x82F63B78`), plus O(log N) GF(2) `combine`.

///|
const POLY_CRC32_IEEE : UInt32 = 0xedb8_8320U

///|
const POLY_CRC32C : UInt32 = 0x82f6_3b78U

///|
fn build_slicing4_table(poly : UInt32) -> FixedArray[UInt32] {
  let t = FixedArray::make(1024, 0U)
  for i in 0..<256 {
    let mut c = i.reinterpret_as_uint()
    for _ in 0..<8 {
      c = if (c & 1U) != 0U { (c >> 1) ^ poly } else { c >> 1 }
    }
    t[i] = c
  }
  for slice in 1..<4 {
    let prev = (slice - 1) * 256
    let cur = slice * 256
    for i in 0..<256 {
      let c = t[prev + i]
      t[cur + i] = (c >> 8) ^ t[(c & 0xffU).reinterpret_as_int()]
    }
  }
  t
}

///|
let crc32_ieee_table : FixedArray[UInt32] = build_slicing4_table(
  POLY_CRC32_IEEE,
)

///|
let crc32c_table : FixedArray[UInt32] = build_slicing4_table(POLY_CRC32C)

///|
fn crc32_update_table(
  t : FixedArray[UInt32],
  init_state : UInt32,
  data : BytesView,
) -> UInt32 {
  let raw = data.data()
  let off = data.start_offset()
  let len = data.length()
  let mut crc = init_state
  let mut i = 0
  while i + 4 <= len {
    let one = crc ^ raw.unsafe_read_uint32_le(off + i)
    crc = t.unsafe_get(768 + (one & 0xffU).reinterpret_as_int()) ^
      t.unsafe_get(512 + ((one >> 8) & 0xffU).reinterpret_as_int()) ^
      t.unsafe_get(256 + ((one >> 16) & 0xffU).reinterpret_as_int()) ^
      t.unsafe_get((one >> 24).reinterpret_as_int())
    i += 4
  }
  while i < len {
    let idx = ((crc ^ raw.unsafe_get(off + i).to_uint()) & 0xffU).reinterpret_as_int()
    crc = (crc >> 8) ^ t.unsafe_get(idx)
    i += 1
  }
  crc
}

///|
/// Incremental 32-bit CRC calculator supporting IEEE 802.3 (`crc32`) and Castagnoli (`crc32c`).
pub struct Crc32 {
  priv table : FixedArray[UInt32]
  priv mut state : UInt32
}

///|
/// Create an incremental CRC32-IEEE calculator (`poly = 0xEDB88320`).
pub fn Crc32::ieee() -> Crc32 {
  { table: crc32_ieee_table, state: 0xffff_ffffU, }
}

///|
/// Create an incremental CRC32C (Castagnoli) calculator (`poly = 0x82F63B78`).
pub fn Crc32::castagnoli() -> Crc32 {
  { table: crc32c_table, state: 0xffff_ffffU, }
}

///|
/// Feed `chunk` into the running CRC32 state.
pub fn Crc32::update(self : Crc32, chunk : BytesView) -> Unit {
  self.state = crc32_update_table(self.table, self.state, chunk)
}

///|
/// Return the finalized CRC32 checksum without resetting state.
pub fn Crc32::finalize(self : Crc32) -> UInt32 {
  self.state ^ 0xffff_ffffU
}

///|
/// Reset the CRC32 calculator back to its initial state.
pub fn Crc32::reset(self : Crc32) -> Unit {
  self.state = 0xffff_ffffU
}

///|
/// Compute one-shot CRC32 (IEEE 802.3).
pub fn crc32(data : BytesView) -> UInt32 {
  crc32_update_table(crc32_ieee_table, 0xffff_ffffU, data) ^ 0xffff_ffffU
}

///|
/// Compute one-shot CRC32C (Castagnoli).
pub fn crc32c(data : BytesView) -> UInt32 {
  crc32_update_table(crc32c_table, 0xffff_ffffU, data) ^ 0xffff_ffffU
}

///|
fn gf2_matrix_times(mat : FixedArray[UInt32], vec : UInt32) -> UInt32 {
  let mut sum = 0U
  let mut v = vec
  let mut i = 0
  while v != 0U {
    if (v & 1U) != 0U {
      sum = sum ^ mat.unsafe_get(i)
    }
    v = v >> 1
    i += 1
  }
  sum
}

///|
fn gf2_matrix_square(
  square : FixedArray[UInt32],
  mat : FixedArray[UInt32],
) -> Unit {
  for n in 0..<32 {
    square[n] = gf2_matrix_times(mat, mat[n])
  }
}

///|
fn combine_with_poly(
  poly : UInt32,
  crc1 : UInt32,
  crc2 : UInt32,
  len2 : Int32,
) -> UInt32 {
  if len2 <= 0 {
    return crc1
  }
  let even = FixedArray::make(32, 0U)
  let odd = FixedArray::make(32, 0U)
  odd[0] = poly
  let mut row = 1U
  for n in 1..<32 {
    odd[n] = row
    row = row << 1
  }
  gf2_matrix_square(even, odd)
  gf2_matrix_square(odd, even)
  let mut c1 = crc1
  let mut rem = len2
  for ;; {
    gf2_matrix_square(even, odd)
    if (rem & 1) != 0 {
      c1 = gf2_matrix_times(even, c1)
    }
    rem = rem >> 1
    if rem == 0 {
      break
    }
    gf2_matrix_square(odd, even)
    if (rem & 1) != 0 {
      c1 = gf2_matrix_times(odd, c1)
    }
    rem = rem >> 1
    if rem == 0 {
      break
    }
  }
  c1 ^ crc2
}

///|
/// Combine two CRC32-IEEE checksums (`crc(a)` and `crc(b)` where `len(b) == len2`)
/// into `crc(a + b)` in O(log len2) time.
pub fn crc32_combine(crc1 : UInt32, crc2 : UInt32, len2 : Int32) -> UInt32 {
  combine_with_poly(POLY_CRC32_IEEE, crc1, crc2, len2)
}

///|
/// Combine two CRC32C (Castagnoli) checksums into `crc(a + b)` in O(log len2) time.
pub fn crc32c_combine(crc1 : UInt32, crc2 : UInt32, len2 : Int32) -> UInt32 {
  combine_with_poly(POLY_CRC32C, crc1, crc2, len2)
}
