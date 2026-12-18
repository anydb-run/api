///|
test "crc16 standard vectors and streaming" {
  let vec = b"123456789"
  assert_eq(@crc.crc16_xmodem(b""), (0x0000 : UInt16))
  assert_eq(@crc.crc16_xmodem(vec), (0x31c3 : UInt16))
  assert_eq(@crc.crc16_ccitt(b""), (0xffff : UInt16))
  assert_eq(@crc.crc16_ccitt(vec), (0x29b1 : UInt16))
  // Streaming split chunks and reset match one-shot
  let x = @crc.Crc16::xmodem()
  x.update(vec[:4])
  x.update(vec[4:7])
  x.update(vec[7:])
  assert_eq(x.finalize(), (0x31c3 : UInt16))
  x.reset()
  x.update(vec)
  assert_eq(x.finalize(), (0x31c3 : UInt16))
  let c = @crc.Crc16::ccitt()
  c.update(vec[:3])
  c.update(vec[3:])
  assert_eq(c.finalize(), (0x29b1 : UInt16))
}

///|
test "crc32 IEEE and Castagnoli vectors, slicing-by-4 boundaries, and combine" {
  let vec = b"123456789"
  assert_eq(@crc.crc32(b""), 0x0000_0000U)
  assert_eq(@crc.crc32(vec), 0xcbf4_3926U)
  assert_eq(@crc.crc32c(b""), 0x0000_0000U)
  assert_eq(@crc.crc32c(vec), 0xe306_9283U)

  // Sub-slice view offset & tail lengths 0, 1, 2, 3, 4, 7, 13
  let padded = b"xx123456789yy"
  assert_eq(@crc.crc32(padded[2:11]), 0xcbf4_3926U)
  assert_eq(@crc.crc32c(padded[2:11]), 0xe306_9283U)

  // Streaming IEEE + combine
  let a = b"Hello, "
  let b = b"Valkey & PostgreSQL!"
  let full = b"Hello, Valkey & PostgreSQL!"
  let st = @crc.Crc32::ieee()
  st.update(a)
  st.update(b)
  assert_eq(st.finalize(), @crc.crc32(full))
  assert_eq(
    @crc.crc32_combine(@crc.crc32(a), @crc.crc32(b), b.length()),
    @crc.crc32(full),
  )
  assert_eq(@crc.crc32_combine(@crc.crc32(a), 0U, 0), @crc.crc32(a))

  // Streaming Castagnoli + combine
  let stc = @crc.Crc32::castagnoli()
  stc.update(a[:3])
  stc.update(a[3:])
  stc.update(b)
  assert_eq(stc.finalize(), @crc.crc32c(full))
  stc.reset()
  stc.update(full)
  assert_eq(stc.finalize(), @crc.crc32c(full))
  assert_eq(
    @crc.crc32c_combine(@crc.crc32c(a), @crc.crc32c(b), b.length()),
    @crc.crc32c(full),
  )
}
