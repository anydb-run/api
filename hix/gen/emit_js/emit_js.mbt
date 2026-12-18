///|
priv struct JsPool {
  decls : Array[String]
  expr_to_name : Map[String, String]
  dec_imports : Map[String, Bool]
  enc_imports : Map[String, Bool]
  mut next_tmp : Int32
}

///|
fn JsPool::new() -> JsPool {
  {
    decls: [],
    expr_to_name: Map([]),
    dec_imports: Map([]),
    enc_imports: Map([]),
    next_tmp: 0,
  }
}

///|
fn JsPool::use_dec(self : JsPool, name : String) -> String {
  self.dec_imports[name] = true
  name
}

///|
fn JsPool::use_enc(self : JsPool, name : String) -> String {
  self.enc_imports[name] = true
  name + "E"
}

///|
fn JsPool::intern(self : JsPool, expr : String) -> String {
  match self.expr_to_name.get(expr) {
    Some(existing) => existing
    None => {
      let tmp = "_" + self.next_tmp.to_string()
      self.next_tmp += 1
      self.expr_to_name[expr] = tmp
      self.decls.push("  \{tmp} = /*#__PURE__*/ \{expr}")
      tmp
    }
  }
}

///|
fn js_doc_block(indent : String, lines : Array[String]) -> String {
  if lines.is_empty() {
    return ""
  }
  if lines.length() == 1 {
    return "\{indent}/** \{lines[0]} */\n"
  }
  let sb = StringBuilder()
  sb.write_string("\{indent}/**\n")
  for line in lines {
    sb.write_string("\{indent} * \{line}\n")
  }
  sb.write_string("\{indent} */\n")
  sb.to_string()
}

///|
fn is_js_reserved(name : String) -> Bool {
  match name {
    "break"
    | "case"
    | "catch"
    | "class"
    | "const"
    | "continue"
    | "debugger"
    | "default"
    | "delete"
    | "do"
    | "else"
    | "enum"
    | "export"
    | "extends"
    | "false"
    | "finally"
    | "for"
    | "function"
    | "if"
    | "implements"
    | "import"
    | "in"
    | "instanceof"
    | "interface"
    | "let"
    | "new"
    | "null"
    | "package"
    | "private"
    | "protected"
    | "public"
    | "return"
    | "static"
    | "super"
    | "switch"
    | "this"
    | "throw"
    | "true"
    | "try"
    | "typeof"
    | "var"
    | "void"
    | "while"
    | "with"
    | "yield"
    | "await"
    | "arguments"
    | "eval" => true
    _ => false
  }
}

///|
fn js_safe_ident(name : String) -> String {
  if is_js_reserved(name) {
    "_" + name
  } else {
    name
  }
}

///|
fn hix_rel_path(rel_path : String) -> String {
  let mut depth = 0
  for ch in rel_path {
    if ch == '/' {
      depth += 1
    }
  }
  if depth == 0 {
    return "./hix/_.js"
  }
  let sb = StringBuilder()
  for _ in 0..<depth {
    sb.write_string("../")
  }
  sb.write_string("hix/_.js")
  sb.to_string()
}

///|
fn prim_codec_name(wt : @model.WireType) -> String? {
  match wt {
    Unit => Some("unit")
    Bool => Some("bool")
    Byte => Some("u8")
    Int16 => Some("i16")
    UInt16 => Some("u16")
    Int32 => Some("i32")
    UInt32 | Char => Some("u32")
    Int64 => Some("i64")
    UInt64 => Some("u64")
    Float => Some("f32")
    Double => Some("f64")
    String => Some("str")
    Bytes => Some("bytes")
    _ => None
  }
}

///|
fn js_encode_expr(wt : @model.WireType, pool : JsPool) -> String {
  if prim_codec_name(wt) is Some(p) {
    return pool.use_enc(p)
  }
  match wt {
    Array(elem) | FixedArray(elem) => {
      let elem_e = js_encode_expr(elem, pool)
      let vec_fn = pool.use_enc("vec")
      pool.intern("\{vec_fn}(\{elem_e})")
    }
    Option(inner) => {
      let inner_e = js_encode_expr(inner, pool)
      let opt_fn = pool.use_enc("opt")
      pool.intern("\{opt_fn}(\{inner_e})")
    }
    Map(k, v) => {
      let ke = js_encode_expr(k, pool)
      let ve = js_encode_expr(v, pool)
      let map_fn = pool.use_enc("map")
      pool.intern("\{map_fn}(\{ke}, \{ve})")
    }
    Tuple(elems) => {
      let parts = elems.map(e => js_encode_expr(e, pool))
      let tup_fn = pool.use_enc("tuple")
      let joined = parts.join(", ")
      pool.intern("\{tup_fn}([\{joined}])")
    }
    _ => pool.use_enc("unit")
  }
}

///|
fn js_decode_expr(wt : @model.WireType, pool : JsPool) -> String {
  if prim_codec_name(wt) is Some(p) {
    return pool.use_dec(p)
  }
  match wt {
    Array(elem) | FixedArray(elem) => {
      let elem_d = js_decode_expr(elem, pool)
      let vec_fn = pool.use_dec("vec")
      pool.intern("\{vec_fn}(\{elem_d})")
    }
    Option(inner) => {
      let inner_d = js_decode_expr(inner, pool)
      let opt_fn = pool.use_dec("opt")
      pool.intern("\{opt_fn}(\{inner_d})")
    }
    Map(k, v) => {
      let kd = js_decode_expr(k, pool)
      let vd = js_decode_expr(v, pool)
      let map_fn = pool.use_dec("map")
      pool.intern("\{map_fn}(\{kd}, \{vd})")
    }
    Tuple(elems) => {
      let parts = elems.map(e => js_decode_expr(e, pool))
      let tup_fn = pool.use_dec("tuple")
      let joined = parts.join(", ")
      pool.intern("\{tup_fn}([\{joined}])")
    }
    _ => pool.use_dec("unit")
  }
}

///|
/// Top-level tuple returns / tuple errors are wrapped in MoonBit structs on the wire,
/// so JS uses `struct([...])` (unlike nested tuples which use `tuple([...])`).
fn js_decode_top_expr(wt : @model.WireType, pool : JsPool) -> String {
  match wt {
    Tuple(elems) => {
      let struct_fn = pool.use_dec("struct")
      let lines : Array[String] = []
      for idx, elem in elems {
        let c = js_decode_expr(elem, pool)
        lines.push("    /* \{idx} */ \{c}")
      }
      pool.intern("\{struct_fn}([\n" + lines.join(",\n") + "\n  ])")
    }
    _ => js_decode_expr(wt, pool)
  }
}

///|
fn ts_type_expr(wt : @model.WireType) -> String {
  match wt {
    Unit => "void"
    Bool => "boolean"
    Byte
    | Int16
    | UInt16
    | Int32
    | UInt32
    | Char
    | Int64
    | UInt64
    | Float
    | Double => "number"
    String => "string"
    Bytes => "Uint8Array"
    Array(elem) | FixedArray(elem) => "Array<" + ts_type_expr(elem) + ">"
    Option(inner) => ts_type_expr(inner) + " | undefined"
    Map(k, v) => "Array<[" + ts_type_expr(k) + ", " + ts_type_expr(v) + "]>"
    Tuple(elems) => {
      let parts = elems.map(ts_type_expr)
      "[" + parts.join(", ") + "]"
    }
  }
}

///|
fn emit_mod_js_and_dts(
  mod_spec : @model.ModSpec,
) -> (String, String) raise @model.HixGenError {
  let pool = JsPool::new()
  let hix_helpers : Map[String, Bool] = Map([])
  let fn_entries : Array[String] = []
  let dts_fn_lines : Array[String] = []
  let seen_exports : Map[String, String] = Map([])

  // Pre-register used suberror codecs
  let suberr_dec_names : Map[String, String] = Map([])
  for sub in mod_spec.used_suberrors {
    let dec_name = sub.name + "D"
    let enu_fn = pool.use_dec("enu")
    pool.decls.push(
      "  \{dec_name} = /*#__PURE__*/ \{enu_fn}(\{sub.variants.length()})",
    )
    suberr_dec_names[sub.name] = dec_name
  }

  for f in mod_spec.funcs {
    let js_name = js_safe_ident(@model.to_camel_case(f.name))
    if seen_exports.get(js_name) is Some(prev) {
      raise DuplicateUri(
        "functions `\{prev}` and `\{f.name}` in `\{mod_spec.rel_path}` map to the same JS export `\{js_name}`",
      )
    }
    seen_exports[js_name] = f.name

    let helper = if f.is_stream {
      if f.needs_captcha {
        "streamCap"
      } else {
        "stream"
      }
    } else if f.needs_captcha {
      "reqCap"
    } else {
      "req"
    }
    hix_helpers[helper] = true

    let mut stream_elem_wt : @model.WireType? = None
    if f.is_stream {
      for p in f.params {
        if p.role is StreamTx(wt, _) {
          stream_elem_wt = Some(wt)
        }
      }
    }

    let ok_dec = match stream_elem_wt {
      Some(wt) => js_decode_expr(wt, pool)
      None =>
        if f.is_stream {
          "0"
        } else {
          match f.ok_ty {
            Some((wt, _)) => js_decode_top_expr(wt, pool)
            None => "0"
          }
        }
    }

    let err_dec = match f.err {
      NoErr | StatusOnly => "0"
      BizRaise(Unit, _) | BizResult(Unit, _) => "0"
      BizRaise(wt, _) | BizResult(wt, _) => js_decode_top_expr(wt, pool)
      UnitEnumRaise(spec) | UnitEnumResult(spec) =>
        suberr_dec_names.get(spec.name).unwrap()
    }

    let arg_enc_name = if f.wire_args.is_empty() {
      ""
    } else {
      let struct_fn = pool.use_enc("struct")
      let lines : Array[String] = []
      for idx, arg in f.wire_args {
        let (arg_name, arg_wt, _) = arg
        let enc_e = js_encode_expr(arg_wt, pool)
        lines.push("    /* \{idx} \{arg_name} */ \{enc_e}")
      }
      pool.intern("\{struct_fn}([\n" + lines.join(",\n") + "\n  ])")
    }

    let doc_js = js_doc_block("  ", f.doc)
    let param_names = f.wire_args.map(a => js_safe_ident(a.0))
    let mut opt_param = "opt_li"
    if param_names.contains(opt_param) {
      opt_param = "_opt_li"
      let mut suffix = 2
      while param_names.contains(opt_param) {
        opt_param = "_opt_li\{suffix}"
        suffix += 1
      }
    }
    if f.wire_args.is_empty() {
      fn_entries.push(
        "\{doc_js}  \{js_name} = /*#__PURE__*/ \{helper}.bind(0, '\{f.uri}', 0, \{ok_dec}, \{err_dec})",
      )
    } else {
      let js_params = param_names.join(", ")
      fn_entries.push(
        "\{doc_js}  \{js_name} = (\{js_params}, \{opt_param}) => \{helper}('\{f.uri}', \{arg_enc_name}([\{js_params}]), \{ok_dec}, \{err_dec}, \{opt_param})",
      )
    }

    let doc_ts = js_doc_block("", f.doc)
    let ts_params : Array[String] = []
    for arg in f.wire_args {
      ts_params.push(js_safe_ident(arg.0) + ": " + ts_type_expr(arg.1))
    }
    ts_params.push("\{opt_param}?: ReqOptLi")
    let ret_ts = if f.is_stream {
      let elem_s = match stream_elem_wt {
        Some(wt) => ts_type_expr(wt)
        None => "void"
      }
      "AsyncGenerator<\{elem_s}, void, unknown>"
    } else {
      let ok_s = match f.ok_ty {
        Some((wt, _)) => ts_type_expr(wt)
        None => "void"
      }
      "Promise<\{ok_s}>"
    }
    let ts_args = ts_params.join(", ")
    dts_fn_lines.push(
      "\{doc_ts}export function \{js_name}(\{ts_args}): \{ret_ts}",
    )
  }

  let const_entries : Array[String] = []
  let dts_type_blocks : Array[String] = []
  for sub in mod_spec.used_suberrors {
    let type_prefix = @model.to_screaming_snake(sub.name)
    let union_parts : Array[String] = []
    let ts_const_lines : Array[String] = []
    for idx, v in sub.variants {
      let (vname, vdoc) = v
      let cname = type_prefix + "_" + @model.to_screaming_snake(vname)
      const_entries.push(js_doc_block("  ", vdoc) + "  \{cname} = \{idx}")
      ts_const_lines.push(
        js_doc_block("", vdoc) + "export declare const \{cname}: \{idx}",
      )
      union_parts.push("\{idx}")
    }
    let tdoc = js_doc_block("", sub.doc)
    let ujoined = union_parts.join(" | ")
    dts_type_blocks.push(
      "\{tdoc}export type \{sub.name} = \{ujoined}\n" +
      ts_const_lines.join("\n"),
    )
  }

  let js_sb = StringBuilder()
  js_sb.write_string("// DON'T EDIT , GEN BY hix/gen\n\n")
  if !mod_spec.doc.is_empty() {
    js_sb.write_string(js_doc_block("", mod_spec.doc) + "\n")
  }
  let hix_list : Array[String] = []
  for k, _ in hix_helpers {
    hix_list.push(k)
  }
  hix_list.sort()
  let hix_rel = hix_rel_path(mod_spec.rel_path)
  if !hix_list.is_empty() {
    let hix_joined = hix_list.join(", ")
    js_sb.write_string("import { \{hix_joined} } from '\{hix_rel}'\n")
  }

  let dec_list : Array[String] = []
  for k, _ in pool.dec_imports {
    dec_list.push(k)
  }
  dec_list.sort()
  if !dec_list.is_empty() {
    let dec_joined = dec_list.join(", ")
    js_sb.write_string(
      "import { \{dec_joined} } from '@i18n.site/icode/decode.js'\n",
    )
  }

  let enc_list : Array[String] = []
  for k, _ in pool.enc_imports {
    enc_list.push("\{k} as \{k}E")
  }
  enc_list.sort()
  if !enc_list.is_empty() {
    let enc_joined = enc_list.join(", ")
    js_sb.write_string(
      "import { \{enc_joined} } from '@i18n.site/icode/encode.js'\n",
    )
  }

  if !pool.decls.is_empty() {
    js_sb.write_string("\nconst\n" + pool.decls.join(",\n") + "\n")
  }

  let export_items : Array[String] = []
  for c in const_entries {
    export_items.push(c)
  }
  for f in fn_entries {
    export_items.push(f)
  }
  if !export_items.is_empty() {
    js_sb.write_string("\nexport const\n" + export_items.join(",\n") + "\n")
  }

  let dts_sb = StringBuilder()
  dts_sb.write_string("// DON'T EDIT , GEN BY hix/gen\n\n")
  if !mod_spec.doc.is_empty() {
    dts_sb.write_string(js_doc_block("", mod_spec.doc) + "\n")
  }
  dts_sb.write_string("import type { ReqOptLi } from '\{hix_rel}'\n\n")
  for blk in dts_type_blocks {
    dts_sb.write_string(blk + "\n\n")
  }
  for line in dts_fn_lines {
    dts_sb.write_string(line + "\n\n")
  }

  (js_sb.to_string(), dts_sb.to_string())
}

///|
/// Emit `<rel_path>.js` and `<rel_path>.d.ts` for every module in `plan`.
pub fn emit_js_files(
  plan : @model.ApiPlan,
) -> Array[(String, String)] raise @model.HixGenError {
  let out : Array[(String, String)] = []
  for m in plan.mods {
    let (js_code, dts_code) = emit_mod_js_and_dts(m)
    out.push((m.rel_path + ".js", js_code))
    out.push((m.rel_path + ".d.ts", dts_code))
  }
  out
}
