///|
test "parse and emit #icode._ struct and enum" {
  let src =
    #|#icode._
    #|pub enum Kind {
    #|  Sensor
    #|  Gateway
    #|}
    #|
    #|#icode._
    #|pub struct Metric {
    #|  id : UInt
    #|  kind : Kind
    #|  label : String
    #|  value : Float
    #|}
  let out = @ast.generate(src)
  assert_true(out is Some(_))
  let code = out.unwrap()
  assert_true(code.contains("pub struct KindEnc"))
  assert_true(code.contains("pub struct KindDec"))
  assert_true(code.contains("pub struct MetricEnc"))
  assert_true(code.contains("pub struct MetricDec"))
  assert_true(code.contains("pub impl @icode.Encode for Metric"))
  assert_true(code.contains("pub impl @icode.Decode for Metric"))
  assert_true(code.contains("pub fn Metric::icode_encode"))
  assert_true(code.contains("pub fn Metric::icode_decode"))
}

///|
test "encode-only, decode-only, dotted attrs, and evolution defaults" {
  let src =
    #|#icode.encode
    #|struct OnlyEnc {
    #|  a : Int
    #|}
    #|
    #|#icode.decode
    #|struct OnlyDec {
    #|  a : Int
    #|}
    #|
    #|#icode.default
    #|struct ProfileV2 {
    #|  name : String
    #|  retry : UInt16
    #|  #icode.default("guest")
    #|  role : String
    #|  #icode.skip
    #|  #icode.default(1)
    #|  local_id : Int
    #|}
  let out = @ast.generate(src, icode_alias="@lib")
  assert_true(out is Some(_))
  let code = out.unwrap()
  assert_true(code.contains("priv struct OnlyEncEnc"))
  assert_true(!code.contains("OnlyEncDec"))
  assert_true(code.contains("priv struct OnlyDecDec"))
  assert_true(!code.contains("OnlyDecEnc"))
  assert_true(code.contains("inp.node(0)"))
  assert_true(code.contains("\"guest\""))
  assert_true(code.contains("local_id: 1"))
}

///|
test "skip file without #icode.*" {
  let src =
    #|struct Plain {
    #|  x : Int
    #|}
  let out = @ast.generate(src)
  assert_eq(out, None)
}

///|
test "reject non-trailing field without default" {
  let src =
    #|#icode._
    #|struct Bad {
    #|  #icode.default(1)
    #|  a : Int
    #|  b : Int
    #|}
  try @ast.generate(src) catch {
    e => assert_true(e is InvalidAttr(_))
  } noraise {
    _ => fail("expected InvalidAttr")
  }
}

///|
test "reject container default on enum" {
  let src =
    #|#icode.default
    #|enum Bad {
    #|  A
    #|  B
    #|}
  try @ast.generate(src) catch {
    e => assert_true(e is InvalidAttr(_))
  } noraise {
    _ => fail("expected InvalidAttr")
  }
}

///|
test "reject legacy single-segment #icode and #icode(...)" {
  let legacy_container =
    #|#icode
    #|struct Bad {
    #|  a : Int
    #|}
  try @ast.generate(legacy_container) catch {
    e => assert_true(e is InvalidAttr(_))
  } noraise {
    _ => fail("expected InvalidAttr for legacy #icode")
  }
  let legacy_field =
    #|#icode._
    #|struct BadField {
    #|  #icode(default = 1)
    #|  a : Int
    #|}
  try @ast.generate(legacy_field) catch {
    e => assert_true(e is InvalidAttr(_))
  } noraise {
    _ => fail("expected InvalidAttr for legacy #icode(default = 1)")
  }
}

///|
test "emit monomorphic Array, FixedArray, Option fields and generic fallback" {
  let src =
    #|#icode._
    #|pub struct Batch {
    #|  nums : Array[Int]
    #|  flags : FixedArray[Bool]
    #|  note : String?
    #|}
    #|
    #|#icode._
    #|pub struct Box[T] {
    #|  items : Array[T]
    #|}
  let out = @ast.generate(src)
  assert_true(out is Some(_))
  let code = out.unwrap()
  assert_true(code.contains("f_nums__len : @icode.LenEnc"))
  assert_true(code.contains("f_nums__el : @icode.IntEnc"))
  assert_true(code.contains("f_flags__len : @icode.LenEnc"))
  assert_true(code.contains("f_flags__el : @icode.BoolEnc"))
  assert_true(code.contains("f_note__tag : @icode.BoolEnc"))
  assert_true(code.contains("f_note__some : @icode.StrEnc"))
  assert_true(!code.contains("ArrayEnc[Int]"))
  assert_true(!code.contains("FixedArrayEnc[Bool]"))
  assert_true(!code.contains("OptEnc[String]"))
  assert_true(code.contains("ArrayEnc[T]"))
}

///|
test "parse suberror, docstrings, parse_all_types, and generate_items" {
  let src =
    #|/// Todo item.
    #|pub(all) struct Todo {
    #|  /// Primary key.
    #|  id : UInt32
    #|}
    #|
    #|/// Business error.
    #|#icode._
    #|pub(all) suberror TodoErr {
    #|  /// Empty title.
    #|  EmptyTitle
    #|  NotFound
    #|}
  let annotated = @ast.parse_source(src)
  assert_eq(annotated.length(), 1)
  assert_eq(annotated[0].name, "TodoErr")
  assert_true(annotated[0].is_error)
  assert_eq(annotated[0].doc, ["Business error."])
  let code = @ast.generate_items(annotated).unwrap()
  assert_true(code.contains("pub impl @icode.Encode for TodoErr"))
  assert_true(code.contains("pub impl @icode.Decode for TodoErr"))
  assert_true(code.contains("EmptyTitle => self.tag.push(Int::to_byte(0))"))

  let all = @ast.parse_all_types(src)
  assert_eq(all.length(), 2)
  assert_eq(all[0].name, "Todo")
  assert_eq(all[0].doc, ["Todo item."])
  match all[0].body {
    Struct(_, fields) => assert_eq(fields[0].doc, ["Primary key."])
    _ => fail("expected struct")
  }
}
