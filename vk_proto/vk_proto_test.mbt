///|
test "readonly command classification" {
  assert_true(@vk_proto.is_readonly([Text("get"), Text("k")]))
  assert_true(@vk_proto.is_readonly([Text("MEMORY"), Text("usage"), Text("k")]))
  assert_false(@vk_proto.is_readonly([Text("SET"), Text("k"), Text("v")]))
  assert_false(@vk_proto.is_readonly([Text("MEMORY"), Text("PURGE")]))
  assert_true(
    @vk_proto.is_pipeline_readonly([
      [Text("GET"), Text("a")],
      [Text("HGETALL"), Text("h")],
    ]),
  )
  assert_false(
    @vk_proto.is_pipeline_readonly([
      [Text("GET"), Text("a")],
      [Text("INCR"), Text("c")],
    ]),
  )
}

///|
test "cluster key_slot CRC16 and hash tags" {
  // Known Redis/Valkey CRC16 slot: "123456789" -> 0x31C3 & 0x3FFF = 12739
  assert_eq(@vk_proto.key_slot_bytes(b"123456789"), 12739)
  assert_eq(
    @vk_proto.key_slot("{user1000}.following"),
    @vk_proto.key_slot("{user1000}.followers"),
  )
  assert_eq(@vk_proto.key_slot("foo{{bar}}"), @vk_proto.key_slot("{bar"))
  assert_eq(
    @vk_proto.key_slot("foo{}bar"),
    @vk_proto.key_slot_bytes(b"foo{}bar"),
  )
}

///|
test "control command guard" {
  assert_true(@vk_proto.is_control_cmd([Text("multi")]))
  assert_true(@vk_proto.is_control_cmd([Text("SELECT"), Int(1L)]))
  assert_true(
    @vk_proto.is_control_cmd([Text("CLIENT"), Text("setname"), Text("a")]),
  )
  assert_false(@vk_proto.is_control_cmd([Text("CLIENT"), Text("ID")]))
  assert_false(@vk_proto.is_control_cmd([Text("GET"), Text("k")]))
}
