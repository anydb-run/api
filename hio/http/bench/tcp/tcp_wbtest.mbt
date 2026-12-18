///|
test "find_content_length extracts decimal content-length with OWS" {
  let rb = @buf.ReadBuf()
  rb.push(b"Host: x\r\nContent-Length: 128\r\n\r\n")
  assert_eq(find_content_length(rb, rb.length() - 2), 128)
  let rb2 = @buf.ReadBuf()
  rb2.push(b"content-length:\t 256 \t\r\n")
  assert_eq(find_content_length(rb2, rb2.length()), 256)
}
