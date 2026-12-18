///|
const CORE_PKG : String = "anydb/api/hix/core"

///|
const COOKIE_PKG : String = "anydb/api/hix/cookie"

///|
const CAPTCHA_PKG : String = "anydb/api/hix/captcha"

///|
fn extract_doc_lines(doc : @syntax.DocString) -> Array[String] {
  let out : Array[String] = []
  for line in doc.content {
    let trimmed = line.trim().to_owned()
    if !trimmed.is_empty() {
      out.push(trimmed)
    }
  }
  out
}

///|
fn extract_leading_module_doc(source : String) -> Array[String] {
  let out : Array[String] = []
  for line_view in source.split("\n") {
    let trimmed = line_view.trim().to_owned()
    if trimmed.is_empty() {
      if !out.is_empty() {
        break
      }
      continue
    }
    if trimmed == "///|" {
      if !out.is_empty() {
        break
      }
      continue
    }
    if trimmed.has_prefix("///") {
      let text = trimmed[3:].trim().to_owned()
      if !text.is_empty() {
        out.push(text)
      }
    } else if trimmed.has_prefix("//!") {
      let text = trimmed[3:].trim().to_owned()
      if !text.is_empty() {
        out.push(text)
      }
    } else {
      break
    }
  }
  out
}

///|
fn type_pkg_and_name(ty : @syntax.Type) -> (String, String)? {
  match ty {
    Name(constr_id~, tys=_, loc=_) =>
      match constr_id.id {
        Ident(name~) => Some(("", name))
        Dot(pkg~, id~) => Some((pkg, id))
      }
    _ => None
  }
}

///|
fn is_unit_type(ty : @syntax.Type) -> Bool {
  match ty {
    Name(constr_id~, tys~, loc=_) =>
      match constr_id.id {
        Ident(name="Unit") => tys.is_empty()
        Dot(pkg=_, id="Unit") => tys.is_empty()
        _ => false
      }
    _ => false
  }
}

///|
fn resolve_pkg_path(
  pkg_alias : String,
  imports : Map[String, String],
) -> String? {
  if pkg_alias.is_empty() {
    return None
  }
  imports.get(pkg_alias)
}

///|
fn ext_alias_for_pkg(pkg_path : String) -> String {
  match pkg_path {
    "anydb/api/hix/core" => "core"
    "anydb/api/hix/cookie" => "cookie"
    "anydb/api/hix/captcha" => "captcha"
    _ => "ext_" + @model.slug_from_rel_path(pkg_path)
  }
}

///|
fn validate_wire_type(
  ty : @syntax.Type,
  ctx_label : String,
  allow_top_tuple~ : Bool = false,
) -> @model.WireType raise @model.HixGenError {
  match ty {
    Option(ty=inner, ..) =>
      Option(validate_wire_type(inner, ctx_label, allow_top_tuple=false))
    Tuple(tys~, ..) => {
      let elems : Array[@model.WireType] = []
      for sub in tys {
        elems.push(validate_wire_type(sub, ctx_label, allow_top_tuple=false))
      }
      if elems.length() < 2 {
        raise @model.UnsupportedSignature(
          "\{ctx_label}: tuple must have at least 2 elements",
        )
      }
      if !allow_top_tuple && elems.length() > 6 {
        raise @model.UnsupportedSignature(
          "\{ctx_label}: nested tuple has \{elems.length()} elements (max 6 supported by icode)",
        )
      }
      Tuple(elems)
    }
    Name(constr_id~, tys~, ..) =>
      match constr_id.id {
        Dot(pkg~, id~) =>
          raise @model.UnsupportedSignature(
            "\{ctx_label}: external type `@\{pkg}.\{id}` is not a basic wire type",
          )
        Ident(name~) => {
          let arg_arr : Array[@syntax.Type] = []
          for t in tys {
            arg_arr.push(t)
          }
          if arg_arr.is_empty() {
            match name {
              "Unit" => Unit
              "Bool" => Bool
              "Byte" => Byte
              "Char" => Char
              "Int16" => Int16
              "UInt16" => UInt16
              "Int" | "Int32" => Int32
              "UInt" | "UInt32" => UInt32
              "Int64" => Int64
              "UInt64" => UInt64
              "Float" => Float
              "Double" => Double
              "String" => String
              "Bytes" => Bytes
              _ =>
                raise @model.UnsupportedSignature(
                  "\{ctx_label}: custom type `\{name}` is not allowed; use basic types or tuples",
                )
            }
          } else if arg_arr.length() == 1 {
            match name {
              "Array" =>
                Array(
                  validate_wire_type(
                    arg_arr[0],
                    ctx_label,
                    allow_top_tuple=false,
                  ),
                )
              "FixedArray" =>
                FixedArray(
                  validate_wire_type(
                    arg_arr[0],
                    ctx_label,
                    allow_top_tuple=false,
                  ),
                )
              "Option" =>
                Option(
                  validate_wire_type(
                    arg_arr[0],
                    ctx_label,
                    allow_top_tuple=false,
                  ),
                )
              _ =>
                raise @model.UnsupportedSignature(
                  "\{ctx_label}: generic type `\{name}` is not supported",
                )
            }
          } else if arg_arr.length() == 2 && name == "Map" {
            let k = validate_wire_type(
              arg_arr[0],
              ctx_label,
              allow_top_tuple=false,
            )
            let v = validate_wire_type(
              arg_arr[1],
              ctx_label,
              allow_top_tuple=false,
            )
            Map(k, v)
          } else {
            raise @model.UnsupportedSignature(
              "\{ctx_label}: generic type `\{name}` is not supported",
            )
          }
        }
      }
    _ =>
      raise @model.UnsupportedSignature(
        "\{ctx_label}: function or wildcard type is not supported",
      )
  }
}

///|
fn parse_ext_inner(
  inner : @syntax.Type,
  raw_mod : @model.RawModSpec,
  fn_name : String,
  param_name : String,
) -> @model.ExtType raise @model.HixGenError {
  match inner {
    Name(constr_id~, tys~, ..) => {
      if !tys.is_empty() {
        raise @model.UnsupportedSignature(
          "`Ext[...]` on `\{raw_mod.rel_path}/\{fn_name}` parameter `\{param_name}` cannot have generic type arguments",
        )
      }
      match constr_id.id {
        Dot(pkg~, id~) => {
          let pkg_path = match resolve_pkg_path(pkg, raw_mod.imports) {
            Some(p) => p
            None =>
              raise @model.UnsupportedSignature(
                "`Ext[@\{pkg}.\{id}]` on `\{raw_mod.rel_path}/\{fn_name}`: unknown package alias `@\{pkg}` in moon.pkg",
              )
          }
          {
            pkg_path,
            pkg_alias: ext_alias_for_pkg(pkg_path),
            type_name: id,
            is_captcha: pkg_path == CAPTCHA_PKG && id == "Captcha",
            is_cookie: pkg_path == COOKIE_PKG,
          }
        }
        Ident(name~) =>
          {
            pkg_path: raw_mod.pkg_path,
            pkg_alias: raw_mod.pkg_alias[1:].to_owned(),
            type_name: name,
            is_captcha: false,
            is_cookie: false,
          }
      }
    }
    _ =>
      raise @model.UnsupportedSignature(
        "`Ext[...]` on `\{raw_mod.rel_path}/\{fn_name}` parameter `\{param_name}` must wrap a named type",
      )
  }
}

///|
fn classify_param(
  param : @syntax.Parameter,
  raw_mod : @model.RawModSpec,
  fn_name : String,
) -> @model.ParamSpec raise @model.HixGenError {
  let (name, ty_opt, is_labelled) = match param {
    Positional(binder~, ty~) => (binder.name, ty, false)
    Labelled(binder~, ty~) => (binder.name, ty, true)
    DiscardPositional(ty=_, loc=_) =>
      raise @model.UnsupportedSignature(
        "discard parameter `_` on `\{raw_mod.rel_path}/\{fn_name}` is not supported; give it a parameter name",
      )
    Optional(binder~, default=_, ty=_) =>
      raise @model.UnsupportedSignature(
        "optional parameter `\{binder.name}` on `\{raw_mod.rel_path}/\{fn_name}` is not supported",
      )
    QuestionOptional(binder~, ty=_) =>
      raise @model.UnsupportedSignature(
        "optional parameter `\{binder.name}?` on `\{raw_mod.rel_path}/\{fn_name}` is not supported",
      )
  }
  let ty = match ty_opt {
    Some(t) => t
    None =>
      raise @model.UnsupportedSignature(
        "missing type annotation on `\{raw_mod.rel_path}/\{fn_name}` parameter `\{name}`",
      )
  }
  let role : @model.ParamRole = match type_pkg_and_name(ty) {
    Some((pkg, id)) if !pkg.is_empty() =>
      match resolve_pkg_path(pkg, raw_mod.imports) {
        Some(pkg_path) if pkg_path == CORE_PKG =>
          match id {
            "Ctx" => Ctx
            "SetCookie" => SetCookie
            "SetHeader" => SetHeader
            "StreamTx" =>
              match ty {
                Name(tys~, ..) =>
                  match tys {
                    More(elem_ty, tail=Empty) => {
                      let wt = validate_wire_type(
                        elem_ty,
                        "\{raw_mod.rel_path}/\{fn_name} StreamTx",
                        allow_top_tuple=false,
                      )
                      StreamTx(wt, elem_ty)
                    }
                    _ =>
                      raise @model.UnsupportedSignature(
                        "`StreamTx` parameter `\{name}` on `\{raw_mod.rel_path}/\{fn_name}` must have 1 type argument",
                      )
                  }
                _ =>
                  raise @model.UnsupportedSignature(
                    "invalid `StreamTx` parameter `\{name}`",
                  )
              }
            "Ext" =>
              match ty {
                Name(tys~, ..) =>
                  match tys {
                    More(inner, tail=Empty) =>
                      Ext(parse_ext_inner(inner, raw_mod, fn_name, name))
                    _ =>
                      raise @model.UnsupportedSignature(
                        "`Ext` parameter `\{name}` on `\{raw_mod.rel_path}/\{fn_name}` must have 1 type argument",
                      )
                  }
                _ =>
                  raise @model.UnsupportedSignature(
                    "invalid `Ext` parameter `\{name}`",
                  )
              }
            _ =>
              raise @model.UnsupportedSignature(
                "unsupported `@core.\{id}` parameter `\{name}` on `\{raw_mod.rel_path}/\{fn_name}`",
              )
          }
        _ => {
          let wt = validate_wire_type(
            ty,
            "\{raw_mod.rel_path}/\{fn_name} param `\{name}`",
          )
          Wire(wt, ty)
        }
      }
    _ => {
      let wt = validate_wire_type(
        ty,
        "\{raw_mod.rel_path}/\{fn_name} param `\{name}`",
      )
      Wire(wt, ty)
    }
  }
  { name, is_labelled, role, }
}

///|
fn parse_suberror_decl(
  td : @syntax.TypeDecl,
) -> Result[@model.ErrEnumSpec, String]? {
  match td.components {
    Error(NoPayload) =>
      Some(
        Ok({
          name: td.tycon,
          variants: [(td.tycon, extract_doc_lines(td.doc))],
          doc: extract_doc_lines(td.doc),
        }),
      )
    Error(EnumPayload(constrs)) => {
      let variants : Array[(String, Array[String])] = []
      for c in constrs {
        if c.args is Some(_) {
          return Some(
            Err(
              "suberror `\{td.tycon}` variant `\{c.name.name}` has payload; only unit-only suberror enums are supported",
            ),
          )
        }
        variants.push((c.name.name, extract_doc_lines(c.doc)))
      }
      if variants.is_empty() {
        return Some(
          Err("suberror `\{td.tycon}` must declare at least one variant"),
        )
      }
      Some(Ok({ name: td.tycon, variants, doc: extract_doc_lines(td.doc), }))
    }
    _ => None
  }
}

///|
fn classify_ret_and_err(
  raw_mod : @model.RawModSpec,
  fn_name : String,
  return_type : @syntax.Type?,
  error_type : @syntax.ErrorType,
  suberrors : Map[String, Result[@model.ErrEnumSpec, String]],
) -> ((@model.WireType, @syntax.Type)?, @model.ErrSpec) raise @model.HixGenError {
  let ctx_label = "\{raw_mod.rel_path}/\{fn_name} return"
  let parse_ok = (ty_opt : @syntax.Type?) => {
    match ty_opt {
      None => None
      Some(t) =>
        if is_unit_type(t) {
          None
        } else {
          let wt = validate_wire_type(t, ctx_label, allow_top_tuple=true)
          Some((wt, t))
        }
    }
  }
  match error_type {
    ErrorType(ty=e) => {
      let is_status_or_err = match type_pkg_and_name(e) {
        Some(("", "Error")) => true
        Some((pkg, "StatusError")) =>
          resolve_pkg_path(pkg, raw_mod.imports) == Some(CORE_PKG)
        _ => false
      }
      if is_status_or_err {
        return (parse_ok(return_type), StatusOnly)
      }
      let ok_ty = parse_ok(return_type)
      match type_pkg_and_name(e) {
        Some(("", name)) if suberrors.contains(name) =>
          match suberrors.get(name).unwrap() {
            Ok(spec) => (ok_ty, UnitEnumRaise(spec))
            Err(msg) => raise @model.UnsupportedSignature(msg)
          }
        _ => {
          let wt = validate_wire_type(
            e,
            "\{raw_mod.rel_path}/\{fn_name} error",
            allow_top_tuple=true,
          )
          (ok_ty, BizRaise(wt, e))
        }
      }
    }
    NoErrorType | Noraise(_) =>
      match return_type {
        Some(Name(constr_id~, tys~, ..)) => {
          let short = match constr_id.id {
            Ident(name~) => name
            Dot(pkg=_, id~) => id
          }
          if short == "Result" {
            match tys {
              More(ok_t, tail=More(err_t, tail=Empty)) => {
                let ok_ty = parse_ok(Some(ok_t))
                match type_pkg_and_name(err_t) {
                  Some(("", name)) if suberrors.contains(name) =>
                    match suberrors.get(name).unwrap() {
                      Ok(spec) => (ok_ty, UnitEnumResult(spec))
                      Err(msg) => raise @model.UnsupportedSignature(msg)
                    }
                  _ => {
                    let wt = validate_wire_type(
                      err_t,
                      "\{raw_mod.rel_path}/\{fn_name} error",
                      allow_top_tuple=true,
                    )
                    (ok_ty, BizResult(wt, err_t))
                  }
                }
              }
              _ =>
                raise @model.UnsupportedSignature(
                  "`Result` return type on `\{raw_mod.rel_path}/\{fn_name}` must have 2 type parameters",
                )
            }
          } else {
            (parse_ok(return_type), NoErr)
          }
        }
        _ => (parse_ok(return_type), NoErr)
      }
    DefaultErrorType(_) | MaybeError(_) =>
      raise @model.UnsupportedSignature(
        "generic `raise` / `raise?` error on `\{raw_mod.rel_path}/\{fn_name}` is not supported; use `raise @core.StatusError`, `raise MyErr`, or `Result[T, E]`",
      )
  }
}

///|
/// Validate raw scanned modules into a complete `ApiPlan`.
pub fn build_plan(
  raw_mods : Array[@model.RawModSpec],
) -> @model.ApiPlan raise @model.HixGenError {
  let mods : Array[@model.ModSpec] = []
  let seen_uris : Map[String, Bool] = Map([])
  let mut any_captcha = false
  let mut any_cookie = false

  for raw in raw_mods {
    let suberrors : Map[String, Result[@model.ErrEnumSpec, String]] = Map([])
    let parsed_impls : Array[Array[@syntax.Impl]] = []
    let mut module_doc : Array[String] = []
    for file in raw.files {
      if module_doc.is_empty() {
        module_doc = extract_leading_module_doc(file.source)
      }
      let (impls, reports) = @parser.parse_string(file.source)
      if !reports.is_empty() {
        raise @model.ScanFailed("\{file.path}: " + reports[0].msg)
      }
      let impl_arr = impls.to_array()
      for top in impl_arr {
        if top is TopTypeDef(td) {
          if parse_suberror_decl(td) is Some(res) {
            let is_pub = td.type_vis is Pub(_)
            if is_pub {
              suberrors[td.tycon] = res
            } else {
              suberrors[td.tycon] = Err(
                "suberror `\{td.tycon}` used by RPC must be `pub suberror`",
              )
            }
          }
        }
      }
      parsed_impls.push(impl_arr)
    }

    let funcs : Array[@model.FnSpec] = []
    let used_suberror_map : Map[String, @model.ErrEnumSpec] = Map([])
    let ext_imports : Map[String, String] = Map([])

    for impls in parsed_impls {
      for top in impls {
        match top {
          TopFuncDef(fun_decl~, ..) => {
            guard fun_decl.vis is Pub(_) else { continue }
            if fun_decl.type_name is Some(_) {
              continue
            }
            let fn_name = fun_decl.name.name
            if !fun_decl.quantifiers.is_empty() {
              raise @model.UnsupportedSignature(
                "generic RPC function `\{raw.rel_path}/\{fn_name}` is not supported",
              )
            }
            let uri = raw.rel_path + "/" + fn_name
            if seen_uris.contains(uri) {
              raise @model.DuplicateUri(uri)
            }
            seen_uris[uri] = true

            let params : Array[@model.ParamSpec] = []
            let wire_args : Array[(String, @model.WireType, @syntax.Type)] = []
            let mut writes_head = false
            let mut stream_cnt = 0
            let mut needs_captcha = false

            if fun_decl.decl_params is Some(param_list) {
              for p in param_list {
                let fp = classify_param(p, raw, fn_name)
                match fp.role {
                  SetCookie | SetHeader => writes_head = true
                  StreamTx(_) => stream_cnt += 1
                  Ext(ext) => {
                    if ext.is_captcha {
                      needs_captcha = true
                      any_captcha = true
                    }
                    if ext.is_cookie {
                      any_cookie = true
                    }
                    if ext.pkg_path != CORE_PKG {
                      ext_imports[ext.pkg_path] = ext.pkg_alias
                    }
                  }
                  Ctx => ()
                  Wire(wt, ty) => wire_args.push((fp.name, wt, ty))
                }
                params.push(fp)
              }
            }
            if stream_cnt > 1 {
              raise @model.UnsupportedSignature(
                "function `\{uri}` can declare at most one `StreamTx` parameter",
              )
            }
            let is_stream = stream_cnt == 1
            let (ok_ty, err) = classify_ret_and_err(
              raw,
              fn_name,
              fun_decl.return_type,
              fun_decl.error_type,
              suberrors,
            )
            if is_stream && ok_ty is Some(_) {
              raise @model.UnsupportedSignature(
                "stream function `\{uri}` must return `Unit`",
              )
            }
            match err {
              UnitEnumRaise(spec) | UnitEnumResult(spec) =>
                used_suberror_map[spec.name] = spec
              _ => ()
            }
            funcs.push({
              name: fn_name,
              uri,
              is_async: fun_decl.is_async is Some(_),
              doc: extract_doc_lines(fun_decl.doc),
              params,
              wire_args,
              ok_ty,
              err,
              writes_head,
              is_stream,
              needs_captcha,
            })
          }
          _ => ()
        }
      }
    }

    if funcs.is_empty() {
      continue
    }
    funcs.sort_by((a, b) => a.name.compare(b.name))
    let used_suberrors : Array[@model.ErrEnumSpec] = []
    for _, spec in used_suberror_map {
      used_suberrors.push(spec)
    }
    used_suberrors.sort_by((a, b) => a.name.compare(b.name))
    mods.push({
      rel_path: raw.rel_path,
      slug: raw.slug,
      pkg_path: raw.pkg_path,
      pkg_alias: raw.pkg_alias,
      doc: module_doc,
      funcs,
      used_suberrors,
      ext_imports,
    })
  }

  { mods, any_captcha, any_cookie, }
}
