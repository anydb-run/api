///|
test "whitebox ReadBuf ensure_writable compaction and find long buffer" {
  let rb = ReadBuf(warm_capacity=8, max_idle_capacity=32)
  rb.push(b"0123456789012345678901234567890123456789\r\nOK")
  assert_eq(rb.find_byte(0, b'O'), Some(42))
  assert_eq(rb.find_crlf(0), Some(40))
  rb.ensure_writable(20)
  assert_true(rb.capacity() >= rb.length() + 20)
}
