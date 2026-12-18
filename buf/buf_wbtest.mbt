///|
test "whitebox reserve_grow" {
  let b = ByteBuf(capacity=0)
  b.reserve(512)
  assert_true(b.capacity() >= 512)
}
