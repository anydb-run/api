///|
fn[T : @icode.Encode] ico_encode(v : T, out : @icode.Out) -> Bytes {
  @icode.encode_with_out(v, out)
}

///|
fn[T : @icode.Decode] ico_decode(raw : Bytes) -> T {
  try! @icode.decode(raw)
}

///|
fn[T : @protobuf.Write + @protobuf.Sized] pb_encode(v : T) -> Bytes {
  let cap = @protobuf.size_of(v).reinterpret_as_int()
  let buf = @buffer.Buffer(capacity=cap)
  try! @protobuf.Write::write(v, buf)
  buf.to_bytes()
}

///|
fn[T : @protobuf.Read] pb_decode(raw : Bytes) -> T {
  let r : &@protobuf.Reader = @protobuf.BytesReader::from_bytes(raw)
  let lr = @protobuf.LimitedReader(r)
  try! @protobuf.Read::read_with_limit(lr)
}

///|
fn[T : @json.ToJson] json_encode(v : T) -> Bytes {
  @utf8.encode(@json.to_json(v).stringify())
}

///|
fn[T : @json.FromJson] json_decode(raw : Bytes) -> T {
  let s = try! @utf8.decode(raw)
  let j = try! @json.parse(s)
  try! @json.from_json(j)
}

///|
fn fnv64_hex(b : Bytes) -> String {
  let mut h = 0xCBF2_9CE4_8422_2325UL
  for i in 0..<b.length() {
    h = h ^ b[i].to_uint64()
    h = h * 0x0100_0000_01B3UL
  }
  let hex = "0123456789abcdef"
  let buf = StringBuilder()
  for i = 15; i >= 0; i = i - 1 {
    let nib = ((h >> (i * 4)) & 0xFUL).to_int()
    buf.write_char(hex[nib].to_int().unsafe_to_char())
  }
  buf.to_string()
}
