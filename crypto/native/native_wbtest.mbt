///|
test "AES-GCM NIST zero key, scalar agreement, reject modified tag" {
  let key = Bytes::make(16, 0)
  let iv = Bytes::make(12, 0)
  let expected = b"\x03\x88\xda\xce\x60\xb6\xa3\x92\xf3\x28\xc2\xb9\x71\xb2\xfe\x78\xab\x6e\x47\xd4\x2c\xec\x13\xbd\xf5\x3a\x67\xb2\x12\x57\xbd\xdf"
  assert_eq(seal(key, iv, b"", key), Some(expected))
  let raw = FixedArray::make(32, b'\x00')
  assert_true(crypt(key, iv, b"", 0, raw, 16, false, true))
  assert_eq(raw.unsafe_reinterpret_as_bytes(), expected)
  assert_eq(unseal(key, iv, b"", expected), Some(key))
  raw[30] = 0
  assert_true(unseal(key, iv, b"", raw.unsafe_reinterpret_as_bytes()) is None)
  assert_true(unseal(key, iv, b"x", expected) is None)
}

///|
test "RFC 7748 X25519 first iteration" {
  let b = FixedArray::make(32, b'\x00')
  b[0] = 9
  let x = b.unsafe_reinterpret_as_bytes()
  assert_eq(
    x25519(x, x),
    Some(
      b"\x42\x2c\x8e\x7a\x62\x27\xd7\xbc\xa1\x35\x0b\x3e\x2b\xb7\x27\x9f\x78\x97\xb8\x7b\xb6\x85\x4b\x78\x3c\x60\xe8\x03\x11\xae\x30\x79",
    ),
  )
  assert_true(x25519(x, Bytes::make(32, 0)) is None)
}

///|
test "parallel AES-GCM and scalar agree across counter, block, and record boundaries" {
  let key = b"0123456789abcdef"
  let header = b"\x17\x03\x03\x00\x40"
  for
    size in [
      0, 1, 15, 16, 17, 63, 64, 65, 127, 128, 129, 1060, 1200, 4095, 4096, 4097,
      16384,
    ] {
    let text = Bytes::makei(size, i => (i * 13 + 7).to_byte())
    let iv = Bytes::makei(12, i => {
      if i == 11 {
        size.to_byte()
      } else if i == 10 {
        (size >> 8).to_byte()
      } else {
        0
      }
    })
    let raw = FixedArray::make(size + 16, b'\x00')
    raw.blit_from_bytesview(0, text)
    assert_true(crypt(key, iv, header, header.length(), raw, size, false, true))
    let wire = raw.unsafe_reinterpret_as_bytes()
    assert_eq(seal(key, iv, header, text), Some(wire))
    assert_eq(unseal(key, iv, header, wire), Some(text))
  }
}
