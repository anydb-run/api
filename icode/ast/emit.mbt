///|
priv enum CoderKind {
  Direct(String, String, String, String)
  MonoArray(Bool, CoderKind, Bool)
  MonoOption(CoderKind)
}

///|
priv struct CoderInfo {
  kind : CoderKind
  enc_ty : String
  dec_ty : String
  enc_new : String
  dec_new : String
  is_any : Bool
  has_arr : Bool
}

///|
fn direct_coder(
  enc_ty : String,
  dec_ty : String,
  enc_new : String,
  dec_new : String,
  is_any~ : Bool = false,
  has_arr~ : Bool = false,
) -> CoderInfo {
  {
    kind: Direct(enc_ty, dec_ty, enc_new, dec_new),
    enc_ty,
    dec_ty,
    enc_new,
    dec_new,
    is_any,
    has_arr,
  }
}

///|
fn named_coder(lib_alias : String, base : String) -> CoderInfo {
  let enc_ty = "\{lib_alias}.\{base}Enc"
  let dec_ty = "\{lib_alias}.\{base}Dec"
  direct_coder(enc_ty, dec_ty, "\{enc_ty}::new()", "\{dec_ty}::new()")
}

///|
fn render_long_ident(id : @syntax.LongIdent) -> String {
  match id {
    Ident(name~) => name
    Dot(pkg~, id~) => "@" + pkg + "." + id
  }
}

///|
pub fn render_type(ty : @syntax.Type) -> String raise GenError {
  match ty {
    Name(constr_id~, tys~, loc=_) => {
      let base = render_long_ident(constr_id.id)
      if tys.is_empty() {
        base
      } else {
        let parts : Array[String] = []
        for t in tys {
          parts.push(render_type(t))
        }
        base + "[" + parts.join(", ") + "]"
      }
    }
    Option(ty=inner, loc=_, question_loc=_) => render_type(inner) + "?"
    Tuple(tys~, loc=_) => {
      let parts : Array[String] = []
      for t in tys {
        parts.push(render_type(t))
      }
      "(" + parts.join(", ") + ")"
    }
    _ => raise UnsupportedType("function or wildcard type")
  }
}

///|
fn any_coder(lib_alias : String, ty_str : String) -> CoderInfo {
  direct_coder(
    "\{lib_alias}.AnyEnc[\{ty_str}]",
    "\{lib_alias}.AnyDec[\{ty_str}]",
    "\{lib_alias}.Encode::icode_enc()",
    "\{lib_alias}.Decode::icode_dec()",
    is_any=true,
  )
}

///|
fn option_coder(
  inner : @syntax.Type,
  lib_alias : String,
  type_params : Array[String],
  local_items : Map[String, ItemSpec],
) -> CoderInfo raise GenError {
  let inner_ty = render_type(inner)
  let inner_c = map_type(inner, lib_alias, type_params, local_items)
  let enc_ty = "\{lib_alias}.OptEnc[\{inner_ty}]"
  let dec_ty = "\{lib_alias}.OptDec[\{inner_ty}]"
  let enc_new = "\{lib_alias}.OptEnc::new(\{wrap_any_enc(inner_ty, inner_c, lib_alias)})"
  let dec_new = "\{lib_alias}.OptDec::new(\{wrap_any_dec(inner_ty, inner_c, lib_alias)})"
  let kind = if inner_c.is_any {
    Direct(enc_ty, dec_ty, enc_new, dec_new)
  } else {
    MonoOption(inner_c.kind)
  }
  { kind, enc_ty, dec_ty, enc_new, dec_new, is_any: false, has_arr: false, }
}

///|
fn unary_coll_coder(
  lib_alias : String,
  prefix : String,
  elem : @syntax.Type,
  type_params : Array[String],
  local_items : Map[String, ItemSpec],
) -> CoderInfo raise GenError {
  let t0_str = render_type(elem)
  let c0 = map_type(elem, lib_alias, type_params, local_items)
  direct_coder(
    "\{lib_alias}.\{prefix}Enc[\{t0_str}]",
    "\{lib_alias}.\{prefix}Dec[\{t0_str}]",
    "\{lib_alias}.\{prefix}Enc::new(\{wrap_any_enc(t0_str, c0, lib_alias)})",
    "\{lib_alias}.\{prefix}Dec::new(\{wrap_any_dec(t0_str, c0, lib_alias)})",
  )
}

///|
fn binary_coll_coder(
  lib_alias : String,
  prefix : String,
  t0 : @syntax.Type,
  t1 : @syntax.Type,
  type_params : Array[String],
  local_items : Map[String, ItemSpec],
) -> CoderInfo raise GenError {
  let t0_str = render_type(t0)
  let t1_str = render_type(t1)
  let c0 = map_type(t0, lib_alias, type_params, local_items)
  let c1 = map_type(t1, lib_alias, type_params, local_items)
  direct_coder(
    "\{lib_alias}.\{prefix}Enc[\{t0_str}, \{t1_str}]",
    "\{lib_alias}.\{prefix}Dec[\{t0_str}, \{t1_str}]",
    "\{lib_alias}.\{prefix}Enc::new(\{wrap_any_enc(t0_str, c0, lib_alias)}, \{wrap_any_enc(t1_str, c1, lib_alias)})",
    "\{lib_alias}.\{prefix}Dec::new(\{wrap_any_dec(t0_str, c0, lib_alias)}, \{wrap_any_dec(t1_str, c1, lib_alias)})",
  )
}

///|
fn map_type(
  ty : @syntax.Type,
  lib_alias : String,
  type_params : Array[String],
  local_items : Map[String, ItemSpec],
) -> CoderInfo raise GenError {
  let ty_str = render_type(ty)
  match ty {
    Option(ty=inner, loc=_, question_loc=_) =>
      option_coder(inner, lib_alias, type_params, local_items)
    Tuple(_) => any_coder(lib_alias, ty_str)
    Name(constr_id~, tys~, loc=_) =>
      match constr_id.id {
        Ident(name~) => {
          if type_params.contains(name) && tys.is_empty() {
            return direct_coder(
              "\{lib_alias}.AnyEnc[\{name}]",
              "\{lib_alias}.AnyDec[\{name}]",
              "enc_\{name}",
              "dec_\{name}",
              is_any=true,
            )
          }
          let arg_arr : Array[@syntax.Type] = []
          for t in tys {
            arg_arr.push(t)
          }
          if arg_arr.is_empty() {
            match name {
              "Unit" => return named_coder(lib_alias, "Unit")
              "Bool" => return named_coder(lib_alias, "Bool")
              "Byte" => return named_coder(lib_alias, "Byte")
              "Int16" => return named_coder(lib_alias, "Int16")
              "UInt16" => return named_coder(lib_alias, "UInt16")
              "Int" | "Int32" => return named_coder(lib_alias, "Int")
              "UInt" | "UInt32" => return named_coder(lib_alias, "UInt")
              "Int64" => return named_coder(lib_alias, "Int64")
              "UInt64" => return named_coder(lib_alias, "UInt64")
              "Float" => return named_coder(lib_alias, "Float")
              "Double" => return named_coder(lib_alias, "Double")
              "Char" => return named_coder(lib_alias, "Char")
              "String" => return named_coder(lib_alias, "Str")
              "Bytes" => return named_coder(lib_alias, "Bytes")
              _ =>
                match local_items.get(name) {
                  Some(spec) if spec.type_params.is_empty() =>
                    return direct_coder(
                      if spec.gen_encode {
                        "\{name}Enc"
                      } else {
                        "\{lib_alias}.AnyEnc[\{name}]"
                      },
                      if spec.gen_decode {
                        "\{name}Dec"
                      } else {
                        "\{lib_alias}.AnyDec[\{name}]"
                      },
                      if spec.gen_encode {
                        "\{name}Enc::new()"
                      } else {
                        "\{lib_alias}.Encode::icode_enc()"
                      },
                      if spec.gen_decode {
                        "\{name}Dec::new()"
                      } else {
                        "\{lib_alias}.Decode::icode_dec()"
                      },
                      has_arr=spec.gen_encode && spec.body is Struct(_, _),
                    )
                  _ => ()
                }
            }
          } else if arg_arr.length() == 1 {
            let t0 = arg_arr[0]
            match name {
              "Array" | "FixedArray" => {
                let is_fixed = name == "FixedArray"
                let t0_str = render_type(t0)
                let c0 = map_type(t0, lib_alias, type_params, local_items)
                let enc_ty = "\{lib_alias}.\{name}Enc[\{t0_str}]"
                let dec_ty = "\{lib_alias}.\{name}Dec[\{t0_str}]"
                let enc_new = "\{lib_alias}.\{name}Enc::new(\{wrap_any_enc(t0_str, c0, lib_alias)})"
                let dec_new = "\{lib_alias}.\{name}Dec::new(\{wrap_any_dec(t0_str, c0, lib_alias)})"
                let kind = if c0.is_any {
                  Direct(enc_ty, dec_ty, enc_new, dec_new)
                } else {
                  MonoArray(is_fixed, c0.kind, !is_fixed && c0.has_arr)
                }
                return {
                  kind,
                  enc_ty,
                  dec_ty,
                  enc_new,
                  dec_new,
                  is_any: false,
                  has_arr: false,
                }
              }
              "Option" =>
                return option_coder(t0, lib_alias, type_params, local_items)
              "Set" | "SortedSet" =>
                return unary_coll_coder(
                  lib_alias, name, t0, type_params, local_items,
                )
              _ => ()
            }
          } else if arg_arr.length() == 2 {
            match name {
              "Result" | "Map" | "SortedMap" =>
                return binary_coll_coder(
                  lib_alias,
                  name,
                  arg_arr[0],
                  arg_arr[1],
                  type_params,
                  local_items,
                )
              _ => ()
            }
          }
          any_coder(lib_alias, ty_str)
        }
        Dot(pkg~, id~) => {
          let arg_arr : Array[@syntax.Type] = []
          for t in tys {
            arg_arr.push(t)
          }
          if arg_arr.length() == 1 &&
            (
              (pkg == "set" && id == "Set") ||
              (pkg == "sorted_set" && id == "SortedSet")
            ) {
            return unary_coll_coder(
              lib_alias,
              id,
              arg_arr[0],
              type_params,
              local_items,
            )
          }
          if arg_arr.length() == 2 && pkg == "sorted_map" && id == "SortedMap" {
            return binary_coll_coder(
              lib_alias,
              id,
              arg_arr[0],
              arg_arr[1],
              type_params,
              local_items,
            )
          }
          any_coder(lib_alias, ty_str)
        }
      }
    _ => raise UnsupportedType(ty_str)
  }
}

///|
fn wrap_any_enc(ty_str : String, c : CoderInfo, lib_alias : String) -> String {
  if c.is_any {
    c.enc_new
  } else {
    "{ let e : \{c.enc_ty} = \{c.enc_new}; \{lib_alias}.AnyEnc::new(reserve=n => e.reserve(n), encode=(v : \{ty_str}) => e.encode(v), collect=o => e.collect(o)) }"
  }
}

///|
fn wrap_any_dec(ty_str : String, c : CoderInfo, lib_alias : String) -> String {
  if c.is_any {
    c.dec_new
  } else {
    "{ let d : \{c.dec_ty} = \{c.dec_new}; \{lib_alias}.AnyDec::new(populate=(inp, n) => d.populate(inp, n), validate=() => d.validate(), decode=() => (d.decode() : \{ty_str})) }"
  }
}

///|
fn format_type_params(params : Array[String], bounds : String) -> String {
  if params.is_empty() {
    ""
  } else if bounds.is_empty() {
    "[" + params.join(", ") + "]"
  } else {
    "[" + params.map(p => "\{p} : \{bounds}").join(", ") + "]"
  }
}

///|
fn format_self_ty(name : String, params : Array[String]) -> String {
  if params.is_empty() {
    name
  } else {
    name + "[" + params.join(", ") + "]"
  }
}

///|
fn default_val_expr(f : FieldSpec, ty_str : String) -> String {
  match f.default {
    Expr(e) => e
    Std | None => "(Default::default() : \{ty_str})"
  }
}

///|
fn emit_kind_fields(
  sb : StringBuilder,
  prefix : String,
  kind : CoderKind,
  lib_alias : String,
  is_enc : Bool,
  fld_vis : String,
) -> Unit {
  match kind {
    Direct(enc_ty, dec_ty, _, _) => {
      let ty = if is_enc { enc_ty } else { dec_ty }
      sb.write_string("  \{fld_vis}\{prefix} : \{ty}\n")
    }
    MonoArray(_, elem, _) => {
      let lty = if is_enc {
        "\{lib_alias}.LenEnc"
      } else {
        "\{lib_alias}.LenDec"
      }
      sb.write_string("  \{fld_vis}\{prefix}__len : \{lty}\n")
      emit_kind_fields(sb, "\{prefix}__el", elem, lib_alias, is_enc, fld_vis)
    }
    MonoOption(inner) => {
      let bty = if is_enc {
        "\{lib_alias}.BoolEnc"
      } else {
        "\{lib_alias}.BoolDec"
      }
      sb.write_string("  \{fld_vis}\{prefix}__tag : \{bty}\n")
      emit_kind_fields(sb, "\{prefix}__some", inner, lib_alias, is_enc, fld_vis)
    }
  }
}

///|
fn emit_kind_init(
  sb : StringBuilder,
  prefix : String,
  kind : CoderKind,
  lib_alias : String,
  is_enc : Bool,
) -> Unit {
  match kind {
    Direct(_, _, enc_new, dec_new) => {
      let init_expr = if is_enc { enc_new } else { dec_new }
      sb.write_string("    \{prefix}: \{init_expr},\n")
    }
    MonoArray(_, elem, _) => {
      let lnew = if is_enc {
        "\{lib_alias}.LenEnc::new()"
      } else {
        "\{lib_alias}.LenDec::new()"
      }
      sb.write_string("    \{prefix}__len: \{lnew},\n")
      emit_kind_init(sb, "\{prefix}__el", elem, lib_alias, is_enc)
    }
    MonoOption(inner) => {
      let bnew = if is_enc {
        "\{lib_alias}.BoolEnc::new()"
      } else {
        "\{lib_alias}.BoolDec::new()"
      }
      sb.write_string("    \{prefix}__tag: \{bnew},\n")
      emit_kind_init(sb, "\{prefix}__some", inner, lib_alias, is_enc)
    }
  }
}

///|
fn emit_kind_reserve(
  sb : StringBuilder,
  indent : String,
  prefix : String,
  kind : CoderKind,
  n_expr : String,
) -> Unit {
  match kind {
    Direct(_, _, _, _) =>
      sb.write_string("\{indent}self.\{prefix}.reserve(\{n_expr})\n")
    MonoArray(_, _, _) =>
      sb.write_string("\{indent}self.\{prefix}__len.reserve(\{n_expr})\n")
    MonoOption(_) =>
      sb.write_string("\{indent}self.\{prefix}__tag.reserve(\{n_expr})\n")
  }
}

///|
fn emit_kind_encode(
  sb : StringBuilder,
  indent : String,
  prefix : String,
  kind : CoderKind,
  val_expr : String,
  depth : Int32,
) -> Unit {
  match kind {
    Direct(_, _, _, _) =>
      sb.write_string("\{indent}self.\{prefix}.encode(\{val_expr})\n")
    MonoArray(_, elem, has_arr) => {
      sb.write_string("\{indent}let _arr\{depth} = \{val_expr}\n")
      sb.write_string("\{indent}let _n\{depth} = _arr\{depth}.length()\n")
      sb.write_string("\{indent}self.\{prefix}__len.push(_n\{depth})\n")
      if has_arr {
        sb.write_string(
          "\{indent}self.\{prefix}__el.encode_arr(_arr\{depth})\n",
        )
      } else {
        sb.write_string("\{indent}if _n\{depth} != 0 {\n")
        emit_kind_reserve(
          sb,
          indent + "  ",
          "\{prefix}__el",
          elem,
          "_n\{depth}",
        )
        sb.write_string("\{indent}  for _item\{depth} in _arr\{depth} {\n")
        emit_kind_encode(
          sb,
          indent + "    ",
          "\{prefix}__el",
          elem,
          "_item\{depth}",
          depth + 1,
        )
        sb.write_string("\{indent}  }\n\{indent}}\n")
      }
    }
    MonoOption(inner) => {
      sb.write_string("\{indent}match \{val_expr} {\n")
      sb.write_string("\{indent}  Some(_x\{depth}) => {\n")
      sb.write_string("\{indent}    self.\{prefix}__tag.encode(true)\n")
      emit_kind_reserve(sb, indent + "    ", "\{prefix}__some", inner, "1")
      emit_kind_encode(
        sb,
        indent + "    ",
        "\{prefix}__some",
        inner,
        "_x\{depth}",
        depth + 1,
      )
      sb.write_string("\{indent}  }\n")
      sb.write_string("\{indent}  None => self.\{prefix}__tag.encode(false)\n")
      sb.write_string("\{indent}}\n")
    }
  }
}

///|
fn emit_kind_collect(
  sb : StringBuilder,
  indent : String,
  prefix : String,
  kind : CoderKind,
  out_expr : String,
) -> Unit {
  match kind {
    Direct(_, _, _, _) =>
      sb.write_string("\{indent}self.\{prefix}.collect(\{out_expr})\n")
    MonoArray(_, elem, _) => {
      sb.write_string("\{indent}self.\{prefix}__len.collect(\{out_expr})\n")
      emit_kind_collect(sb, indent, "\{prefix}__el", elem, out_expr)
    }
    MonoOption(inner) => {
      sb.write_string("\{indent}self.\{prefix}__tag.collect(\{out_expr})\n")
      emit_kind_collect(sb, indent, "\{prefix}__some", inner, out_expr)
    }
  }
}

///|
fn emit_kind_populate(
  sb : StringBuilder,
  indent : String,
  prefix : String,
  kind : CoderKind,
  inp_expr : String,
  n_expr : String,
  depth : Int32,
) -> Unit {
  match kind {
    Direct(_, _, _, _) =>
      sb.write_string(
        "\{indent}self.\{prefix}.populate(\{inp_expr}, \{n_expr})\n",
      )
    MonoArray(_, elem, _) => {
      sb.write_string(
        "\{indent}self.\{prefix}__len.populate(\{inp_expr}, \{n_expr})\n",
      )
      emit_kind_populate(
        sb,
        indent,
        "\{prefix}__el",
        elem,
        inp_expr,
        "self.\{prefix}__len.sum()",
        depth + 1,
      )
    }
    MonoOption(inner) => {
      sb.write_string(
        "\{indent}let _tn\{depth} = self.\{prefix}__tag.populate_count(\{inp_expr}, \{n_expr})\n",
      )
      emit_kind_populate(
        sb,
        indent,
        "\{prefix}__some",
        inner,
        inp_expr,
        "_tn\{depth}",
        depth + 1,
      )
    }
  }
}

///|
fn emit_kind_validate(
  sb : StringBuilder,
  indent : String,
  prefix : String,
  kind : CoderKind,
) -> Unit {
  match kind {
    Direct(_, _, _, _) =>
      sb.write_string("\{indent}self.\{prefix}.validate()\n")
    MonoArray(_, elem, _) =>
      emit_kind_validate(sb, indent, "\{prefix}__el", elem)
    MonoOption(inner) =>
      emit_kind_validate(sb, indent, "\{prefix}__some", inner)
  }
}

///|
fn emit_kind_decode(prefix : String, kind : CoderKind, depth : Int32) -> String {
  match kind {
    Direct(_, _, _, _) => "self.\{prefix}.decode()"
    MonoArray(fixed, elem, _) => {
      let elem_dec = emit_kind_decode("\{prefix}__el", elem, depth + 1)
      if fixed {
        "{ let _n\{depth} = self.\{prefix}__len.next(); FixedArray::makei(_n\{depth}, _ => \{elem_dec}) }"
      } else {
        "{ let _n\{depth} = self.\{prefix}__len.next(); let _out\{depth} = Array(capacity=_n\{depth}); for _ in 0..<_n\{depth} { _out\{depth}.push(\{elem_dec}) }; _out\{depth} }"
      }
    }
    MonoOption(inner) => {
      let inner_dec = emit_kind_decode("\{prefix}__some", inner, depth + 1)
      "(if self.\{prefix}__tag.decode() { Some(\{inner_dec}) } else { None })"
    }
  }
}

///|
fn collect_array_elems_ty(ty : @syntax.Type, out : Map[String, Bool]) -> Unit {
  match ty {
    Name(constr_id~, tys~, loc=_) => {
      match constr_id.id {
        Ident(name="Array") =>
          for t in tys {
            match t {
              Name(constr_id=c0, tys=t0_tys, loc=_) =>
                match c0.id {
                  Ident(name=el_name) =>
                    if t0_tys.is_empty() {
                      out.set(el_name, true)
                    }
                  _ => ()
                }
              _ => ()
            }
          }
        _ => ()
      }
      for t in tys {
        collect_array_elems_ty(t, out)
      }
    }
    Option(ty=inner, loc=_, question_loc=_) =>
      collect_array_elems_ty(inner, out)
    Tuple(tys~, loc=_) =>
      for t in tys {
        collect_array_elems_ty(t, out)
      }
    _ => ()
  }
}

///|
fn collect_array_elems(items : Array[ItemSpec]) -> Map[String, Bool] {
  let out : Map[String, Bool] = Map([], capacity=items.length())
  for item in items {
    match item.body {
      Struct(_, fields) =>
        for f in fields {
          if !f.skip {
            collect_array_elems_ty(f.ty, out)
          }
        }
      Enum(variants) =>
        for v in variants {
          for f in v.fields {
            collect_array_elems_ty(f.ty, out)
          }
        }
    }
  }
  out
}

///|
fn emit_struct_encode(
  spec : ItemSpec,
  style : StructStyle,
  fields : Array[FieldSpec],
  lib_alias : String,
  local_items : Map[String, ItemSpec],
  array_elems : Map[String, Bool],
) -> String raise GenError {
  let vis = if spec.is_pub { "pub " } else { "priv " }
  let fld_vis = if spec.is_pub { "priv " } else { "" }
  let pub_fn = if spec.is_pub { "pub " } else { "" }
  let tp = format_type_params(spec.type_params, "")
  let self_ty = format_self_ty(spec.name, spec.type_params)
  let enc_name = "\{spec.name}Enc"
  let enc_ty = format_self_ty(enc_name, spec.type_params)
  let live_fields : Array[(Int32, FieldSpec, CoderInfo)] = []
  for i, f in fields {
    if !f.skip {
      let ci = map_type(f.ty, lib_alias, spec.type_params, local_items)
      live_fields.push((i, f, ci))
    }
  }
  let sb = StringBuilder()
  sb.write_string("///|\n\{vis}struct \{enc_ty} {\n")
  for item in live_fields {
    let (_, f, ci) = item
    emit_kind_fields(sb, "f_\{f.name}", ci.kind, lib_alias, true, fld_vis)
  }
  sb.write_string("  \{fld_vis}mut any : Bool\n}\n\n///|\n")
  let new_params = spec.type_params
    .map(p => "enc_\{p} : \{lib_alias}.AnyEnc[\{p}]")
    .join(", ")
  sb.write_string(
    "\{pub_fn}fn\{tp} \{enc_name}::new(\{new_params}) -> \{enc_ty} {\n  {\n",
  )
  for item in live_fields {
    let (_, f, ci) = item
    emit_kind_init(sb, "f_\{f.name}", ci.kind, lib_alias, true)
  }
  let inline_attr = if live_fields.length() <= 12 { "#inline\n" } else { "" }
  sb.write_string("    any: false,\n  }\n}\n\n///|\n")
  sb.write_string(
    "\{inline_attr}\{pub_fn}fn\{tp} \{enc_name}::reserve(self : \{enc_ty}, n : Int) -> Unit {\n",
  )
  if live_fields.is_empty() {
    sb.write_string("  ignore((self, n))\n")
  } else {
    for item in live_fields {
      let (_, f, ci) = item
      emit_kind_reserve(sb, "  ", "f_\{f.name}", ci.kind, "n")
    }
  }
  sb.write_string("}\n\n///|\n")
  sb.write_string(
    "\{inline_attr}\{pub_fn}fn\{tp} \{enc_name}::encode(self : \{enc_ty}, v : \{self_ty}) -> Unit {\n",
  )
  sb.write_string("  self.any = true\n")
  match style {
    Unit => if live_fields.is_empty() { sb.write_string("  ignore(v)\n") }
    Tuple => {
      let pats : Array[String] = []
      for i, f in fields {
        if f.skip {
          pats.push("_")
        } else {
          pats.push("_v\{i}")
        }
      }
      let pat_str = pats.join(", ")
      sb.write_string("  let \{spec.name}(\{pat_str}) = v\n")
      for item in live_fields {
        let (idx, f, ci) = item
        emit_kind_encode(sb, "  ", "f_\{f.name}", ci.kind, "_v\{idx}", 0)
      }
    }
    Record =>
      for item in live_fields {
        let (_, f, ci) = item
        emit_kind_encode(sb, "  ", "f_\{f.name}", ci.kind, "v.\{f.name}", 0)
      }
  }
  if spec.type_params.is_empty() &&
    (spec.is_pub || array_elems.get(spec.name) == Some(true)) {
    sb.write_string("}\n\n///|\n")
    sb.write_string(
      "\{pub_fn}fn \{enc_name}::encode_arr(self : \{enc_ty}, arr : Array[\{self_ty}]) -> Unit {\n",
    )
    sb.write_string(
      "  let n = arr.length()\n  if n == 0 {\n    return\n  }\n  self.any = true\n",
    )
    if !live_fields.is_empty() {
      sb.write_string(
        "  self.reserve(n)\n  for i in 0..<n {\n    let v = arr.unsafe_get(i)\n",
      )
      match style {
        Unit => ()
        Tuple => {
          let pats : Array[String] = []
          for i, f in fields {
            if f.skip {
              pats.push("_")
            } else {
              pats.push("_v\{i}")
            }
          }
          let pat_str = pats.join(", ")
          sb.write_string("    let \{spec.name}(\{pat_str}) = v\n")
          for item in live_fields {
            let (idx, f, ci) = item
            emit_kind_encode(sb, "    ", "f_\{f.name}", ci.kind, "_v\{idx}", 0)
          }
        }
        Record =>
          for item in live_fields {
            let (_, f, ci) = item
            emit_kind_encode(
              sb,
              "    ",
              "f_\{f.name}",
              ci.kind,
              "v.\{f.name}",
              0,
            )
          }
      }
      sb.write_string("  }\n")
    }
  }
  sb.write_string("}\n\n///|\n")
  sb.write_string(
    "\{pub_fn}fn\{tp} \{enc_name}::collect(self : \{enc_ty}, out : \{lib_alias}.Out) -> Unit {\n",
  )
  sb.write_string(
    "  if !self.any {\n    return\n  }\n  self.any = false\n  let node = out.node(\{live_fields.length()})\n",
  )
  for item in live_fields {
    let (_, f, ci) = item
    emit_kind_collect(sb, "  ", "f_\{f.name}", ci.kind, "out")
  }
  sb.write_string("  out.node_end(node)\n}\n\n///|\n")
  let impl_tp = format_type_params(spec.type_params, "\{lib_alias}.Encode")
  let new_args = spec.type_params
    .map(_ => "\{lib_alias}.Encode::icode_enc()")
    .join(", ")
  sb.write_string(
    "\{pub_fn}impl\{impl_tp} \{lib_alias}.Encode for \{self_ty} with icode_enc() {\n",
  )
  sb.write_string("  let e = \{enc_name}::new(\{new_args})\n")
  sb.write_string(
    "  \{lib_alias}.AnyEnc::new(reserve=n => e.reserve(n), encode=v => e.encode(v), collect=o => e.collect(o))\n}\n\n///|\n",
  )
  sb.write_string(
    "\{pub_fn}fn\{impl_tp} \{spec.name}::icode_encode(self : \{self_ty}) -> Bytes {\n",
  )
  sb.write_string("  \{lib_alias}.encode(self)\n}\n")
  sb.to_string()
}

///|
fn emit_struct_decode(
  spec : ItemSpec,
  style : StructStyle,
  fields : Array[FieldSpec],
  lib_alias : String,
  local_items : Map[String, ItemSpec],
) -> String raise GenError {
  let vis = if spec.is_pub { "pub " } else { "priv " }
  let fld_vis = if spec.is_pub { "priv " } else { "" }
  let pub_fn = if spec.is_pub { "pub " } else { "" }
  let tp = format_type_params(spec.type_params, "")
  let self_ty = format_self_ty(spec.name, spec.type_params)
  let dec_name = "\{spec.name}Dec"
  let dec_ty = format_self_ty(dec_name, spec.type_params)
  let live_fields : Array[(Int32, FieldSpec, CoderInfo)] = []
  let field_kinds : Array[CoderKind?] = []
  for i, f in fields {
    if !f.skip {
      let ci = map_type(f.ty, lib_alias, spec.type_params, local_items)
      live_fields.push((i, f, ci))
      field_kinds.push(Some(ci.kind))
    } else {
      field_kinds.push(None)
    }
  }
  let live_n = live_fields.length()
  let mut required = 0
  for item in live_fields {
    let (_, f, _) = item
    if f.default == None {
      required += 1
    } else {
      break
    }
  }
  let has_default = required < live_n
  let sb = StringBuilder()
  sb.write_string("///|\n\{vis}struct \{dec_ty} {\n")
  for item in live_fields {
    let (_, f, ci) = item
    emit_kind_fields(sb, "f_\{f.name}", ci.kind, lib_alias, false, fld_vis)
  }
  if has_default {
    sb.write_string("  \{fld_vis}mut field_n : Int\n")
  } else if live_n > 0 {
    sb.write_string("  \{fld_vis}mut live : Bool\n")
  }
  sb.write_string("}\n\n///|\n")
  let new_params = spec.type_params
    .map(p => "dec_\{p} : \{lib_alias}.AnyDec[\{p}]")
    .join(", ")
  if !has_default && live_n == 0 {
    sb.write_string(
      "\{pub_fn}fn\{tp} \{dec_name}::new(\{new_params}) -> \{dec_ty} {\n  \{dec_name}::{  }\n}\n\n///|\n#warnings(\"-unused_error_type\")\n",
    )
  } else {
    sb.write_string(
      "\{pub_fn}fn\{tp} \{dec_name}::new(\{new_params}) -> \{dec_ty} {\n  {\n",
    )
    for item in live_fields {
      let (_, f, ci) = item
      emit_kind_init(sb, "f_\{f.name}", ci.kind, lib_alias, false)
    }
    if has_default {
      sb.write_string("    field_n: 0,\n")
    } else {
      sb.write_string("    live: false,\n")
    }
    sb.write_string("  }\n}\n\n///|\n#warnings(\"-unused_error_type\")\n")
  }
  sb.write_string(
    "\{pub_fn}fn\{tp} \{dec_name}::populate(self : \{dec_ty}, inp : \{lib_alias}.In, n : Int) -> Unit raise \{lib_alias}.IcodeError {\n",
  )
  sb.write_string("  if n == 0 {\n")
  if has_default {
    sb.write_string("    self.field_n = 0\n")
  } else if live_n > 0 {
    sb.write_string("    self.live = false\n")
  }
  sb.write_string("    return\n  }\n")
  if !has_default && live_n > 0 {
    sb.write_string("  self.live = true\n")
  } else if live_n == 0 {
    sb.write_string("  ignore(self)\n")
  }
  sb.write_string("  let (sub, field_n) = inp.node(\{required})\n")
  if has_default {
    sb.write_string("  self.field_n = field_n\n")
  }
  for idx, item in live_fields {
    let (_, f, ci) = item
    if has_default && idx >= required {
      sb.write_string("  if \{idx} < field_n {\n")
      emit_kind_populate(sb, "    ", "f_\{f.name}", ci.kind, "sub", "n", 0)
      sb.write_string("  }\n")
    } else {
      emit_kind_populate(sb, "  ", "f_\{f.name}", ci.kind, "sub", "n", 0)
    }
  }
  sb.write_string(
    "  sub.finish_node(field_n, \{live_n})\n}\n\n///|\n#warnings(\"-unused_error_type\")\n",
  )
  sb.write_string(
    "\{pub_fn}fn\{tp} \{dec_name}::validate(self : \{dec_ty}) -> Unit raise \{lib_alias}.IcodeError {\n",
  )
  if live_n == 0 {
    sb.write_string("  ignore(self)\n")
  } else if has_default {
    for idx, item in live_fields {
      let (_, f, ci) = item
      sb.write_string("  if \{idx} < self.field_n {\n")
      emit_kind_validate(sb, "    ", "f_\{f.name}", ci.kind)
      sb.write_string("  }\n")
    }
  } else {
    sb.write_string("  if self.live {\n")
    for item in live_fields {
      let (_, f, ci) = item
      emit_kind_validate(sb, "    ", "f_\{f.name}", ci.kind)
    }
    sb.write_string("  }\n")
  }
  let dec_inline = if fields.length() <= 12 { "#inline\n" } else { "" }
  sb.write_string("}\n\n///|\n")
  sb.write_string(
    "\{dec_inline}\{pub_fn}fn\{tp} \{dec_name}::decode(self : \{dec_ty}) -> \{self_ty} {\n",
  )
  let mut live_idx = 0
  let field_exprs : Array[String] = []
  for i, f in fields {
    let ty_str = render_type(f.ty)
    let expr = match field_kinds[i] {
      None => default_val_expr(f, ty_str)
      Some(kind) => {
        let cur_idx = live_idx
        live_idx += 1
        let dec_e = emit_kind_decode("f_\{f.name}", kind, 0)
        if has_default && cur_idx >= required {
          let def_e = default_val_expr(f, ty_str)
          "if \{cur_idx} < self.field_n { \{dec_e} } else { \{def_e} }"
        } else {
          dec_e
        }
      }
    }
    field_exprs.push(expr)
  }
  match style {
    Unit => {
      sb.write_string("  ignore(self)\n")
      if fields.is_empty() {
        sb.write_string("  \{spec.name}::{  }\n")
      }
    }
    Tuple => {
      let expr_str = field_exprs.join(", ")
      sb.write_string("  \{spec.name}(\{expr_str})\n")
    }
    Record => {
      sb.write_string("  {\n")
      for i, f in fields {
        sb.write_string("    \{f.name}: \{field_exprs[i]},\n")
      }
      sb.write_string("  }\n")
    }
  }
  sb.write_string("}\n\n///|\n")
  let dec_bounds = spec.type_params
    .map(p => "\{p} : \{lib_alias}.Decode")
    .join(", ")
  let impl_tp = if dec_bounds.is_empty() { "" } else { "[\{dec_bounds}]" }
  let new_args = spec.type_params
    .map(_ => "\{lib_alias}.Decode::icode_dec()")
    .join(", ")
  sb.write_string(
    "\{pub_fn}impl\{impl_tp} \{lib_alias}.Decode for \{self_ty} with icode_dec() {\n",
  )
  sb.write_string("  let d = \{dec_name}::new(\{new_args})\n")
  sb.write_string(
    "  \{lib_alias}.AnyDec::new(populate=(inp, n) => d.populate(inp, n), validate=() => d.validate(), decode=() => d.decode())\n}\n\n///|\n",
  )
  sb.write_string(
    "\{pub_fn}fn\{impl_tp} \{spec.name}::icode_decode(raw : Bytes, limit? : Int = \{lib_alias}.DEFAULT_LIMIT) -> \{self_ty} raise \{lib_alias}.IcodeError {\n",
  )
  sb.write_string("  \{lib_alias}.decode_with_limit(raw, limit)\n}\n")
  sb.to_string()
}

///|
fn emit_enum_encode(
  spec : ItemSpec,
  variants : Array[VariantSpec],
  lib_alias : String,
  local_items : Map[String, ItemSpec],
) -> String raise GenError {
  let vis = if spec.is_pub { "pub " } else { "priv " }
  let fld_vis = if spec.is_pub { "priv " } else { "" }
  let pub_fn = if spec.is_pub { "pub " } else { "" }
  let tp = format_type_params(spec.type_params, "")
  let self_ty = format_self_ty(spec.name, spec.type_params)
  let enc_name = "\{spec.name}Enc"
  let enc_ty = format_self_ty(enc_name, spec.type_params)
  let multi = variants.length() > 1
  let all_fields : Array[(FieldSpec, CoderInfo)] = []
  let variant_fields : Array[Array[(FieldSpec, CoderInfo)]] = []
  for v in variants {
    let vf : Array[(FieldSpec, CoderInfo)] = []
    for f in v.fields {
      let ci = map_type(f.ty, lib_alias, spec.type_params, local_items)
      all_fields.push((f, ci))
      vf.push((f, ci))
    }
    variant_fields.push(vf)
  }
  let sb = StringBuilder()
  sb.write_string("///|\n\{vis}struct \{enc_ty} {\n")
  if multi {
    sb.write_string("  \{fld_vis}tag : \{lib_alias}.VarEnc\n")
  }
  for item in all_fields {
    let (f, ci) = item
    emit_kind_fields(sb, "f_\{f.name}", ci.kind, lib_alias, true, fld_vis)
  }
  if !multi && all_fields.is_empty() {
    sb.write_string("  \{fld_vis}_unused : Unit\n")
  }
  sb.write_string("}\n\n///|\n")
  let new_params = spec.type_params
    .map(p => "enc_\{p} : \{lib_alias}.AnyEnc[\{p}]")
    .join(", ")
  sb.write_string(
    "\{pub_fn}fn\{tp} \{enc_name}::new(\{new_params}) -> \{enc_ty} {\n  {\n",
  )
  if multi {
    sb.write_string("    tag: \{lib_alias}.VarEnc::new(),\n")
  }
  for item in all_fields {
    let (f, ci) = item
    emit_kind_init(sb, "f_\{f.name}", ci.kind, lib_alias, true)
  }
  if !multi && all_fields.is_empty() {
    sb.write_string("    _unused: (),\n")
  }
  let inline_attr = if all_fields.length() <= 12 { "#inline\n" } else { "" }
  sb.write_string("  }\n}\n\n///|\n")
  sb.write_string(
    "\{inline_attr}\{pub_fn}fn\{tp} \{enc_name}::reserve(self : \{enc_ty}, n : Int) -> Unit {\n",
  )
  if multi {
    sb.write_string("  self.tag.reserve(n)\n")
  } else if all_fields.is_empty() {
    sb.write_string("  ignore((self, n))\n")
  } else {
    for item in all_fields {
      let (f, ci) = item
      emit_kind_reserve(sb, "  ", "f_\{f.name}", ci.kind, "n")
    }
  }
  sb.write_string("}\n\n///|\n")
  sb.write_string(
    "\{inline_attr}\{pub_fn}fn\{tp} \{enc_name}::encode(self : \{enc_ty}, v : \{self_ty}) -> Unit {\n",
  )
  if variants.is_empty() {
    sb.write_string("  ignore((self, v))\n")
  } else {
    if !multi && all_fields.is_empty() {
      sb.write_string("  ignore(self)\n")
    }
    sb.write_string("  match v {\n")
    for idx, v in variants {
      if v.has_args {
        let pats : Array[String] = []
        for f in v.fields {
          match f.label {
            Some(l) => pats.push("\{l}=\{f.name}")
            None => pats.push(f.name)
          }
        }
        let pat_str = pats.join(", ")
        sb.write_string("    \{v.name}(\{pat_str}) => {\n")
        if multi {
          sb.write_string("      self.tag.push(Int::to_byte(\{idx}))\n")
          for item in variant_fields[idx] {
            let (f, ci) = item
            emit_kind_reserve(sb, "      ", "f_\{f.name}", ci.kind, "1")
          }
        }
        for item in variant_fields[idx] {
          let (f, ci) = item
          emit_kind_encode(sb, "      ", "f_\{f.name}", ci.kind, f.name, 0)
        }
        sb.write_string("    }\n")
      } else {
        sb.write_string("    \{v.name} => ")
        if multi {
          sb.write_string("self.tag.push(Int::to_byte(\{idx}))\n")
        } else {
          sb.write_string("()\n")
        }
      }
    }
    sb.write_string("  }\n")
  }
  sb.write_string("}\n\n///|\n")
  sb.write_string(
    "\{pub_fn}fn\{tp} \{enc_name}::collect(self : \{enc_ty}, out : \{lib_alias}.Out) -> Unit {\n",
  )
  if !multi && all_fields.is_empty() {
    sb.write_string("  ignore((self, out))\n")
  } else {
    if multi {
      sb.write_string("  self.tag.collect(out)\n")
    }
    for item in all_fields {
      let (f, ci) = item
      emit_kind_collect(sb, "  ", "f_\{f.name}", ci.kind, "out")
    }
  }
  sb.write_string("}\n\n///|\n")
  let impl_tp = format_type_params(spec.type_params, "\{lib_alias}.Encode")
  let new_args = spec.type_params
    .map(_ => "\{lib_alias}.Encode::icode_enc()")
    .join(", ")
  sb.write_string(
    "\{pub_fn}impl\{impl_tp} \{lib_alias}.Encode for \{self_ty} with icode_enc() {\n",
  )
  sb.write_string("  let e = \{enc_name}::new(\{new_args})\n")
  sb.write_string(
    "  \{lib_alias}.AnyEnc::new(reserve=n => e.reserve(n), encode=v => e.encode(v), collect=o => e.collect(o))\n}\n\n///|\n",
  )
  sb.write_string(
    "\{pub_fn}fn\{impl_tp} \{spec.name}::icode_encode(self : \{self_ty}) -> Bytes {\n",
  )
  sb.write_string("  \{lib_alias}.encode(self)\n}\n")
  sb.to_string()
}

///|
fn emit_enum_decode(
  spec : ItemSpec,
  variants : Array[VariantSpec],
  lib_alias : String,
  local_items : Map[String, ItemSpec],
) -> String raise GenError {
  let vis = if spec.is_pub { "pub " } else { "priv " }
  let fld_vis = if spec.is_pub { "priv " } else { "" }
  let pub_fn = if spec.is_pub { "pub " } else { "" }
  let tp = format_type_params(spec.type_params, "")
  let self_ty = format_self_ty(spec.name, spec.type_params)
  let dec_name = "\{spec.name}Dec"
  let dec_ty = format_self_ty(dec_name, spec.type_params)
  let multi = variants.length() > 1
  let all_fields : Array[(FieldSpec, CoderInfo)] = []
  let variant_fields : Array[Array[(FieldSpec, CoderInfo)]] = []
  for v in variants {
    let vf : Array[(FieldSpec, CoderInfo)] = []
    for f in v.fields {
      let ci = map_type(f.ty, lib_alias, spec.type_params, local_items)
      all_fields.push((f, ci))
      vf.push((f, ci))
    }
    variant_fields.push(vf)
  }
  let is_unit_enum = multi && all_fields.is_empty()
  let hist = !is_unit_enum
  let sb = StringBuilder()
  sb.write_string("///|\n\{vis}struct \{dec_ty} {\n")
  if multi {
    sb.write_string("  \{fld_vis}tag : \{lib_alias}.VarDec\n")
  }
  for item in all_fields {
    let (f, ci) = item
    emit_kind_fields(sb, "f_\{f.name}", ci.kind, lib_alias, false, fld_vis)
  }
  if !multi && all_fields.is_empty() {
    sb.write_string("  \{fld_vis}_unused : Unit\n")
  }
  sb.write_string("}\n\n///|\n")
  let new_params = spec.type_params
    .map(p => "dec_\{p} : \{lib_alias}.AnyDec[\{p}]")
    .join(", ")
  sb.write_string(
    "\{pub_fn}fn\{tp} \{dec_name}::new(\{new_params}) -> \{dec_ty} {\n  {\n",
  )
  if multi {
    sb.write_string("    tag: \{lib_alias}.VarDec::new(),\n")
  }
  for item in all_fields {
    let (f, ci) = item
    emit_kind_init(sb, "f_\{f.name}", ci.kind, lib_alias, false)
  }
  if !multi && all_fields.is_empty() {
    sb.write_string("    _unused: (),\n")
  }
  sb.write_string("  }\n}\n\n///|\n#warnings(\"-unused_error_type\")\n")
  sb.write_string(
    "\{pub_fn}fn\{tp} \{dec_name}::populate(self : \{dec_ty}, inp : \{lib_alias}.In, n : Int) -> Unit raise \{lib_alias}.IcodeError {\n",
  )
  if variants.is_empty() {
    sb.write_string(
      "  ignore((self, inp))\n  if n != 0 {\n    raise \{lib_alias}.IcodeError::Variant\n  }\n",
    )
  } else if multi {
    sb.write_string(
      "  self.tag.populate(inp, n, \{variants.length()}, \{hist})\n",
    )
    for idx, vf in variant_fields {
      if !vf.is_empty() {
        sb.write_string("  let c_\{idx} = self.tag.count(\{idx})\n")
        for item in vf {
          let (f, ci) = item
          emit_kind_populate(
            sb,
            "  ",
            "f_\{f.name}",
            ci.kind,
            "inp",
            "c_\{idx}",
            0,
          )
        }
      }
    }
  } else if all_fields.is_empty() {
    sb.write_string("  ignore((self, inp, n))\n")
  } else {
    for item in all_fields {
      let (f, ci) = item
      emit_kind_populate(sb, "  ", "f_\{f.name}", ci.kind, "inp", "n", 0)
    }
  }
  sb.write_string("}\n\n///|\n#warnings(\"-unused_error_type\")\n")
  sb.write_string(
    "\{pub_fn}fn\{tp} \{dec_name}::validate(self : \{dec_ty}) -> Unit raise \{lib_alias}.IcodeError {\n",
  )
  if all_fields.is_empty() {
    sb.write_string("  ignore(self)\n")
  } else {
    for item in all_fields {
      let (f, ci) = item
      emit_kind_validate(sb, "  ", "f_\{f.name}", ci.kind)
    }
  }
  let edec_inline = if all_fields.length() <= 12 { "#inline\n" } else { "" }
  sb.write_string("}\n\n///|\n")
  sb.write_string(
    "\{edec_inline}\{pub_fn}fn\{tp} \{dec_name}::decode(self : \{dec_ty}) -> \{self_ty} {\n",
  )
  let build_variant = (v : VariantSpec, vf : Array[(FieldSpec, CoderInfo)]) => {
    if v.has_args {
      let args : Array[String] = []
      for item in vf {
        let (f, ci) = item
        let e = emit_kind_decode("f_\{f.name}", ci.kind, 0)
        match f.label {
          Some(l) => args.push("\{l}=\{e}")
          None => args.push(e)
        }
      }
      let arg_str = args.join(", ")
      "\{v.name}(\{arg_str})"
    } else {
      v.name
    }
  }
  if variants.is_empty() {
    sb.write_string(
      "  ignore(self)\n  abort(\"unreachable uninhabited enum\")\n",
    )
  } else if variants.length() == 1 {
    if all_fields.is_empty() {
      sb.write_string("  ignore(self)\n")
    }
    sb.write_string("  " + build_variant(variants[0], variant_fields[0]) + "\n")
  } else {
    sb.write_string("  match self.tag.pop_tag() {\n")
    for idx, v in variants {
      let rhs = build_variant(v, variant_fields[idx])
      if idx == variants.length() - 1 {
        sb.write_string("    _ => \{rhs}\n")
      } else {
        sb.write_string("    \{idx} => \{rhs}\n")
      }
    }
    sb.write_string("  }\n")
  }
  sb.write_string("}\n\n///|\n")
  let impl_tp = format_type_params(spec.type_params, "\{lib_alias}.Decode")
  let new_args = spec.type_params
    .map(_ => "\{lib_alias}.Decode::icode_dec()")
    .join(", ")
  sb.write_string(
    "\{pub_fn}impl\{impl_tp} \{lib_alias}.Decode for \{self_ty} with icode_dec() {\n",
  )
  sb.write_string("  let d = \{dec_name}::new(\{new_args})\n")
  sb.write_string(
    "  \{lib_alias}.AnyDec::new(populate=(inp, n) => d.populate(inp, n), validate=() => d.validate(), decode=() => d.decode())\n}\n\n///|\n",
  )
  sb.write_string(
    "\{pub_fn}fn\{impl_tp} \{spec.name}::icode_decode(raw : Bytes, limit? : Int = \{lib_alias}.DEFAULT_LIMIT) -> \{self_ty} raise \{lib_alias}.IcodeError {\n",
  )
  sb.write_string("  \{lib_alias}.decode_with_limit(raw, limit)\n}\n")
  sb.to_string()
}

///|
/// Header comment prepended to all generated `.icode.mbt` files.
pub const GENERATED_HEADER : String = "// Generated by icode-gen. DO NOT EDIT.\n"

///|
/// Generates MoonBit encode/decode source code from pre-parsed `ItemSpec` items.
/// Returns `None` when `items` is empty.
pub fn generate_items(
  items : Array[ItemSpec],
  icode_alias~ : String = "@icode",
) -> String? raise GenError {
  if items.is_empty() {
    return None
  }
  let local_items : Map[String, ItemSpec] = Map([], capacity=items.length())
  for item in items {
    local_items.set(item.name, item)
  }
  let array_elems = collect_array_elems(items)
  let sb = StringBuilder()
  sb.write_string(GENERATED_HEADER)
  sb.write_string("\n")
  let mut emitted = false
  for item in items {
    if !item.gen_encode && !item.gen_decode {
      continue
    }
    if emitted {
      sb.write_string("\n")
    }
    emitted = true
    match item.body {
      Struct(style, fields) => {
        if item.gen_encode {
          sb.write_string(
            emit_struct_encode(
              item, style, fields, icode_alias, local_items, array_elems,
            ),
          )
        }
        if item.gen_encode && item.gen_decode {
          sb.write_string("\n")
        }
        if item.gen_decode {
          sb.write_string(
            emit_struct_decode(item, style, fields, icode_alias, local_items),
          )
        }
      }
      Enum(variants) => {
        if item.gen_encode {
          sb.write_string(
            emit_enum_encode(item, variants, icode_alias, local_items),
          )
        }
        if item.gen_encode && item.gen_decode {
          sb.write_string("\n")
        }
        if item.gen_decode {
          sb.write_string(
            emit_enum_decode(item, variants, icode_alias, local_items),
          )
        }
      }
    }
  }
  if !emitted {
    return None
  }
  Some(sb.to_string())
}

///|
/// Generates MoonBit encode/decode source code for `#icode.*`-annotated items in `source`.
/// Returns `None` when `source` contains no `#icode.*` annotations.
pub fn generate(
  source : String,
  icode_alias~ : String = "@icode",
) -> String? raise GenError {
  generate_items(parse_source(source), icode_alias~)
}
