///|
test "native C force scalar toggle" {
  let hw = detect_level_code()
  set_force_scalar(false)
  assert_eq(active_level_code(), hw)
  set_force_scalar(true)
  assert_eq(active_level_code(), 0)
  let buf = Bytes::make(80, b'x')
  assert_eq(find_byte(buf, 0, 80, b'x'), 0)
  assert_eq(find_byte(buf, 0, 80, b'z'), -1)
  assert_true(is_all_ascii(buf, 0, 80))
  set_force_scalar(false)
  assert_eq(active_level_code(), hw)
}
