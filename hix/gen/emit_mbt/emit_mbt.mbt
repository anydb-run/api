///|
pub(all) struct MbtOutput {
  moon_pkg : String
  handler_mbt : String
  mod_files : Array[(String, String, String?)]
}

///|
fn render_type(ty : @syntax.Type) -> String raise @model.HixGenError {
  @icode_ast.render_type(ty) catch {
    err => raise @model.ScanFailed(Show::to_string(err))
  }
}

///|
fn req_struct_name(mod_spec : @model.ModSpec, f : @model.FnSpec) -> String {
  @model.to_pascal_case(mod_spec.slug) + @model.to_pascal_case(f.name) + "Req"
}

///|
fn res_struct_name(mod_spec : @model.ModSpec, f : @model.FnSpec) -> String {
  @model.to_pascal_case(mod_spec.slug) + @model.to_pascal_case(f.name) + "Res"
}

///|
fn err_struct_name(mod_spec : @model.ModSpec, f : @model.FnSpec) -> String {
  @model.to_pascal_case(mod_spec.slug) + @model.to_pascal_case(f.name) + "Err"
}

///|
fn err_tag_enum_name(mod_spec : @model.ModSpec, err_name : String) -> String {
  @model.to_pascal_case(mod_spec.slug) + err_name + "Tag"
}

///|
fn tuple_fields(
  ty : @syntax.Type,
) -> Array[@icode_ast.FieldSpec] raise @model.HixGenError {
  match ty {
    Tuple(tys~, ..) => {
      let fields : Array[@icode_ast.FieldSpec] = []
      let mut idx = 0
      for sub in tys {
        fields.push({
          name: "f" + idx.to_string(),
          label: Some("f" + idx.to_string()),
          ty: sub,
          skip: false,
          default: None,
          doc: [],
        })
        idx += 1
      }
      fields
    }
    _ => raise @model.ScanFailed("internal: expected tuple type")
  }
}

///|
fn build_mod_icode_items(
  mod_spec : @model.ModSpec,
) -> Array[@icode_ast.ItemSpec] raise @model.HixGenError {
  let items : Array[@icode_ast.ItemSpec] = []
  for f in mod_spec.funcs {
    if !f.wire_args.is_empty() {
      let fields : Array[@icode_ast.FieldSpec] = []
      for arg in f.wire_args {
        let (arg_name, _, arg_ty) = arg
        fields.push({
          name: arg_name,
          label: Some(arg_name),
          ty: arg_ty,
          skip: false,
          default: None,
          doc: [],
        })
      }
      items.push({
        name: req_struct_name(mod_spec, f),
        is_pub: false,
        is_error: false,
        type_params: [],
        gen_encode: false,
        gen_decode: true,
        body: Struct(Record, fields),
        doc: [],
      })
    }
    if f.ok_ty is Some((Tuple(_), ok_syn_ty)) {
      items.push({
        name: res_struct_name(mod_spec, f),
        is_pub: false,
        is_error: false,
        type_params: [],
        gen_encode: true,
        gen_decode: false,
        body: Struct(Record, tuple_fields(ok_syn_ty)),
        doc: [],
      })
    }
    match f.err {
      BizRaise(Tuple(_), err_syn_ty) | BizResult(Tuple(_), err_syn_ty) =>
        items.push({
          name: err_struct_name(mod_spec, f),
          is_pub: false,
          is_error: false,
          type_params: [],
          gen_encode: true,
          gen_decode: false,
          body: Struct(Record, tuple_fields(err_syn_ty)),
          doc: [],
        })
      _ => ()
    }
  }
  for sub in mod_spec.used_suberrors {
    let variants : Array[@icode_ast.VariantSpec] = []
    for v in sub.variants {
      variants.push({ name: v.0, has_args: false, fields: [], doc: [], })
    }
    items.push({
      name: err_tag_enum_name(mod_spec, sub.name),
      is_pub: false,
      is_error: false,
      type_params: [],
      gen_encode: true,
      gen_decode: false,
      body: Enum(variants),
      doc: [],
    })
  }
  items
}

///|
fn emit_struct_def(
  sb : StringBuilder,
  name : String,
  fields : Array[@icode_ast.FieldSpec],
  derive_debug~ : Bool,
) -> Unit raise @model.HixGenError {
  let drv = if derive_debug { "#derive(Debug)\n" } else { "" }
  sb.write_string("\n///|\n\{drv}priv struct \{name} {\n")
  for f in fields {
    let ty_s = render_type(f.ty)
    sb.write_string("  \{f.name} : \{ty_s}\n")
  }
  sb.write_string("}\n")
}

///|
fn emit_send_ok_lines(
  sb : StringBuilder,
  mod_spec : @model.ModSpec,
  f : @model.FnSpec,
  out_expr : String,
  indent : String,
) -> Unit {
  match f.ok_ty {
    None => sb.write_string("\{indent}tx.send_unit_ok()\n")
    Some((Tuple(elems), _)) => {
      let sname = res_struct_name(mod_spec, f)
      let inits : Array[String] = []
      for idx in 0..<elems.length() {
        inits.push("f\{idx}: \{out_expr}.\{idx}")
      }
      let joined = inits.join(", ")
      sb.write_string(
        "\{indent}let _ = tx.send_raw_frame(Ok, (\{sname}::{ \{joined}, }).icode_encode())\n",
      )
    }
    Some(_) => sb.write_string("\{indent}tx.send_ok(\{out_expr})\n")
  }
}

///|
fn emit_send_err_lines(
  sb : StringBuilder,
  mod_spec : @model.ModSpec,
  f : @model.FnSpec,
  err_var : String,
  indent : String,
) -> Unit {
  match f.err {
    NoErr | StatusOnly => ()
    UnitEnumRaise(spec) | UnitEnumResult(spec) => {
      let fn_enc = "encode_\{mod_spec.slug}_" +
        @model.to_screaming_snake(spec.name).to_lower()
      sb.write_string("\{indent}if tx.wants_log() {\n")
      sb.write_string("\{indent}  let msg = match \{err_var} {\n")
      for v in spec.variants {
        sb.write_string("\{indent}    \{v.0} => \"\{spec.name}::\{v.0}\"\n")
      }
      sb.write_string("\{indent}  }\n")
      sb.write_string("\{indent}  tx.set_log_err(msg)\n")
      sb.write_string("\{indent}}\n")
      sb.write_string(
        "\{indent}let _ = tx.send_raw_frame(Err, \{fn_enc}(\{err_var}))\n",
      )
    }
    BizRaise(Tuple(elems), _) | BizResult(Tuple(elems), _) => {
      let sname = err_struct_name(mod_spec, f)
      let inits : Array[String] = []
      for idx in 0..<elems.length() {
        inits.push("f\{idx}: \{err_var}.\{idx}")
      }
      let joined = inits.join(", ")
      sb.write_string("\{indent}if tx.wants_log() {\n")
      sb.write_string("\{indent}  tx.set_log_err(repr(\{err_var}))\n")
      sb.write_string("\{indent}}\n")
      sb.write_string(
        "\{indent}let _ = tx.send_raw_frame(Err, (\{sname}::{ \{joined}, }).icode_encode())\n",
      )
    }
    BizRaise(Unit, _) | BizResult(Unit, _) =>
      sb.write_string("\{indent}let _ = tx.send_raw_frame(Err, b\"\")\n")
    BizRaise(_, _) | BizResult(_, _) => {
      sb.write_string("\{indent}if tx.wants_log() {\n")
      sb.write_string("\{indent}  tx.set_log_err(repr(\{err_var}))\n")
      sb.write_string("\{indent}}\n")
      sb.write_string("\{indent}tx.send_err(\{err_var})\n")
    }
  }
}

///|
fn emit_mod_mbt(
  mod_spec : @model.ModSpec,
  items : Array[@icode_ast.ItemSpec],
) -> String raise @model.HixGenError {
  let sb = StringBuilder()
  sb.write_string("// Generated by hix/gen. DO NOT EDIT.\n")

  for item in items {
    match item.body {
      Struct(_, fields) =>
        emit_struct_def(sb, item.name, fields, derive_debug=!item.gen_encode)
      Enum(variants) => {
        sb.write_string("\n///|\npriv enum \{item.name} {\n")
        for v in variants {
          sb.write_string("  \{v.name}\n")
        }
        sb.write_string("}\n")
      }
    }
  }

  for sub in mod_spec.used_suberrors {
    let tag_ty = err_tag_enum_name(mod_spec, sub.name)
    let fn_enc = "encode_\{mod_spec.slug}_" +
      @model.to_screaming_snake(sub.name).to_lower()
    sb.write_string(
      "\n///|\nfn \{fn_enc}(err : \{mod_spec.pkg_alias}.\{sub.name}) -> Bytes {\n  let tag : \{tag_ty} = match err {\n",
    )
    for v in sub.variants {
      sb.write_string("    \{v.0} => \{v.0}\n")
    }
    sb.write_string("  }\n  tag.icode_encode()\n}\n")
  }

  sb.write_string(
    "\n///|\nfn meta_\{mod_spec.slug}(uri : String) -> @core.FuncMeta? {\n  match uri {\n",
  )
  for f in mod_spec.funcs {
    sb.write_string(
      "    \"\{f.uri}\" => Some({ is_stream: \{f.is_stream}, writes_head: \{f.writes_head}, needs_captcha: \{f.needs_captcha}, })\n",
    )
  }
  sb.write_string("    _ => None\n  }\n}\n")

  let any_ctx = mod_spec.funcs
    .iter()
    .any(f => {
      f.params
      .iter()
      .any(p => {
        match p.role {
          Wire(_, _) | StreamTx(_, _) => false
          Ctx | SetCookie | SetHeader | Ext(_) => true
        }
      })
    })

  sb.write_string(
    "\n///|\nasync fn dispatch_\{mod_spec.slug}(\n  ctx : @core.Ctx,\n  uri : String,\n  _call_id : UInt32,\n  raw_arg : Bytes,\n  tx : @core.FrameTx,\n) -> Bool {\n",
  )
  if !any_ctx {
    sb.write_string("  ignore(ctx)\n")
  }
  sb.write_string("  match uri {\n")
  for f in mod_spec.funcs {
    sb.write_string("    \"\{f.uri}\" => {\n")
    if !f.wire_args.is_empty() {
      let sname = req_struct_name(mod_spec, f)
      sb.write_string(
        "      let args = \{sname}::icode_decode(raw_arg) catch {\n        _ => {\n          tx.send_status(@wire.ArgsInvalid)\n          return true\n        }\n      }\n",
      )
      sb.write_string(
        "      if tx.wants_log() {\n        tx.set_log_args(repr(args))\n      }\n",
      )
    } else {
      sb.write_string(
        "      if !raw_arg.is_empty() {\n        tx.send_status(@wire.ArgsInvalid)\n        return true\n      }\n",
      )
    }
    let call_args : Array[String] = []
    let mut pidx = 0
    for p in f.params {
      let pvar = "p_\{pidx}"
      pidx += 1
      let prefix = if p.is_labelled { "\{p.name}=" } else { "" }
      match p.role {
        Ctx => {
          sb.write_string("      let \{pvar} = ctx\n")
          call_args.push("\{prefix}\{pvar}")
        }
        SetCookie => {
          sb.write_string("      let \{pvar} = @core.SetCookie(ctx)\n")
          call_args.push("\{prefix}\{pvar}")
        }
        SetHeader => {
          sb.write_string("      let \{pvar} = @core.SetHeader(ctx)\n")
          call_args.push("\{prefix}\{pvar}")
        }
        StreamTx(_, elem_ty) => {
          let elem_s = render_type(elem_ty)
          sb.write_string(
            "      let \{pvar} : @core.StreamTx[\{elem_s}] = @core.StreamTx(tx)\n",
          )
          call_args.push("\{prefix}\{pvar}")
        }
        Ext(ext) => {
          sb.write_string(
            "      let \{pvar} : @core.Ext[@\{ext.pkg_alias}.\{ext.type_name}] = ctx.extract_ext()\n",
          )
          call_args.push("\{prefix}\{pvar}")
        }
        Wire(_, _) => call_args.push("\{prefix}args.\{p.name}")
      }
    }
    let call_expr = "\{mod_spec.pkg_alias}.\{f.name}(" +
      call_args.join(", ") +
      ")"
    let has_ok = f.ok_ty is Some(_)
    match f.err {
      NoErr | StatusOnly =>
        if f.is_stream {
          sb.write_string("      \{call_expr}\n")
        } else if has_ok {
          sb.write_string("      let out = \{call_expr}\n")
          emit_send_ok_lines(sb, mod_spec, f, "out", "      ")
        } else {
          sb.write_string("      \{call_expr}\n")
          emit_send_ok_lines(sb, mod_spec, f, "", "      ")
        }
      BizRaise(_, _) | UnitEnumRaise(_) =>
        if f.is_stream {
          sb.write_string("      \{call_expr} catch {\n        err => {\n")
          emit_send_err_lines(sb, mod_spec, f, "err", "          ")
          sb.write_string("          return true\n        }\n      }\n")
        } else if has_ok {
          sb.write_string(
            "      let out = \{call_expr} catch {\n        err => {\n",
          )
          emit_send_err_lines(sb, mod_spec, f, "err", "          ")
          sb.write_string("          return true\n        }\n      }\n")
          emit_send_ok_lines(sb, mod_spec, f, "out", "      ")
        } else {
          sb.write_string("      \{call_expr} catch {\n        err => {\n")
          emit_send_err_lines(sb, mod_spec, f, "err", "          ")
          sb.write_string("          return true\n        }\n      }\n")
          emit_send_ok_lines(sb, mod_spec, f, "", "      ")
        }
      BizResult(_, _) | UnitEnumResult(_) => {
        sb.write_string("      match \{call_expr} {\n")
        if f.is_stream {
          sb.write_string("        Ok(_) => ()\n")
        } else if has_ok {
          sb.write_string("        Ok(out) => {\n")
          emit_send_ok_lines(sb, mod_spec, f, "out", "          ")
          sb.write_string("        }\n")
        } else {
          sb.write_string("        Ok(_) => tx.send_unit_ok()\n")
        }
        sb.write_string("        Err(err) => {\n")
        emit_send_err_lines(sb, mod_spec, f, "err", "          ")
        sb.write_string("        }\n      }\n")
      }
    }
    sb.write_string("      true\n    }\n")
  }
  sb.write_string("    _ => false\n  }\n}\n")
  sb.to_string()
}

///|
fn emit_handler_mbt(plan : @model.ApiPlan) -> String {
  let sb = StringBuilder()
  sb.write_string("// Generated by hix/gen. DO NOT EDIT.\n")
  sb.write_string(
    "\n///|\n/// Unified generated `@core.RpcHandler` dispatching all modules by URI.\npub struct ApiHandler {}\n",
  )
  sb.write_string(
    "\n///|\n/// Construct an `ApiHandler`.\npub fn ApiHandler::ApiHandler() -> ApiHandler {\n  ApiHandler::{}\n}\n",
  )
  sb.write_string(
    "\n///|\npub impl @core.RpcHandler for ApiHandler with fn func_meta(self, uri) {\n  ignore(self)\n",
  )
  if plan.mods.is_empty() {
    sb.write_string("  ignore(uri)\n")
  } else {
    for m in plan.mods {
      sb.write_string(
        "  if meta_\{m.slug}(uri) is Some(meta) {\n    return meta\n  }\n",
      )
    }
  }
  sb.write_string("  @core.FuncMeta::default()\n}\n")

  sb.write_string(
    "\n///|\npub impl @core.RpcHandler for ApiHandler with fn call(\n  self,\n  ctx,\n  uri,\n  call_id,\n  raw_arg,\n  tx,\n) {\n  ignore(self)\n",
  )
  if plan.mods.is_empty() {
    sb.write_string("  ignore((ctx, uri, call_id, raw_arg))\n")
  } else {
    for m in plan.mods {
      sb.write_string(
        "  if dispatch_\{m.slug}(ctx, uri, call_id, raw_arg, tx) {\n    return\n  }\n",
      )
    }
  }
  sb.write_string("  tx.send_status(@wire.MissFunc)\n}\n")

  sb.write_string(
    "\n///|\n/// Wrap `ApiHandler` as an `@core.RpcService`.\npub fn service(\n  cfg~ : @core.RpcConfig = @core.RpcConfig::default(),\n) -> @core.RpcService {\n  @core.RpcService(ApiHandler(), cfg~)\n}\n",
  )
  sb.write_string(
    "\n///|\n/// Mount all generated API endpoints (`PUT /` and `PUT /<uri>`) onto `router`.\npub fn mount(\n  router : @srv.Router,\n  cfg~ : @core.RpcConfig = @core.RpcConfig::default(),\n) -> @srv.Router {\n  service(cfg~).mount(router)\n}\n",
  )
  sb.to_string()
}

///|
fn emit_api_moon_pkg(plan : @model.ApiPlan) -> String {
  let seen_pkgs : Map[String, String] = Map([])
  seen_pkgs["anydb/api/hio/http/srv"] = ""
  seen_pkgs["anydb/api/hix/core"] = ""
  seen_pkgs["anydb/api/hix/wire"] = ""
  seen_pkgs["anydb/icode/lib"] = "@icode"
  for m in plan.mods {
    seen_pkgs[m.pkg_path] = m.pkg_alias
    for pkg_path, pkg_alias in m.ext_imports {
      if !seen_pkgs.contains(pkg_path) {
        seen_pkgs[pkg_path] = "@" + pkg_alias
      }
    }
  }
  let lines : Array[String] = []
  for pkg_path, alias_name in seen_pkgs {
    if alias_name.is_empty() {
      lines.push("  \"\{pkg_path}\",")
    } else {
      lines.push("  \"\{pkg_path}\" \{alias_name},")
    }
  }
  lines.sort()
  let sb = StringBuilder()
  sb.write_string(
    "pkgtype(kind: \"library\")\n\nsupported_targets = \"native+wasm+wasm-gc+js\"\n\nimport {\n",
  )
  for l in lines {
    sb.write_string(l + "\n")
  }
  sb.write_string("}\n")
  sb.to_string()
}

///|
/// Emit MoonBit `gen/api/` files from a validated `ApiPlan`.
pub fn emit_api(
  plan : @model.ApiPlan,
  icode_alias~ : String = "@icode",
) -> MbtOutput raise @model.HixGenError {
  let mod_files : Array[(String, String, String?)] = []
  for m in plan.mods {
    let items = build_mod_icode_items(m)
    let mbt_src = emit_mod_mbt(m, items)
    let icode_src = @icode_ast.generate_items(items, icode_alias~) catch {
      err => raise @model.ScanFailed("\{m.rel_path}: " + Show::to_string(err))
    }
    mod_files.push((m.slug, mbt_src, icode_src))
  }
  {
    moon_pkg: emit_api_moon_pkg(plan),
    handler_mbt: emit_handler_mbt(plan),
    mod_files,
  }
}
