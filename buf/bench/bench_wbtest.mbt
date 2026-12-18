///|
test "bytebuf matches core buffer byte-for-byte" {
  let b = @buf.ByteBuf(capacity=64)
  let c = @buffer.Buffer(capacity=64)
  assert_eq(push_u32_buf(b), push_u32_core(c))
  assert_eq(b.to_bytes(), c.to_bytes())
  assert_eq(push_u64_buf(b), push_u64_core(c))
  assert_eq(b.to_bytes(), c.to_bytes())
  let chunk = Bytes::makei(4096, i => (i * 31 + 7).to_byte())
  assert_eq(push_bytes_buf(b, chunk), push_bytes_core(c, chunk))
  assert_eq(b.to_bytes(), c.to_bytes())
}
