///|
test "vk error is_transport classification" {
  assert_true(VkError::Closed.is_transport())
  assert_true(VkError::Transport("eof").is_transport())
  assert_false(VkError::Timeout.is_transport())
  assert_false(VkError::Server("ERR unknown").is_transport())
}

///|
fn route_key_text(args : Array[@vk_proto.Arg]) -> String? {
  match extract_route_key_arg(@vk_proto.cmd_name(args), args) {
    Some(Text(s)) => Some(s)
    Some(_) => Some("<non-text>")
    None => None
  }
}

///|
test "cluster route key for numkeys, XINFO and plain commands" {
  let t = (s : String) => @vk_proto.Arg::Text(s)
  assert_eq(route_key_text([t("GET"), t("k")]), Some("k"))
  assert_eq(route_key_text([t("zunion"), t("2"), t("a"), t("b")]), Some("a"))
  assert_eq(route_key_text([t("ZINTER"), t("2"), t("a"), t("b")]), Some("a"))
  assert_eq(route_key_text([t("ZDIFF"), t("1"), t("a")]), Some("a"))
  assert_eq(route_key_text([t("ZINTERCARD"), t("1"), t("a")]), Some("a"))
  assert_eq(route_key_text([t("SINTERCARD"), t("1"), t("a")]), Some("a"))
  assert_eq(route_key_text([t("LMPOP"), t("1"), t("a"), t("LEFT")]), Some("a"))
  assert_eq(route_key_text([t("ZMPOP"), t("1"), t("a"), t("MIN")]), Some("a"))
  assert_eq(
    route_key_text([t("BLMPOP"), t("0"), t("1"), t("a"), t("LEFT")]),
    Some("a"),
  )
  assert_eq(
    route_key_text([t("BZMPOP"), t("0"), t("1"), t("a"), t("MIN")]),
    Some("a"),
  )
  assert_eq(route_key_text([t("XINFO"), t("STREAM"), t("s")]), Some("s"))
  assert_eq(route_key_text([t("XINFO"), t("HELP")]), None)
  assert_eq(
    route_key_text([t("EVAL"), t("return 1"), t("1"), t("ek")]),
    Some("ek"),
  )
  assert_eq(route_key_text([t("EVAL"), t("return 1"), t("0")]), None)
  assert_eq(
    route_key_text([t("XREAD"), t("COUNT"), t("1"), t("streams"), t("xs")]),
    Some("xs"),
  )
  assert_eq(route_key_text([t("PING")]), None)
}

///|
test "cluster prepare_item hashes non-string keys and classifies once" {
  let item = prepare_item(0, [Text("GET"), Int(12345L)], None)
  assert_eq(item.slot, @vk_proto.key_slot("12345"))
  assert_true(item.ro)
  let w = prepare_item(3, [Text("set"), Double(1.5), Text("v")], None)
  assert_eq(w.slot, @vk_proto.key_slot("1.5"))
  assert_eq(w.orig_idx, 3)
  assert_false(w.ro)
  let pinned = prepare_item(0, [Text("GET"), Text("a")], Some(77))
  assert_eq(pinned.slot, 77)
  let rejected : Result[ClusterItem, VkError] = Ok(
    prepare_item(0, [Text("SUBSCRIBE"), Text("c")], None),
  ) catch {
    e => Err(e)
  }
  assert_true(rejected is Err(Protocol(_)))
}

///|
test "INFO server prefers Valkey and supports Redis" {
  assert_eq(
    parse_server_version(
      "# Server\r\nredis_version:7.2.4\r\nvalkey_version:8.1.0\r\n",
    ),
    "8.1.0",
  )
  assert_eq(parse_server_version("redis_version:7.4.0\n"), "7.4.0")
  assert_true(
    (Ok(parse_server_version("valkey_version:\r\n")) catch { e => Err(e) })
    is Err(Decode(_)),
  )
}
