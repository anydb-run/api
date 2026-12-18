///|
priv enum IcodeAttr {
  Unmatched
  Legacy(String)
  Dot(String, String?)
}

///|
fn parse_icode_attr(attr : @attribute.Attribute) -> IcodeAttr {
  let raw = attr.raw.trim().to_owned()
  if raw == "#icode" || raw.has_prefix("#icode(") {
    return Legacy(raw)
  }
  if !raw.has_prefix("#icode.") {
    return Unmatched
  }
  let rest = raw[7:].to_owned()
  match rest.find("(") {
    Some(open_idx) => {
      let name = rest[:open_idx].trim().to_owned()
      if rest.has_suffix(")") && open_idx < rest.length() - 1 {
        let arg = rest[open_idx + 1:rest.length() - 1].trim().to_owned()
        Dot(name, Some(arg))
      } else {
        Dot(name, Some(""))
      }
    }
    None => Dot(rest.trim().to_owned(), None)
  }
}

///|
priv struct ContainerFlags {
  mut has_icode : Bool
  mut encode : Bool
  mut decode : Bool
  mut explicit_dir : Bool
  mut container_default : Bool
}

///|
fn parse_container_attrs(
  attrs : @list.List[@attribute.Attribute],
  tycon : String,
) -> ContainerFlags raise GenError {
  let flags : ContainerFlags = {
    has_icode: false,
    encode: false,
    decode: false,
    explicit_dir: false,
    container_default: false,
  }
  for attr in attrs {
    match parse_icode_attr(attr) {
      Unmatched => ()
      Legacy(raw) =>
        raise InvalidAttr(
          "legacy `\{raw}` is not supported on `\{tycon}`; use `#icode._`, `#icode.encode`, `#icode.decode`, or `#icode.default`",
        )
      Dot("_", None) => flags.has_icode = true
      Dot("encode", None) => {
        flags.has_icode = true
        flags.encode = true
        flags.explicit_dir = true
      }
      Dot("decode", None) => {
        flags.has_icode = true
        flags.decode = true
        flags.explicit_dir = true
      }
      Dot("default", None) => {
        flags.has_icode = true
        flags.container_default = true
      }
      Dot(_) =>
        raise InvalidAttr(
          "unsupported container attribute `\{attr.raw}` on `\{tycon}`",
        )
    }
  }
  if flags.has_icode && !flags.explicit_dir {
    flags.encode = true
    flags.decode = true
  }
  flags
}

///|
fn parse_field_attrs(
  attrs : @list.List[@attribute.Attribute],
  owner : String,
  field_name : String,
) -> (Bool, DefaultMode) raise GenError {
  let mut skip = false
  let mut def = DefaultMode::None
  for attr in attrs {
    match parse_icode_attr(attr) {
      Unmatched => ()
      Legacy(raw) =>
        raise InvalidAttr(
          "legacy `\{raw}` is not supported on field `\{owner}.\{field_name}`; use `#icode.default`, `#icode.default(expr)`, or `#icode.skip`",
        )
      Dot("skip", None) => skip = true
      Dot("default", None) => def = Std
      Dot("default", Some(expr)) =>
        if expr.is_empty() {
          raise InvalidAttr(
            "empty `#icode.default(...)` expression on `\{owner}.\{field_name}`",
          )
        } else {
          def = Expr(expr)
        }
      Dot(_) =>
        raise InvalidAttr(
          "unsupported field attribute `\{attr.raw}` on `\{owner}.\{field_name}`",
        )
    }
  }
  (skip, def)
}

///|
fn doc_lines(doc : @syntax.DocString) -> Array[String] {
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
fn parse_variants(
  tycon : String,
  constrs : @list.List[@syntax.ConstrDecl],
) -> Array[VariantSpec] raise GenError {
  let variants : Array[VariantSpec] = []
  for c in constrs {
    let fields : Array[FieldSpec] = []
    let has_args = match c.args {
      None => false
      Some(params) => {
        let mut idx = 0
        for p in params {
          let lbl = match p.label {
            Some(l) => Some(l.name)
            None => None
          }
          fields.push({
            name: "v\{variants.length()}_\{idx}",
            label: lbl,
            ty: p.ty,
            skip: false,
            default: None,
            doc: [],
          })
          idx += 1
        }
        true
      }
    }
    variants.push({
      name: c.name.name,
      has_args,
      fields,
      doc: doc_lines(c.doc),
    })
  }
  if variants.length() > 256 {
    raise UnsupportedType("`\{tycon}` has more than 256 enum variants")
  }
  variants
}

///|
fn parse_source_impl(
  source : String,
  annotated_only : Bool,
) -> Array[ItemSpec] raise GenError {
  let (impls, reports) = @parser.parse_string(source)
  if !reports.is_empty() {
    raise ParseFailed(reports[0].msg)
  }
  let items : Array[ItemSpec] = []
  for top in impls {
    match top {
      TopTypeDef(td) => {
        let flags = parse_container_attrs(td.attrs, td.tycon)
        if annotated_only && !flags.has_icode {
          continue
        }
        let is_pub = match td.type_vis {
          Pub(_) => true
          _ => false
        }
        let type_params : Array[String] = []
        let mut unnamed_tp = false
        for binder in td.params {
          match binder.name {
            Some(n) => type_params.push(n)
            None => unnamed_tp = true
          }
        }
        if unnamed_tp {
          if annotated_only {
            raise UnsupportedType("unnamed type parameter on `\{td.tycon}`")
          }
          continue
        }
        let mut is_error = false
        let mut skip_non_data = false
        let body : ItemBody = match td.components {
          Record(fields~, constr_decl=_) => {
            let specs : Array[FieldSpec] = []
            for f in fields {
              let (skip, raw_def) = parse_field_attrs(
                f.attrs,
                td.tycon,
                f.name.label,
              )
              let def = if !skip && raw_def == None && flags.container_default {
                Std
              } else {
                raw_def
              }
              specs.push({
                name: f.name.label,
                label: Some(f.name.label),
                ty: f.ty,
                skip,
                default: def,
                doc: doc_lines(f.doc),
              })
            }
            let mut seen_default = false
            for spec in specs {
              if spec.skip {
                continue
              }
              if spec.default == None {
                if seen_default {
                  raise InvalidAttr(
                    "fields after `#icode.default` in `\{td.tycon}` must also be marked `default` or `skip`",
                  )
                }
              } else {
                seen_default = true
              }
            }
            let style = if specs.is_empty() { Unit } else { Record }
            Struct(style, specs)
          }
          TupleStruct(tys) => {
            if flags.container_default {
              raise InvalidAttr(
                "`#icode.default` on container is only supported for record structs",
              )
            }
            let specs : Array[FieldSpec] = []
            let mut idx = 0
            for ty in tys {
              specs.push({
                name: "f\{idx}",
                label: None,
                ty,
                skip: false,
                default: None,
                doc: [],
              })
              idx += 1
            }
            let style = if specs.is_empty() { Unit } else { Tuple }
            Struct(style, specs)
          }
          Variant(constrs) => {
            if flags.container_default {
              raise InvalidAttr(
                "`#icode.default` on container is only supported for structs",
              )
            }
            Enum(parse_variants(td.tycon, constrs))
          }
          Error(EnumPayload(constrs)) => {
            if flags.container_default {
              raise InvalidAttr(
                "`#icode.default` on container is only supported for structs",
              )
            }
            is_error = true
            Enum(parse_variants(td.tycon, constrs))
          }
          Error(NoPayload) => {
            if flags.container_default {
              raise InvalidAttr(
                "`#icode.default` on container is only supported for structs",
              )
            }
            is_error = true
            Enum([
              {
                name: td.tycon,
                has_args: false,
                fields: [],
                doc: doc_lines(td.doc),
              },
            ])
          }
          _ =>
            if annotated_only {
              raise UnsupportedType("`\{td.tycon}` is not a struct or enum")
            } else {
              skip_non_data = true
              Struct(Unit, [])
            }
        }
        if skip_non_data {
          continue
        }
        items.push({
          name: td.tycon,
          is_pub,
          is_error,
          type_params,
          gen_encode: flags.encode,
          gen_decode: flags.decode,
          body,
          doc: doc_lines(td.doc),
        })
      }
      _ => ()
    }
  }
  items
}

///|
/// Parses MoonBit source text and returns all `#icode.*`-annotated struct/enum/suberror definitions.
pub fn parse_source(source : String) -> Array[ItemSpec] raise GenError {
  parse_source_impl(source, true)
}

///|
/// Parses MoonBit source text and returns all struct/enum/suberror definitions (even without `#icode.*`).
pub fn parse_all_types(source : String) -> Array[ItemSpec] raise GenError {
  parse_source_impl(source, false)
}
