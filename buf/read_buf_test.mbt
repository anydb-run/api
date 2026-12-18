///|
test "ReadBuf releases owned reads and preserves snapshots across split CRLF" {
  let rb = @buf.ReadBuf(warm_capacity=8, max_idle_capacity=16)
  rb.push_owned(Bytes::make(65536, 0xff))
  assert_eq(rb.capacity(), 65536)
  rb.consume(65536)
  assert_eq(rb.capacity(), 0)
  let first = b"payload\r"
  rb.push_owned(first)
  let snapshot = rb.to_bytes()
  rb.consume(7)
  rb.push_owned(b"\nnext\r\n")
  assert_eq(rb.find_crlf(0), Some(0))
  let joined = rb.to_bytes()
  rb.clear()
  rb.push(b"replaced")
  assert_eq(joined, b"\r\nnext\r\n")
  assert_eq(snapshot, b"payload\r")
}

///|
test "ReadBuf sliding window, compaction, grow, and idle shrink" {
  let rb = @buf.ReadBuf(warm_capacity=8, max_idle_capacity=16)
  assert_true(rb.is_empty())
  rb.push(b"hello")
  rb.push(b"\r\nworld")
  assert_eq(rb.find_byte(0, b'w'), Some(7))
  assert_eq(rb.find_crlf(0), Some(5))
  assert_eq(rb.slice_bytes(0, 5), b"hello")
  rb.consume(7)
  assert_eq(rb.slice_bytes(0, 5), b"world")
  // Compaction should keep capacity when shifted window fits
  rb.push(b"123")
  assert_eq(rb.to_bytes(), b"world123")
  // Push large payload to trigger growth beyond max_idle_capacity
  rb.push(b"0123456789abcdefghijklmnopqrstuvwxyz")
  assert_true(rb.capacity() > 16)
  rb.consume(rb.length())
  assert_true(rb.is_empty())
  assert_eq(rb.capacity(), 8)
}

///|
test "ReadBuf zero-copy BE/LE readers and ensure_writable" {
  let rb = @buf.ReadBuf(warm_capacity=8, max_idle_capacity=32)
  rb.push(
    b"\x12\x34\x80\x00\x00\x01\xde\xad\xbe\xef\x01\x02\x03\x04\x05\x06\x07\x08",
  )
  assert_eq(rb.read_uint16_be(0), 0x1234)
  assert_eq(rb.read_uint16_le(0), 0x3412)
  assert_eq(rb.read_int32_be(2), -2147483647)
  assert_eq(rb.read_uint32_be(6), 0xDEAD_BEEFU)
  assert_eq(rb.read_uint32_le(6), 0xEFBE_ADDEU)
  assert_eq(rb.read_int32_le(6), 0xEFBE_ADDEU.reinterpret_as_int())
  assert_eq(rb.read_int64_be(10), 0x0102_0304_0506_0708L)
  assert_eq(rb.read_int64_le(10), 0x0807_0605_0403_0201L)
}

///|
test "ReadBuf parse_ascii_int64 and find_crlf edge cases" {
  let rb = @buf.ReadBuf()
  rb.push(
    b"abc\n123\r\n-42\r\n9223372036854775807\r\n-9223372036854775808\r\n9223372036854775808\r\n-\r\n",
  )
  // Standalone \n at index 3 must not be treated as \r\n
  assert_eq(rb.find_crlf(0), Some(7))
  assert_eq(rb.parse_ascii_int64(4, 3), Some(123L))
  assert_eq(rb.parse_ascii_int64(9, 3), Some(-42L))
  assert_eq(rb.parse_ascii_int64(14, 19), Some(9223372036854775807L))
  assert_eq(rb.parse_ascii_int64(35, 20), Some(-9223372036854775808L))
  // Overflow, bare '-', out-of-bounds, and non-digit return None
  assert_eq(rb.parse_ascii_int64(57, 19), None)
  assert_eq(rb.parse_ascii_int64(78, 1), None)
  assert_eq(rb.parse_ascii_int64(0, 3), None)
  assert_eq(rb.parse_ascii_int64(0, 0), None)
  assert_eq(rb.parse_ascii_int64(0, rb.length() + 1), None)

  // Standalone BytesView parser including non-zero slice offsets
  let sample = b"xx-9876543210yy"
  assert_eq(@buf.parse_ascii_int64(sample[2:13]), Some(-9876543210L))
  assert_eq(@buf.parse_ascii_int64(b"0"), Some(0L))
  assert_eq(@buf.parse_ascii_int64(b""), None)
  assert_eq(@buf.parse_ascii_int64(b"12a"), None)
}

///|
test "ReadBuf SIMD find_crlf2, bounded scans, is_all_ascii, and ascii_to_string" {
  let rb = @buf.ReadBuf(warm_capacity=8, max_idle_capacity=64)
  rb.push(
    b"GET /hello/world?k=v HTTP/1.1\r\nHost: example.com\r\nContent-Length: 42\r\n\r\n{\"ok\":1}",
  )
  let head_end = rb.find_crlf2(0).unwrap()
  assert_eq(head_end, 68)
  assert_eq(rb.find_crlf2(head_end + 1), None)
  assert_true(rb.is_all_ascii(0, head_end))
  assert_eq(rb.find_crlf_in(0, head_end), Some(29))
  assert_eq(rb.find_crlf_in(31, 48), None)
  assert_eq(rb.find_byte_in(0, 29, b' '), Some(3))
  assert_eq(rb.find_byte_in(0, 29, b':'), None)
  assert_eq(rb.ascii_to_string(4, 16), "/hello/world?k=v")
  assert_eq(rb.ascii_to_string(0, 0), "")
  assert_true(rb.equals_ascii_ignore_case(31, 4, b"host"))
  assert_true(rb.equals_ascii_ignore_case(50, 14, b"content-length"))
  assert_true(!rb.equals_ascii_ignore_case(50, 14, b"content-type"))
  assert_eq(rb.bytes_view(0, 3).to_owned(), b"GET")

  // Test after consume (non-zero ReadBuf start offset) and across SIMD boundaries (0..64 bytes)
  rb.consume(31)
  assert_eq(rb.find_crlf2(0), Some(37))
  assert_true(rb.is_all_ascii(0, 37))

  for n in 0..<68 {
    let rb2 = @buf.ReadBuf()
    let raw = FixedArray::make(n + 6, b'a')
    raw[n] = b'\r'
    raw[n + 1] = b'\n'
    raw[n + 2] = b'\r'
    raw[n + 3] = b'\n'
    raw[n + 4] = b'z'
    raw[n + 5] = b'\x80'
    rb2.push(raw.unsafe_reinterpret_as_bytes())
    assert_eq(rb2.find_crlf2(0), Some(n))
    assert_true(rb2.is_all_ascii(0, n + 5))
    assert_true(!rb2.is_all_ascii(0, n + 6))
  }
}

///|
test "ReadBuf negative and Int32::max bounds checks and bytes_latin1_to_string" {
  let rb = @buf.ReadBuf()
  rb.push(b"abc\r\nxyz\r\n\r\n!")
  rb.consume(3)
  assert_eq(rb.find_byte(0x7FFF_FFFF, b'x'), None)
  assert_eq(rb.find_crlf(0x7FFF_FFFF), None)
  assert_eq(rb.find_crlf2(0x7FFF_FFFF), None)
  assert_eq(rb.parse_ascii_int64(0, 0x7FFF_FFFF), None)
  assert_eq(rb.parse_ascii_int64(-1, 2), None)
  assert_true(!rb.is_all_ascii(0, 0x7FFF_FFFF))
  assert_eq(rb.ascii_to_string(-1, 3), "")
  assert_eq(rb.ascii_to_string(0, 0x7FFF_FFFF), "")
  assert_eq(rb.bytes_view(-1, 3).length(), 0)
  assert_eq(rb.bytes_view(2, 0x7FFF_FFFF).length(), rb.length() - 2)
  assert_true(!rb.equals_ascii_ignore_case(-1, 2, b"xy"))
  assert_true(!rb.equals_ascii_ignore_case(9, 2, b"xy"))
  assert_eq(@buf.bytes_latin1_to_string(b"HelloWorld123!"), "HelloWorld123!")
  assert_eq(@buf.bytes_latin1_to_string(b"\x00\x7f\x80\xff").length(), 4)
  assert_eq(
    @buf.string_latin1_to_bytes(
      @buf.bytes_latin1_to_string(b"\x00\x7f\x80\xff"),
    ),
    b"\x00\x7f\x80\xff",
  )
  assert_eq(@buf.string_latin1_to_bytes(""), b"")
  rb.consume(0x7FFF_FFFF)
  assert_true(rb.is_empty())
}
