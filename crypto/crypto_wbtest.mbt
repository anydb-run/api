///|
test "hex and base64 roundtrip" {
  let raw = b"\x00\x01\xfe\xff"
  assert_eq(hex_encode(raw), "0001feff")
  let b64 = base64_encode(raw)
  assert_eq(base64_decode(b64), raw)
}
