///|
fn hex_encode_bench(bytes : Bytes) -> String {
  let digits = "0123456789abcdef"
  let sb = StringBuilder()
  for b in bytes {
    let v = b.to_int()
    sb.write_char(digits[(v >> 4) & 0xF].to_int().unsafe_to_char())
    sb.write_char(digits[v & 0xF].to_int().unsafe_to_char())
  }
  sb.to_string()
}

///|
fn hex_decode_bench(hex : String) -> Bytes {
  let n = hex.length() / 2
  let arr = FixedArray::make(n, b'\x00')
  fn nib(c : UInt16) -> Int32 {
    let v = c.to_int()
    if v >= '0'.to_int() && v <= '9'.to_int() {
      v - '0'.to_int()
    } else {
      v - 'a'.to_int() + 10
    }
  }

  for i in 0..<n {
    let hi = nib(hex.unsafe_get(i * 2))
    let lo = nib(hex.unsafe_get(i * 2 + 1))
    arr.unsafe_set(i, ((hi << 4) | lo).to_byte())
  }
  Bytes::from_array(arr)
}

///|
fn[T : @icode.Encode + @icode.Decode + Eq + Debug] assert_rust_parity_bench(
  v : T,
  rust_hex : String,
) -> Unit raise {
  let encoded = @icode.encode(v)
  assert_eq(hex_encode_bench(encoded), rust_hex)
  let decoded : T = @icode.decode(hex_decode_bench(rust_hex))
  assert_eq(decoded, v)
}

///|
fn gen_logs_det(n : Int32) -> Logs {
  let users : Array[String] = ["-", "alice", "bob", "carmen", "david"]
  let methods : Array[String] = ["GET", "POST", "PUT", "DELETE"]
  let routes : Array[String] = [
    "/api/login", "/img/logo.svg", "/css/app.css", "/index.html",
  ]
  let logs : Array[Log] = []
  let mut state = 0x1234_5678U
  for i in 0..<n {
    state = state * 1664525U + 1013904223U
    let b0 = (state & 0xFFU).to_byte()
    let b1 = ((state >> 8) & 0xFFU).to_byte()
    let b2 = ((state >> 16) & 0xFFU).to_byte()
    let b3 = ((state >> 24) & 0xFFU).to_byte()
    let u = users[i % users.length()]
    let m = methods[i / 3 % methods.length()]
    let r = routes[(state % routes.length().reinterpret_as_uint()).reinterpret_as_int()]
    let req = "\{m} \{r} HTTP/2"
    let day = i % 28 + 1
    let min = i % 60
    let day_s = if day < 10 { "0\{day}" } else { "\{day}" }
    let min_s = if min < 10 { "0\{min}" } else { "\{min}" }
    let date = "\{day_s}/Jan/2025:12:\{min_s}:00 +0000"
    let code = if i % 7 == 0 { (404 : UInt16) } else { (200 : UInt16) }
    let size = state.to_uint64() * 97UL % 10_000_000UL
    logs.push({
      address: { x0: b0, x1: b1, x2: b2, x3: b3, },
      identity: "-",
      userid: u,
      date,
      request: req,
      code,
      size,
    })
  }
  { logs, }
}

///|
test "codegen wire-format parity and schema evolution with Rust icode" {
  assert_rust_parity_bench(UnitS::{ }, "0001")
  assert_rust_parity_bench(PairT(42, "pair"), "2a0000000004706169720a0a02")
  assert_rust_parity_bench(
    OuterR::{ inner: { x: 7, y: -9, }, flag: true, items: [1, 2, 3, 4], },
    "07000000f7ffffff0104010000000200000003000000040000000f1a020a0805",
  )
  assert_rust_parity_bench([Red, Green, Blue, Red], "040001020000")
  assert_rust_parity_bench(
    Array::makei(16, i => {
      match i % 3 {
        0 => Color::Red
        1 => Color::Green
        _ => Color::Blue
      }
    }),
    "1003002449922400",
  )
  assert_rust_parity_bench(SingleE::Only(99), "6300000000")
  assert_rust_parity_bench(
    [Dot, Circle(r=2.5), Rect(3, 4), Dot],
    "04000102000000000000000440030000000400000000",
  )

  let v1 : EvoV1 = { a: 10, b: "v1", }
  let v2 : EvoV2 = { a: 10, b: "v1", extra: [9, 8], }
  assert_rust_parity_bench(v1, "0a000000000276310a0802")
  assert_rust_parity_bench(v2, "0a000000000276310209000000080000000e1102")
  assert_eq(EvoV1::icode_decode(@icode.encode(v2)), v1)
  assert_eq(EvoV2::icode_decode(@icode.encode(v1)), {
    a: 10,
    b: "v1",
    extra: [],
  })

  let logs200 = @icode.encode(gen_logs_det(200))
  assert_eq(logs200.length(), 7363)
  assert_eq(fnv64_hex(logs200), "55a6ac55a4b2b37d")
}
