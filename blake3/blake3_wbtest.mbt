///|
test "whitebox power-of-two MiB block size check" {
  try! check_block_size(MIN_SIZE)
  try! check_block_size(MIN_SIZE * 2)
  try! check_block_size(MIN_SIZE * 4)
}
