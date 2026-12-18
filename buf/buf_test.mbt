///|
test "write integers, patch, grow, and read back" {
  let b = @buf.ByteBuf(capacity=4)
  assert_true(b.is_empty())
  assert_eq(b.capacity(), 4)
  b.write_byte(b'\xAA')
  b.write_uint16_le(0x1234U.to_uint16())
  b.write_uint24_le(0xABCDEFU)
  b.write_uint32_le(0xDEAD_BEEFU)
  b.write_uint64_le(0x0102_0304_0506_0708UL)
  b.write_uint16_be(0xCAFEU.to_uint16())
  b.write_uint32_be(0xFEED_FACEU)
  b.write_uint64_be(0x1122_3344_5566_7788UL)
  assert_eq(b.length(), 32)

  // Patch the u32 at offset 6 (1 + 2 + 3)
  b.patch_uint32_le(6, 0x1122_3344U)
  b.patch_uint32_be(20, 0xCAFE_BABEU)
  let out = b.to_bytes()
  assert_eq(out.length(), 32)
  assert_eq(out[0], b'\xAA')
  assert_eq(@buf.read_uint16_le(out, 1), 0x1234)
  assert_eq(@buf.read_uint24_le(out, 3), 0xABCDEF)
  assert_eq(@buf.read_uint32_le(out, 6), 0x1122_3344U)
  assert_eq(@buf.read_uint64_le(out, 10), 0x0102_0304_0506_0708UL)
  assert_eq(@buf.read_uint16_be(out, 18), 0xCAFE)
  assert_eq(@buf.read_uint32_be(out, 20), 0xCAFE_BABEU)
  assert_eq(@buf.read_uint64_be(out, 24), 0x1122_3344_5566_7788UL)

  // Sliced BytesView (non-zero start_offset) must match full-buffer offsets
  let sliced = out[1:]
  assert_eq(@buf.read_uint16_le(sliced, 0), 0x1234)
  assert_eq(@buf.read_uint24_le(sliced, 2), 0xABCDEF)
  assert_eq(@buf.read_uint32_le(sliced, 5), 0x1122_3344U)
  assert_eq(@buf.read_uint64_le(sliced, 9), 0x0102_0304_0506_0708UL)
  assert_eq(@buf.read_uint16_be(sliced, 17), 0xCAFE)
  assert_eq(@buf.read_uint32_be(sliced, 19), 0xCAFE_BABEU)
  assert_eq(@buf.read_uint64_be(sliced, 23), 0x1122_3344_5566_7788UL)

  assert_eq(b.view().to_owned(), out)
  b.truncate(10)
  assert_eq(b.length(), 10)
  b.set_length(8)
  assert_eq(b.raw_data()[0], b'\xAA')
  b.clear()
  assert_true(b.is_empty())
  b.truncate(-5)
  assert_eq(b.length(), 0)
}

///|
test "write_fixedarray, write_bytesview, fourcc, and fixedarray helpers" {
  let b = @buf.ByteBuf()
  b.write_uint32_le(0x4646_4952U) // "RIFF"
  let fx : FixedArray[Byte] = [b'\x10', b'\x20', b'\x30', b'\x40']
  b.write_fixedarray(fx, 1, 2)
  b.write_bytesview(b"hello")
  let src = b"xxworldyy"
  b.write_bytesview(src[2:7])
  b.write_string_utf8("ascii")
  let sub = ">>α中😀<<"
  b.write_string_utf8(sub[2:sub.length() - 2])
  let out = b.to_bytes()
  assert_eq(@buf.read_uint32_le(out, 0), 0x4646_4952U)
  assert_eq(out[4], b'\x20')
  assert_eq(out[5], b'\x30')
  assert_eq(out[6:21], b"helloworldascii")
  assert_eq(out[21:], b"\xCE\xB1\xE4\xB8\xAD\xF0\x9F\x98\x80")

  let arr = FixedArray::make(16, b'\x00')
  @buf.fixedarray_write_uint32_le(arr, 0, 0xA1B2_C3D4U)
  @buf.fixedarray_write_uint64_le(arr, 4, 0x1122_3344_5566_7788UL)
  assert_eq(@buf.fixedarray_read_uint32_le(arr, 0), 0xA1B2_C3D4U)
  assert_eq(@buf.fixedarray_read_uint64_le(arr, 4), 0x1122_3344_5566_7788UL)
}

///|
test "write_ascii_int64 and utf8_byte_length" {
  assert_eq(@buf.utf8_byte_length(""), 0)
  assert_eq(@buf.utf8_byte_length("hello"), 5)
  assert_eq(@buf.utf8_byte_length("α中😀"), 9)
  let sliced = "--α中😀--"
  assert_eq(@buf.utf8_byte_length(sliced[2:sliced.length() - 2]), 9)
  let b = @buf.ByteBuf()
  b.write_ascii_int64(0L)
  b.write_byte(b',')
  b.write_ascii_int64(42L)
  b.write_byte(b',')
  b.write_ascii_int64(-123456L)
  b.write_byte(b',')
  b.write_ascii_int64(9223372036854775807L)
  b.write_byte(b',')
  b.write_ascii_int64(-9223372036854775808L)
  assert_eq(
    b.to_bytes(),
    b"0,42,-123456,9223372036854775807,-9223372036854775808",
  )
}
