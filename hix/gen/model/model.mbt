///|
/// Errors raised by `hix/gen` while scanning packages, validating schemas, or emitting output.
#derive(Eq, Debug)
pub(all) suberror HixGenError {
  InvalidCli(String)
  ScanFailed(String)
  UnsupportedSignature(String)
  DuplicateUri(String)
}

///|
pub impl Show for HixGenError with fn output(self, logger) {
  let msg = match self {
    InvalidCli(s) => "invalid CLI arguments: " + s
    ScanFailed(s) => "scan failed: " + s
    UnsupportedSignature(s) => "unsupported signature: " + s
    DuplicateUri(s) => "duplicate URI: " + s
  }
  logger.write_string(msg)
}

///|
/// Validated basic wire types supported in `mod/` RPC signatures.
#derive(Eq, Debug)
pub(all) enum WireType {
  Unit
  Bool
  Byte
  Char
  Int16
  UInt16
  Int32
  UInt32
  Int64
  UInt64
  Float
  Double
  String
  Bytes
  Array(WireType)
  FixedArray(WireType)
  Option(WireType)
  Map(WireType, WireType)
  Tuple(Array[WireType])
}

///|
/// Resolved extractor type inside `@core.Ext[T]`.
#derive(Eq, Debug)
pub(all) struct ExtType {
  pkg_path : String
  pkg_alias : String
  type_name : String
  is_captcha : Bool
  is_cookie : Bool
}

///|
/// Classification of a handler parameter.
pub(all) enum ParamRole {
  Wire(WireType, @syntax.Type)
  Ext(ExtType)
  Ctx
  SetCookie
  SetHeader
  StreamTx(WireType, @syntax.Type)
}

///|
/// Parsed parameter metadata.
pub(all) struct ParamSpec {
  name : String
  is_labelled : Bool
  role : ParamRole
}

///|
/// Unit-only `pub suberror` enum declared inside a module.
#derive(Eq, Debug)
pub(all) struct ErrEnumSpec {
  name : String
  variants : Array[(String, Array[String])]
  doc : Array[String]
}

///|
/// Error reporting style of an RPC function.
pub(all) enum ErrSpec {
  NoErr
  StatusOnly
  BizRaise(WireType, @syntax.Type)
  BizResult(WireType, @syntax.Type)
  UnitEnumRaise(ErrEnumSpec)
  UnitEnumResult(ErrEnumSpec)
}

///|
/// Validated RPC function specification.
pub(all) struct FnSpec {
  name : String
  uri : String
  is_async : Bool
  doc : Array[String]
  params : Array[ParamSpec]
  wire_args : Array[(String, WireType, @syntax.Type)]
  ok_ty : (WireType, @syntax.Type)?
  err : ErrSpec
  writes_head : Bool
  is_stream : Bool
  needs_captcha : Bool
}

///|
/// Raw source file inside a scanned module package.
pub(all) struct RawFileSpec {
  path : String
  source : String
}

///|
/// Raw scanned module package before schema validation.
pub(all) struct RawModSpec {
  rel_path : String
  slug : String
  pkg_path : String
  pkg_alias : String
  imports : Map[String, String]
  files : Array[RawFileSpec]
}

///|
/// Validated module package specification.
pub(all) struct ModSpec {
  rel_path : String
  slug : String
  pkg_path : String
  pkg_alias : String
  doc : Array[String]
  funcs : Array[FnSpec]
  used_suberrors : Array[ErrEnumSpec]
  ext_imports : Map[String, String]
}

///|
/// Complete validated API plan ready for code generation.
pub(all) struct ApiPlan {
  mods : Array[ModSpec]
  any_captcha : Bool
  any_cookie : Bool
}

///|
/// Join a directory path and child name with `/`.
pub fn join_path(dir : String, name : String) -> String {
  if dir.is_empty() || dir == "." {
    name
  } else if dir.has_suffix("/") {
    dir + name
  } else {
    dir + "/" + name
  }
}

///|
/// Convert a `snake_case`, `kebab-case`, or slash-separated path into PascalCase.
pub fn to_pascal_case(name : String) -> String {
  let sb = StringBuilder()
  let mut cap_next = true
  for ch in name {
    if ch == '_' || ch == '-' || ch == '/' {
      cap_next = true
    } else if cap_next {
      if ch >= 'a' && ch <= 'z' {
        sb.write_char((ch.to_int() - 32).unsafe_to_char())
      } else {
        sb.write_char(ch)
      }
      cap_next = false
    } else {
      sb.write_char(ch)
    }
  }
  sb.to_string()
}

///|
/// Convert `snake_case` to `camelCase`.
pub fn to_camel_case(name : String) -> String {
  let pascal = to_pascal_case(name)
  if pascal.is_empty() {
    return pascal
  }
  let mut first = true
  let sb = StringBuilder()
  for ch in pascal {
    if first {
      if ch >= 'A' && ch <= 'Z' {
        sb.write_char((ch.to_int() + 32).unsafe_to_char())
      } else {
        sb.write_char(ch)
      }
      first = false
    } else {
      sb.write_char(ch)
    }
  }
  sb.to_string()
}

///|
/// Convert an identifier to `SCREAMING_SNAKE_CASE`.
pub fn to_screaming_snake(name : String) -> String {
  let sb = StringBuilder()
  let mut prev_lower_or_digit = false
  for ch in name {
    if ch == '-' || ch == '_' || ch == '.' || ch == '/' {
      if !sb.is_empty() {
        sb.write_char('_')
      }
      prev_lower_or_digit = false
    } else if ch >= 'A' && ch <= 'Z' {
      if prev_lower_or_digit {
        sb.write_char('_')
      }
      sb.write_char(ch)
      prev_lower_or_digit = false
    } else if ch >= 'a' && ch <= 'z' {
      sb.write_char((ch.to_int() - 32).unsafe_to_char())
      prev_lower_or_digit = true
    } else {
      sb.write_char(ch)
      prev_lower_or_digit = true
    }
  }
  sb.to_string()
}

///|
/// Convert a relative module path (e.g. `"user/auth"`) into a flat MoonBit identifier slug (`"user_auth"`).
pub fn slug_from_rel_path(rel_path : String) -> String {
  let sb = StringBuilder()
  for ch in rel_path {
    if ch == '/' || ch == '-' || ch == '.' {
      sb.write_char('_')
    } else {
      sb.write_char(ch)
    }
  }
  sb.to_string()
}
