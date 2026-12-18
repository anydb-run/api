///|
test "skip artifact and hidden directories" {
  assert_true(is_skip_dir("target"))
  assert_true(is_skip_dir(".git"))
  assert_true(is_skip_dir(".mooncakes"))
  assert_true(is_skip_dir("demo.dSYM"))
  assert_true(is_skip_dir("_build"))
  assert_true(is_skip_dir("node_modules"))
  assert_true(!is_skip_dir("src"))
  assert_true(!is_skip_dir("lib"))
}

///|
test "detect icode alias from moon.pkg" {
  let aliased =
    #|import {
    #|  "anydb/icode/lib" @icode,
    #|}
  assert_eq(detect_icode_alias_from_pkg(aliased), "@icode")
  let unaliased =
    #|import {
    #|  // "anydb/icode/lib" @ignored,
    #|  "anydb/icode/lib",
    #|}
  assert_eq(detect_icode_alias_from_pkg(unaliased), "@lib")
  let commented_only =
    #|import {
    #|  // "anydb/icode/lib" @wrong,
    #|}
  assert_eq(detect_icode_alias_from_pkg(commented_only), "@icode")
  assert_eq(detect_icode_alias_from_pkg("import { }"), "@icode")
}
