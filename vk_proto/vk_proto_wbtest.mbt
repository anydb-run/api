///|
test "ToArg and FromResp traits" {
  let a : &ToArg = "hello"
  let b : &ToArg = 99L
  assert_eq(a.to_arg(), Text("hello"))
  assert_eq(b.to_arg(), Int(99L))
  let opt_none : String? = FromResp::from_resp(Null)
  let opt_some : String? = FromResp::from_resp(Bulk(b"ok"))
  assert_eq(opt_none, None)
  assert_eq(opt_some, Some("ok"))
}

///|
fn encode_command(args : ArrayView[Arg]) -> Bytes {
  let buf = @buf.ByteBuf()
  encode_command_into(buf, args)
  buf.to_bytes()
}

///|
fn encode_pipeline(commands : ArrayView[Array[Arg]]) -> Bytes {
  let buf = @buf.ByteBuf()
  encode_pipeline_into(buf, commands)
  buf.to_bytes()
}

///|
fn decode_all(data : BytesView) -> Array[Resp] raise RespError {
  let stack : Array[PartialFrame] = []
  let (out, cursor) = drain_source(View(data), data.length(), stack)
  if cursor < data.length() || !stack.is_empty() {
    raise RespError("truncated RESP frame")
  }
  out
}

///|
fn Decoder::pending_length(self : Decoder) -> Int32 {
  self.buf.length()
}

///|
test "double args encode valkey float text" {
  let inf = 1.0 / 0.0
  assert_eq(encode_command([Double(inf)]), b"*1\r\n$3\r\ninf\r\n")
  assert_eq(encode_command([Double(-inf)]), b"*1\r\n$4\r\n-inf\r\n")
  assert_eq(encode_command([Double(0.0 / 0.0)]), b"*1\r\n$3\r\nnan\r\n")
  assert_eq(encode_command([Double(2.5)]), b"*1\r\n$3\r\n2.5\r\n")
}

///|
test "key_slot_arg hashes non-string keys by wire text" {
  assert_eq(key_slot_arg(Int(42L)), key_slot("42"))
  assert_eq(key_slot_arg(Double(2.5)), key_slot("2.5"))
  assert_eq(key_slot_arg(Double(1.0 / 0.0)), key_slot("inf"))
  assert_eq(key_slot_arg(Bool(true)), key_slot("1"))
  assert_eq(key_slot_arg(Bytes(b"abc")), key_slot("abc"))
}

///|
test "pubsub and tx command predicate" {
  assert_true(is_pubsub_or_tx_cmd([Text("subscribe"), Text("c")]))
  assert_true(is_pubsub_or_tx_cmd([Text("SUNSUBSCRIBE")]))
  assert_true(is_pubsub_or_tx_cmd([Bytes(b"multi")]))
  assert_true(is_pubsub_or_tx_cmd([Text("EXEC")]))
  assert_true(is_pubsub_or_tx_cmd([Text("Discard")]))
  assert_false(is_pubsub_or_tx_cmd([Text("WATCH"), Text("k")]))
  assert_false(is_pubsub_or_tx_cmd([Text("AUTH"), Text("p")]))
  assert_false(is_pubsub_or_tx_cmd([Text("SELECT"), Int(1L)]))
  assert_false(is_pubsub_or_tx_cmd([Text("PUBLISH"), Text("c"), Text("m")]))
  assert_false(is_pubsub_or_tx_cmd([]))
}

///|
test "resp3 encode and streaming decode across splits" {
  let wire = encode_pipeline([
    [Text("PING")],
    [Text("SET"), Text("k"), Int(123L)],
  ])
  assert_eq(
    wire, b"*1\r\n$4\r\nPING\r\n*3\r\n$3\r\nSET\r\n$1\r\nk\r\n$3\r\n123\r\n",
  )
  let payload = b"+OK\r\n:42\r\n#t\r\n,3.5\r\n_\r\n$3\r\nfoo\r\n*2\r\n$1\r\na\r\n:7\r\n%1\r\n$1\r\nx\r\n$1\r\ny\r\n>2\r\n$7\r\nmessage\r\n$2\r\nhi\r\n"
  let dec = Decoder()
  let out : Array[Resp] = []
  for i in 0..<payload.length() {
    for r in dec.feed(payload[i:i + 1]) {
      out.push(r)
    }
  }
  assert_eq(dec.pending_length(), 0)
  assert_eq(out.length(), 9)
  assert_eq(out[0], Simple("OK"))
  assert_eq(out[1], Int(42L))
  assert_eq(out[2], Bool(true))
  assert_eq(out[3], Double(3.5))
  assert_eq(out[4], Null)
  assert_eq(out[5], Bulk(b"foo"))
  assert_eq(
    (FromResp::from_resp(out[7]) : Map[String, String]),
    Map([("x", "y")]),
  )
  assert_true(out[8] is Push(_))
}

///|
test "binary ToArg BytesView and generic FromResp Map[Bytes, Bytes]" {
  let raw_key = b"bin:\x00\xff\xfe"
  let raw_val = b"val:\x00\x80\xff"
  let args : ReadOnlyArray[Arg] = [
    Text("SET"),
    ToArg::to_arg(raw_key[:]),
    ToArg::to_arg(raw_val[:]),
    Text("PX"),
    Int(1000L),
  ]
  let wire = encode_command(args)
  let dec = Decoder()
  let parsed = dec.feed(wire)
  guard parsed is [Array(items)] else { fail("expected encoded command array") }
  assert_eq(items[1].as_bytes(), Some(raw_key))
  assert_eq(items[2].as_bytes(), Some(raw_val))

  // Decode RESP3 Map directly into Map[Bytes, Bytes] without lossy UTF-8 conversion
  let map_resp = Resp::Map([(Bulk(raw_key), Bulk(raw_val))])
  let decoded : Map[Bytes, Bytes] = FromResp::from_resp(map_resp)
  assert_eq(decoded.get(raw_key), Some(raw_val))
}

///|
test "vk_proto round 2 regressions" {
  // decode_all rejects truncated frames
  let t1 : Result[Array[Resp], _] = Ok(decode_all(b"$5\r\nhi")) catch {
    e => Err(e)
  }
  assert_true(t1 is Err(RespError(_)))
  let t2 : Result[Array[Resp], _] = Ok(decode_all(b"+OK\r\n$5\r\nhi")) catch {
    e => Err(e)
  }
  assert_true(t2 is Err(RespError(_)))

  // RESP3 non-nullable prefix types reject -1 length
  for wire in [b"|-1\r\n", b"!-1\r\n", b"%-1\r\n"] {
    let r : Result[Array[Resp], _] = Ok(decode_all(wire)) catch { e => Err(e) }
    assert_true(r is Err(RespError(_)))
  }

  // FromResp Map rejects odd-length Array
  let odd = Resp::Array([Simple("only_key")])
  let bad_map : Result[Map[String, String], _] = Ok(FromResp::from_resp(odd)) catch {
    e => Err(e)
  }
  assert_true(bad_map is Err(RespError(_)))

  // Incremental stack decoder handles nested Array/Map/Attr/Verbatim split in 2-byte chunks
  let wire = b"|1\r\n+meta\r\n:7\r\n*2\r\n%1\r\n+k\r\n=10\r\ntxt:hello!\r\n$3\r\nbar\r\n"
  let dec = Decoder()
  let parsed : Array[Resp] = []
  let mut i = 0
  while i < wire.length() {
    let end = if i + 2 <= wire.length() { i + 2 } else { wire.length() }
    for v in dec.feed(wire[i:end]) {
      parsed.push(v)
    }
    i = end
  }
  assert_eq(dec.pending_length(), 0)
  assert_eq(parsed, [
    Array([Map([(Simple("k"), Verbatim("txt", b"hello!"))]), Bulk(b"bar")]),
  ])
}
