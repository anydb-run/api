///|
test "parse_pkg_imports extracts normal imports and aliases" {
  let pkg =
    #|import {
    #|  "anydb/api/hix/core",
    #|  "anydb/api/hix/cookie" @ck,
    #|}
    #|
    #|import "test" {
    #|  "anydb/api/hix/wire",
    #|}
  let m = @scan.parse_pkg_imports(pkg)
  assert_eq(m.get("core"), Some("anydb/api/hix/core"))
  assert_eq(m.get("ck"), Some("anydb/api/hix/cookie"))
  assert_eq(m.get("wire"), None)
}

///|
test "schema, directional icode, and js emission for nested modules" {
  let src_auth =
    #|///|
    #|/// Auth errors.
    #|pub suberror AuthErr {
    #|  /// Invalid token.
    #|  BadToken
    #|  Forbidden
    #|}
    #|
    #|///|
    #|/// Login with captcha and return (uid, token).
    #|pub async fn login(
    #|  _cap : @core.Ext[@captcha.Captcha],
    #|  cookie : @core.SetCookie,
    #|  name : String,
    #|  tags : Array[(String, UInt32)],
    #|) -> (UInt64, String) raise AuthErr {
    #|  ignore((cookie, name, tags))
    #|  (1UL, "tok")
    #|}
    #|
    #|///|
    #|/// Sync helper exposed as API.
    #|pub fn ping(ext : @core.Ext[@custom.Session], n : Int32) -> Int32 {
    #|  ignore(ext)
    #|  n + 1
    #|}
    #|
    #|///|
    #|/// Check device and user.
    #|pub async fn who(dev : @core.Ext[@ck.DeviceId]) -> String {
    #|  dev.inner().to_base64()
    #|}
  let raw_mod : @model.RawModSpec = {
    rel_path: "user/auth",
    slug: "user_auth",
    pkg_path: "anydb/api/demo/mod/user/auth",
    pkg_alias: "@mod_user_auth",
    imports: Map([
      ("core", "anydb/api/hix/core"),
      ("ck", "anydb/api/hix/cookie"),
      ("captcha", "anydb/api/hix/captcha"),
      ("custom", "anydb/api/my_ext"),
    ]),
    files: [{ path: "demo/mod/user/auth/auth.mbt", source: src_auth, }],
  }
  let plan = @schema.build_plan([raw_mod])
  assert_true(plan.any_captcha)
  assert_true(plan.any_cookie)
  assert_eq(plan.mods.length(), 1)
  let m = plan.mods[0]
  assert_eq(m.funcs.length(), 3)
  assert_eq(m.ext_imports.get("anydb/api/my_ext"), Some("ext_anydb_api_my_ext"))

  let api_out = @emit_mbt.emit_api(plan)
  assert_true(api_out.handler_mbt.contains("meta_user_auth(uri)"))
  assert_true(api_out.handler_mbt.contains("dispatch_user_auth(ctx, uri"))
  assert_true(
    api_out.moon_pkg.contains("\"anydb/api/my_ext\" @ext_anydb_api_my_ext,"),
  )

  let (_, mod_mbt, icode_opt) = api_out.mod_files[0]
  assert_true(mod_mbt.contains("\"user/auth/login\""))
  assert_true(
    mod_mbt.contains(
      "let p_0 : @core.Ext[@captcha.Captcha] = ctx.extract_ext()",
    ),
  )
  assert_true(
    mod_mbt.contains(
      "let p_0 : @core.Ext[@ext_anydb_api_my_ext.Session] = ctx.extract_ext()",
    ),
  )
  let icode_src = icode_opt.unwrap()
  // Req is Decode-only (no Enc)
  assert_true(icode_src.contains("UserAuthLoginReqDec"))
  assert_false(icode_src.contains("UserAuthLoginReqEnc"))
  // Res and ErrTag are Encode-only (no Dec)
  assert_true(icode_src.contains("UserAuthLoginResEnc"))
  assert_false(icode_src.contains("UserAuthLoginResDec"))
  assert_true(icode_src.contains("UserAuthAuthErrTagEnc"))
  assert_false(icode_src.contains("UserAuthAuthErrTagDec"))

  let js_files = @emit_js.emit_js_files(plan)
  assert_eq(js_files[0].0, "user/auth.js")
  let js = js_files[0].1
  assert_true(js.contains("from '../hix/_.js'"))
  assert_true(js.contains("reqCap('user/auth/login'"))
  assert_true(js.contains("req('user/auth/ping'"))
  assert_true(js.contains("AUTH_ERR_BAD_TOKEN = 0"))
  assert_true(js.contains("struct(["))
  assert_true(js.contains("structE(["))
  assert_true(js.contains("tupleE(["))
  assert_true(js.contains("enu(2)"))
}

///|
test "rejects custom struct in parameters or return type" {
  let bad_arg_src =
    #|pub struct Custom {
    #|  x : Int32
    #|}
    #|pub async fn f(c : Custom) -> Unit {
    #|  ignore(c)
    #|}
  let bad_arg_mod : @model.RawModSpec = {
    rel_path: "bad",
    slug: "bad",
    pkg_path: "anydb/api/demo/mod/bad",
    pkg_alias: "@mod_bad",
    imports: Map([]),
    files: [{ path: "demo/mod/bad/bad.mbt", source: bad_arg_src, }],
  }
  let r1 : Result[@model.ApiPlan, @model.HixGenError] = Ok(
    @schema.build_plan([bad_arg_mod]),
  ) catch {
    e => Err(e)
  }
  assert_true(r1 is Err(UnsupportedSignature(_)))

  let bad_ret_src =
    #|pub struct Custom {
    #|  x : Int32
    #|}
    #|pub async fn f() -> Custom {
    #|  { x: 1 }
    #|}
  let bad_ret_mod : @model.RawModSpec = {
    rel_path: "bad2",
    slug: "bad2",
    pkg_path: "anydb/api/demo/mod/bad2",
    pkg_alias: "@mod_bad2",
    imports: Map([]),
    files: [{ path: "demo/mod/bad2/bad2.mbt", source: bad_ret_src, }],
  }
  let r2 : Result[@model.ApiPlan, @model.HixGenError] = Ok(
    @schema.build_plan([bad_ret_mod]),
  ) catch {
    e => Err(e)
  }
  assert_true(r2 is Err(UnsupportedSignature(_)))
}
