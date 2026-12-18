///|
/// Errors raised while parsing `#icode.*` definitions or generating code.
#derive(Eq, Debug)
pub suberror GenError {
  ParseFailed(String)
  InvalidAttr(String)
  UnsupportedType(String)
}

///|
pub impl Show for GenError with fn output(self, logger) {
  let msg = match self {
    ParseFailed(s) => "parse failed: " + s
    InvalidAttr(s) => "invalid #icode.* attribute: " + s
    UnsupportedType(s) => "unsupported type: " + s
  }
  logger.write_string(msg)
}

///|
#derive(Eq)
pub(all) enum DefaultMode {
  None
  Std
  Expr(String)
}

///|
pub(all) struct FieldSpec {
  name : String
  label : String?
  ty : @syntax.Type
  skip : Bool
  default : DefaultMode
  doc : Array[String]
}

///|
pub(all) enum StructStyle {
  Record
  Tuple
  Unit
}

///|
pub(all) struct VariantSpec {
  name : String
  has_args : Bool
  fields : Array[FieldSpec]
  doc : Array[String]
}

///|
pub(all) enum ItemBody {
  Struct(StructStyle, Array[FieldSpec])
  Enum(Array[VariantSpec])
}

///|
pub(all) struct ItemSpec {
  name : String
  is_pub : Bool
  is_error : Bool
  type_params : Array[String]
  gen_encode : Bool
  gen_decode : Bool
  body : ItemBody
  doc : Array[String]
}
