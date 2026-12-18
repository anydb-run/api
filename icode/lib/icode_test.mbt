///|
fn[T : @lib.Encode + @lib.Decode + Eq + Debug] roundtrip(v : T) -> Unit raise {
  let raw = @lib.encode(v)
  let back : T = @lib.decode(raw)
  assert_eq(back, v)
}

///|
test "primitives roundtrip" {
  roundtrip(())
  roundtrip(true)
  roundtrip(false)
  roundtrip(b'\x00')
  roundtrip(b'\xFF')
  roundtrip((0 : Int16))
  roundtrip((-32768 : Int16))
  roundtrip((32767 : Int16))
  roundtrip((0 : UInt16))
  roundtrip((65535 : UInt16))
  roundtrip(0)
  roundtrip(-2147483648)
  roundtrip(2147483647)
  roundtrip(0U)
  roundtrip(4294967295U)
  roundtrip(0L)
  roundtrip(-9223372036854775808L)
  roundtrip(9223372036854775807L)
  roundtrip(0UL)
  roundtrip(18446744073709551615UL)
  roundtrip('a')
  roundtrip('中')
  roundtrip('🚀')
  roundtrip("")
  roundtrip("hello world")
  roundtrip("你好 🚀 café")
  roundtrip(b"\x00\x01\xFE\xFF")
}

///|
test "float and double bit-exact roundtrip including -0.0 and NaN" {
  let f_neg_zero : Float = -0.0
  let f_raw = @lib.encode(f_neg_zero)
  let f_back : Float = @lib.decode(f_raw)
  assert_eq(f_back.reinterpret_as_uint(), f_neg_zero.reinterpret_as_uint())

  let d_neg_zero : Double = -0.0
  let d_raw = @lib.encode(d_neg_zero)
  let d_back : Double = @lib.decode(d_raw)
  assert_eq(d_back.reinterpret_as_uint64(), d_neg_zero.reinterpret_as_uint64())

  let f_arr : Array[Float] = Array::makei(100, i => {
    if i % 17 == 0 {
      Float::reinterpret_from_uint(0x7FC0_0001U)
    } else {
      Float::from_double(i.to_double() * 0.25 - 10.0)
    }
  })
  let f_arr_raw = @lib.encode(f_arr)
  let f_arr_back : Array[Float] = @lib.decode(f_arr_raw)
  assert_eq(f_arr_back.length(), f_arr.length())
  for i in 0..<f_arr.length() {
    assert_eq(
      f_arr_back[i].reinterpret_as_uint(),
      f_arr[i].reinterpret_as_uint(),
    )
  }

  let d_arr : Array[Double] = Array::makei(80, i => i.to_double() * 1.125 - 30.0)
  roundtrip(d_arr)
}

///|
test "byte packing modes across SIMD and scalar boundaries" {
  for n in [0, 1, 7, 8, 15, 16, 17, 31, 32, 33, 63, 64, 65, 200] {
    roundtrip(Array::make(n, b'\x42'))
    roundtrip(Array::makei(n, i => if i % 2 == 0 { b'\x10' } else { b'\x11' }))
    roundtrip(Array::makei(n, i => (0x30 + i % 4).to_byte()))
    roundtrip(Array::makei(n, i => (0x50 + i % 16).to_byte()))
    roundtrip(
      Array::makei(n, i => {
        if i == 25 || i == 99 || i == 150 {
          b'\x05'
        } else {
          (0xF8 + i % 10).to_byte()
        }
      }),
    )
    roundtrip(Array::makei(n, i => ((i * 37) & 0xFF).to_byte()))
    roundtrip(Array::makei(n, i => i % 3 == 0))
  }
}

///|
test "integer packing modes signed and unsigned" {
  let u16s = Array::makei(128, i => (1000 + i % 7).to_uint16())
  roundtrip(u16s)
  let u16s_wide = Array::makei(128, i => (i * 513).to_uint16())
  roundtrip(u16s_wide)
  let i16s = Array::makei(128, i => Int16::from_int(-500 + i * 3))
  roundtrip(i16s)

  let ints_const = Array::make(40, -123456)
  roundtrip(ints_const)
  let ints_narrow = Array::makei(100, i => -1000000 + i % 12)
  roundtrip(ints_narrow)
  let ints_wide = Array::makei(100, i => (i * 1234567) ^ -0x12345678)
  roundtrip(ints_wide)

  let u64s = Array::makei(80, i => 0x0001_0000_0000_0000UL + i.to_uint64())
  roundtrip(u64s)
  let i64s = Array::makei(80, i => -1000000000000L + i.to_int64() * 7L)
  roundtrip(i64s)
}

///|
test "string modes empty, const, dict, raw, unicode" {
  let empty : Array[String] = []
  roundtrip(empty)

  let const_small = Array::make(5, "same")
  roundtrip(const_small)
  let const_large = Array::make(40, "repeated-constant-string-value")
  roundtrip(const_large)

  let dict_arr = Array::makei(120, i => "tag_\{i % 12}")
  roundtrip(dict_arr)

  let raw_arr = Array::makei(300, i => "unique_item_\{i}_🚀")
  roundtrip(raw_arr)

  let cutoff_arr = Array::makei(80, i => "k_\{i}")
  roundtrip(cutoff_arr)
}

///|
test "collections and tuples" {
  let fixed : FixedArray[Int32] = [10, 20, 30, 40, 50, 60, 70, 80, 90]
  let f_raw = @lib.encode(fixed)
  let f_back : FixedArray[Int32] = @lib.decode(f_raw)
  assert_eq(f_back, fixed)

  let opts : Array[String?] = [Some("a"), None, Some("b"), None, Some("a")]
  roundtrip(opts)

  let res_li : Array[Result[Int32, String]] = [
    Ok(1),
    Err("fail"),
    Ok(2),
    Err("err"),
  ]
  roundtrip(res_li)

  let m : Map[String, Int32] = { "alpha": 1, "beta": 2, "gamma": 3 }
  roundtrip(m)

  let sm : @sorted_map.SortedMap[Int32, String] = @sorted_map.from_array([
    (1, "one"),
    (2, "two"),
    (3, "three"),
  ])
  roundtrip(sm)

  let s : @set.Set[String] = @set.from_array(["x", "y", "z"])
  roundtrip(s)

  let ss : @sorted_set.SortedSet[Int32] = @sorted_set.from_array([10, 20, 30])
  roundtrip(ss)

  roundtrip((1, "hello"))
  roundtrip((1, "two", true))
  roundtrip((1, 2U, 3L, 4.5))
  roundtrip((1, 2, 3, 4, 5))
  roundtrip((1, 2, 3, 4, 5, 6))
}

///|
test "decode error handling" {
  try (@lib.decode(b"") : Int32) catch {
    e => assert_eq(e, Eof)
  } noraise {
    _ => fail("expected Eof")
  }

  let valid_int = @lib.encode(42)
  let with_trailing = valid_int + b"\x00"
  try (@lib.decode(with_trailing) : Int32) catch {
    e => assert_eq(e, Trailing)
  } noraise {
    _ => fail("expected Trailing")
  }

  let bad_bool = Bytes::from_array([b'\x01', b'\x02', b'\x00'])
  try (@lib.decode(bad_bool) : Array[Bool]) catch {
    e => assert_eq(e, BitPattern)
  } noraise {
    _ => fail("expected BitPattern")
  }

  let bad_utf8 = Bytes::from_array([b'\x00', b'\x02', b'\xFF', b'\xFE', b'\x00'])
  try (@lib.decode(bad_utf8) : String) catch {
    e => assert_eq(e, Utf8)
  } noraise {
    _ => fail("expected Utf8")
  }

  let dup_map = @lib.encode([(1, "a"), (1, "b")])
  try (@lib.decode(dup_map) : Map[Int32, String]) catch {
    e => assert_eq(e, DuplicateKey)
  } noraise {
    _ => fail("expected DuplicateKey")
  }

  let big_arr = Array::make(20, 7)
  let big_raw = @lib.encode(big_arr)
  try (@lib.decode_with_limit(big_raw, 10) : Array[Int32]) catch {
    e => assert_eq(e, Len)
  } noraise {
    _ => fail("expected Len")
  }
}
