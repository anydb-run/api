///|
test "roundtrip log across icode protobuf json" {
  let logs = gen_logs(32)
  let out = @icode.Out::new()
  let b_ico = ico_encode(logs, out)
  let d_ico : Logs = ico_decode(b_ico)
  assert_eq(d_ico, logs)
  let b_pb = pb_encode(logs)
  let d_pb : Logs = pb_decode(b_pb)
  assert_eq(d_pb, logs)
  let b_js = json_encode(logs)
  let d_js : Logs = json_decode(b_js)
  assert_eq(d_js, logs)
}

///|
test "roundtrip mesh across icode protobuf json" {
  let mesh = gen_mesh(64)
  let out = @icode.Out::new()
  let b_ico = ico_encode(mesh, out)
  let d_ico : Mesh = ico_decode(b_ico)
  assert_eq(d_ico, mesh)
  let b_pb = pb_encode(mesh)
  let d_pb : Mesh = pb_decode(b_pb)
  assert_eq(d_pb, mesh)
  let b_js = json_encode(mesh)
  let d_js : Mesh = json_decode(b_js)
  assert_eq(d_js, mesh)
}

///|
test "roundtrip mk48 across icode protobuf json" {
  let mk = gen_mk48(16)
  let out = @icode.Out::new()
  let b_ico = ico_encode(mk, out)
  let d_ico : Updates = ico_decode(b_ico)
  assert_eq(d_ico, mk)
  let b_pb = pb_encode(mk)
  let d_pb : Updates = pb_decode(b_pb)
  assert_eq(d_pb, mk)
  let b_js = json_encode(mk)
  let d_js : Updates = json_decode(b_js)
  assert_eq(d_js, mk)
}

///|
test "roundtrip minecraft across icode protobuf json" {
  let mc = gen_players(16)
  let out = @icode.Out::new()
  let b_ico = ico_encode(mc, out)
  let d_ico : Players = ico_decode(b_ico)
  assert_eq(d_ico, mc)
  let b_pb = pb_encode(mc)
  let d_pb : Players = pb_decode(b_pb)
  assert_eq(d_pb, mc)
  let b_js = json_encode(mc)
  let d_js : Players = json_decode(b_js)
  assert_eq(d_js, mc)
}
