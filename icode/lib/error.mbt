///|
/// Errors raised while decoding or validating an icode frame.
#derive(Eq, Debug)
pub(all) suberror IcodeError {
  Eof
  Trailing
  Packing
  Utf8
  Variant
  BitPattern
  Len
  Meta
  DuplicateKey
}

///|
pub impl Show for IcodeError with fn output(self, logger) {
  let msg = match self {
    Eof => "unexpected end of input"
    Trailing => "trailing bytes after value"
    Packing => "invalid packing header"
    Utf8 => "invalid utf-8"
    Variant => "invalid enum variant"
    BitPattern => "invalid bit pattern"
    Len => "length overflow"
    Meta => "invalid struct metadata"
    DuplicateKey => "duplicate map key or set element"
  }
  logger.write_string(msg)
}

///|
/// Default maximum flattened element count or string byte count per length column.
pub const DEFAULT_LIMIT : Int32 = 16777216

///|
/// Upper bound on `max_len` matching 32-bit `isize::MAX / 16` in Rust `icode`.
const MAX_LEN : Int32 = 134217727
