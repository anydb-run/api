///|
test "HTTP/3 frame lengths cross QUIC integer boundaries" {
  let scratch = @mux.FrameBuf::new()
  assert_eq(frame(scratch, true, b"abc").to_owned(), b"\x01\x03abc")
  assert_eq(
    frame(scratch, false, Bytes::make(64, 0))[:3].to_owned(),
    b"\x00\x40\x40",
  )
  assert_eq(
    frame(scratch, false, Bytes::make(16384, 0))[:5].to_owned(),
    b"\x00\x80\x00\x40\x00",
  )
}

///|
test "SETTINGS accepts unknown ids, rejects duplicates and incomplete values" {
  validate_settings(b"\x01\x00\x40\xff\x40\x88")
  for data in [b"\x01", b"\x02\x00", b"\x01\x00\x01\x01", b"\xc0\x00"] {
    assert_true((Some(validate_settings(data)) catch { _ => None }) is None)
  }
}
