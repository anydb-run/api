///|
/// Parameter and result value representations + `ToParam` / `FromSql` traits.

///|
/// Typed PostgreSQL query parameter value sent in extended queries.
#derive(Eq, Debug)
pub(all) enum Param {
  Null
  Bool(Bool)
  Int2(Int16)
  Int4(Int32)
  Int8(Int64)
  Float4(Float)
  Float8(Double)
  Text(String)
  Bytes(Bytes)
  Json(String)
  Uuid(String)
  Timestamp(String)
  Array(Array[Param])
}

///|
/// Trait for MoonBit types that can be bound as PostgreSQL query parameters.
pub(open) trait ToParam {
  fn to_param(Self) -> Param
}

///|
pub impl ToParam for Param with fn to_param(self) {
  self
}

///|
pub impl ToParam for Bool with fn to_param(self) {
  Bool(self)
}

///|
pub impl ToParam for Int16 with fn to_param(self) {
  Int2(self)
}

///|
pub impl ToParam for Int32 with fn to_param(self) {
  Int4(self)
}

///|
pub impl ToParam for Int64 with fn to_param(self) {
  Int8(self)
}

///|
pub impl ToParam for Float with fn to_param(self) {
  Float4(self)
}

///|
pub impl ToParam for Double with fn to_param(self) {
  Float8(self)
}

///|
pub impl ToParam for String with fn to_param(self) {
  Text(self)
}

///|
pub impl ToParam for Bytes with fn to_param(self) {
  Bytes(self)
}

///|
pub impl ToParam for @json.Json with fn to_param(self) {
  Json(self.stringify())
}

///|
pub impl[T : ToParam] ToParam for T? with fn to_param(self) {
  match self {
    Some(v) => v.to_param()
    None => Null
  }
}

///|
pub impl[T : ToParam] ToParam for Array[T] with fn to_param(self) {
  Array(self.map(item => item.to_param()))
}

///|
fn write_array_elem_into(sb : StringBuilder, param : Param) -> Unit {
  match param {
    Null => sb.write_string("NULL")
    Bool(b) => sb.write_char(if b { 't' } else { 'f' })
    Int2(v) => sb.write_string(v.to_string())
    Int4(v) => sb.write_string(v.to_string())
    Int8(v) => sb.write_string(v.to_string())
    Float4(v) => sb.write_string(v.to_string())
    Float8(v) => sb.write_string(v.to_string())
    Text(s) | Json(s) | Uuid(s) | Timestamp(s) => {
      sb.write_char('"')
      for ch in s {
        if ch == '"' || ch == '\\' {
          sb.write_char('\\')
        }
        sb.write_char(ch)
      }
      sb.write_char('"')
    }
    Bytes(b) => {
      sb.write_string("\"\\\\x")
      sb.write_string(@crypto.hex_encode(b))
      sb.write_char('"')
    }
    Array(items) => write_array_literal_into(sb, items)
  }
}

///|
fn write_array_literal_into(
  sb : StringBuilder,
  items : ArrayView[Param],
) -> Unit {
  sb.write_char('{')
  for i, item in items {
    if i > 0 {
      sb.write_char(',')
    }
    write_array_elem_into(sb, item)
  }
  sb.write_char('}')
}

///|
fn encode_pg_array_literal(items : ArrayView[Param]) -> String {
  let sb = StringBuilder(capacity=items.length() * 8 + 2)
  write_array_literal_into(sb, items)
  sb.to_string()
}

///|
/// Parameter type OID sent in `Parse`. Scalar `Text` and `Null` use `0`
/// (unspecified) so the server infers the type from context.
pub fn Param::oid(self : Param) -> Int32 {
  match self {
    Null | Text(_) => 0
    Bool(_) => OID_BOOL
    Int2(_) => OID_INT2
    Int4(_) => OID_INT4
    Int8(_) => OID_INT8
    Float4(_) => OID_FLOAT4
    Float8(_) => OID_FLOAT8
    Bytes(_) => OID_BYTEA
    Json(_) => OID_JSONB
    Uuid(_) => OID_UUID
    Timestamp(_) => OID_TIMESTAMPTZ
    Array(items) => {
      for item in items {
        match item {
          Null => continue
          Bool(_) => return OID_BOOL_ARRAY
          Int2(_) => return OID_INT2_ARRAY
          Int4(_) => return OID_INT4_ARRAY
          Int8(_) => return OID_INT8_ARRAY
          Float4(_) => return OID_FLOAT4_ARRAY
          Float8(_) => return OID_FLOAT8_ARRAY
          Bytes(_) => return OID_BYTEA_ARRAY
          Json(_) => return OID_JSONB_ARRAY
          Uuid(_) => return OID_UUID_ARRAY
          Timestamp(_) => return OID_TIMESTAMPTZ_ARRAY
          Array(_) as nested => {
            let oid = nested.oid()
            if oid != 0 {
              return oid
            }
          }
          _ => return OID_TEXT_ARRAY
        }
      }
      0
    }
  }
}

///|
fn write_len_prefixed(out : @buf.ByteBuf, write_body : () -> Unit) -> Unit {
  let len_off = out.length()
  out.write_uint32_be(0U)
  let start = out.length()
  write_body()
  out.patch_uint32_be(len_off, (out.length() - start).reinterpret_as_uint())
}

///|
/// Encode parameter directly into `out` with 4-byte length prefix
/// (`-1` for `NULL`, raw binary for `Bytes`, text for all other variants).
fn write_param_into(out : @buf.ByteBuf, param : Param) -> Unit {
  match param {
    Null => out.write_uint32_be(0xFFFF_FFFFU)
    Bool(b) => {
      out.write_uint32_be(1U)
      out.write_byte(if b { b't' } else { b'f' })
    }
    Int2(v) =>
      write_len_prefixed(out, () => out.write_ascii_int64(v.to_int64()))
    Int4(v) =>
      write_len_prefixed(out, () => out.write_ascii_int64(v.to_int64()))
    Int8(v) => write_len_prefixed(out, () => out.write_ascii_int64(v))
    Float4(v) =>
      write_len_prefixed(out, () => out.write_string_utf8(v.to_string()))
    Float8(v) =>
      write_len_prefixed(out, () => out.write_string_utf8(v.to_string()))
    Text(s) | Json(s) | Uuid(s) | Timestamp(s) =>
      write_len_prefixed(out, () => out.write_string_utf8(s))
    Bytes(b) => {
      out.write_uint32_be(b.length().reinterpret_as_uint())
      out.write_bytesview(b)
    }
    Array(items) => {
      let lit = encode_pg_array_literal(items)
      write_len_prefixed(out, () => out.write_string_utf8(lit))
    }
  }
}

///|
/// Encode parameter in PostgreSQL text format (returns `None` for SQL `NULL`).
pub fn Param::encode_text(self : Param) -> Bytes? {
  match self {
    Null => None
    Bool(b) => Some(if b { b"t" } else { b"f" })
    Int2(v) => Some(@utf8.encode(v.to_string()))
    Int4(v) => Some(@utf8.encode(v.to_string()))
    Int8(v) => Some(@utf8.encode(v.to_string()))
    Float4(v) => Some(@utf8.encode(v.to_string()))
    Float8(v) => Some(@utf8.encode(v.to_string()))
    Text(s) | Json(s) | Uuid(s) | Timestamp(s) => Some(@utf8.encode(s))
    Bytes(b) => Some(@utf8.encode("\\x" + @crypto.hex_encode(b)))
    Array(items) => Some(@utf8.encode(encode_pg_array_literal(items)))
  }
}

///|
/// Decoded PostgreSQL column value returned in query result rows.
#derive(Eq, Debug)
pub(all) enum Value {
  Null
  Bool(Bool)
  Int(Int64)
  Double(Double)
  Text(String)
  Bytes(Bytes)
  Json(@json.Json)
  Uuid(String)
  Timestamp(String)
  Array(Array[Value])
}

///|
/// Return `true` if the value is SQL `NULL`.
pub fn Value::is_null(self : Value) -> Bool {
  self is Null
}

///|
/// Coerce the value to `Bool` if possible (`Bool`, `Int`, or `'t'/'f'/'true'/'false'/'1'/'0'`).
pub fn Value::as_bool(self : Value) -> Bool? {
  match self {
    Bool(b) => Some(b)
    Int(i) => Some(i != 0L)
    Text(s) =>
      match s {
        "t" | "true" | "1" => Some(true)
        "f" | "false" | "0" => Some(false)
        _ => None
      }
    _ => None
  }
}

///|
/// Coerce the value to `Int64` if possible (`Int`, `Double`, or integer text).
pub fn Value::as_int(self : Value) -> Int64? {
  match self {
    Int(i) => Some(i)
    Double(f) => Some(f.to_int64())
    Text(s) => Some(@string.parse_int64(s)) catch { _ => None }
    _ => None
  }
}

///|
/// Coerce the value to `Double` if possible (`Double`, `Int`, or numeric text).
pub fn Value::as_double(self : Value) -> Double? {
  match self {
    Double(f) => Some(f)
    Int(i) => Some(i.to_double())
    Text(s) => Some(@string.parse_double(s)) catch { _ => None }
    _ => None
  }
}

///|
/// Coerce the value to `String` if possible (`Text`, `Uuid`, `Timestamp`, `Json`, scalars, or UTF-8 `Bytes`).
pub fn Value::as_text(self : Value) -> String? {
  match self {
    Text(s) | Uuid(s) | Timestamp(s) => Some(s)
    Json(j) => Some(j.stringify())
    Int(i) => Some(i.to_string())
    Double(f) => Some(f.to_string())
    Bool(b) => Some(b.to_string())
    Bytes(b) => Some(@utf8.decode_lossy(b))
    _ => None
  }
}

///|
/// Coerce the value to `Bytes` (`Bytes` or UTF-8 encoded `Text`).
pub fn Value::as_bytes(self : Value) -> Bytes? {
  match self {
    Bytes(b) => Some(b)
    Text(s) => Some(@utf8.encode(s))
    _ => None
  }
}

///|
/// Coerce the value to `@json.Json` (`Json` or parsed `Text`).
pub fn Value::as_json(self : Value) -> @json.Json? {
  match self {
    Json(j) => Some(j)
    Text(s) => Some(@json.parse(s)) catch { _ => None }
    _ => None
  }
}

///|
/// Trait for MoonBit types that can be decoded from a PostgreSQL `Value`.
pub(open) trait FromSql {
  fn from_value(Value) -> Self raise DecodeError
}

///|
pub impl FromSql for Value with fn from_value(v) {
  v
}

///|
pub impl FromSql for Bool with fn from_value(v) {
  match v.as_bool() {
    Some(b) => b
    None => raise DecodeError("expected Bool")
  }
}

///|
fn strict_value_int(v : Value) -> Int64? {
  match v {
    Int(i) => Some(i)
    Text(s) => Some(@string.parse_int64(s)) catch { _ => None }
    _ => None
  }
}

///|
pub impl FromSql for Int16 with fn from_value(v) {
  match strict_value_int(v) {
    Some(i) =>
      if i < -32768L || i > 32767L {
        raise DecodeError("Int16 overflow: \{i}")
      } else {
        Int16::from_int64(i)
      }
    None => raise DecodeError("expected Int16")
  }
}

///|
pub impl FromSql for Int32 with fn from_value(v) {
  match strict_value_int(v) {
    Some(i) =>
      if i < -2147483648L || i > 2147483647L {
        raise DecodeError("Int32 overflow: \{i}")
      } else {
        i.to_int()
      }
    None => raise DecodeError("expected Int32")
  }
}

///|
pub impl FromSql for Int64 with fn from_value(v) {
  match strict_value_int(v) {
    Some(i) => i
    None => raise DecodeError("expected Int64")
  }
}

///|
pub impl FromSql for Float with fn from_value(v) {
  match v.as_double() {
    Some(f) => Float::from_double(f)
    None => raise DecodeError("expected Float")
  }
}

///|
pub impl FromSql for Double with fn from_value(v) {
  match v.as_double() {
    Some(f) => f
    None => raise DecodeError("expected Double")
  }
}

///|
pub impl FromSql for String with fn from_value(v) {
  match v.as_text() {
    Some(s) => s
    None => raise DecodeError("expected String")
  }
}

///|
pub impl FromSql for Bytes with fn from_value(v) {
  match v.as_bytes() {
    Some(b) => b
    None => raise DecodeError("expected Bytes")
  }
}

///|
pub impl FromSql for @json.Json with fn from_value(v) {
  match v.as_json() {
    Some(j) => j
    None => raise DecodeError("expected Json")
  }
}

///|
pub impl[T : FromSql] FromSql for T? with fn from_value(v) {
  match v {
    Null => None
    other => Some(T::from_value(other))
  }
}

///|
pub impl[T : FromSql] FromSql for Array[T] with fn from_value(v) {
  match v {
    Array(items) => {
      let out : Array[T] = Array(capacity=items.length())
      for item in items {
        out.push(T::from_value(item))
      }
      out
    }
    _ => raise DecodeError("expected Array")
  }
}

///|
fn hex_nibble(b : Byte) -> Int32 raise ProtoError {
  if b >= b'0' && b <= b'9' {
    (b - b'0').to_int()
  } else if b >= b'a' && b <= b'f' {
    (b - b'a').to_int() + 10
  } else if b >= b'A' && b <= b'F' {
    (b - b'A').to_int() + 10
  } else {
    raise ProtoError("invalid hex digit in bytea")
  }
}

///|
fn decode_bytea_text(raw : BytesView) -> Bytes raise ProtoError {
  let len = raw.length()
  if len >= 2 && raw[0] == b'\\' && raw[1] == b'x' {
    let hex_len = len - 2
    if hex_len % 2 != 0 {
      raise ProtoError("odd hex length in bytea")
    }
    let byte_len = hex_len / 2
    let out = FixedArray::make(byte_len, b'\x00')
    for j in 0..<byte_len {
      let p = 2 + j * 2
      let hi = hex_nibble(raw[p])
      let lo = hex_nibble(raw[p + 1])
      out.unsafe_set(j, ((hi << 4) | lo).to_byte())
    }
    return out.unsafe_reinterpret_as_bytes()
  }
  raw.to_owned()
}

///|
fn array_elem_oid(array_oid : Int32) -> Int32 {
  match array_oid {
    OID_BOOL_ARRAY => OID_BOOL
    OID_BYTEA_ARRAY => OID_BYTEA
    OID_INT2_ARRAY => OID_INT2
    OID_INT4_ARRAY => OID_INT4
    OID_INT8_ARRAY => OID_INT8
    OID_FLOAT4_ARRAY => OID_FLOAT4
    OID_FLOAT8_ARRAY => OID_FLOAT8
    OID_JSONB_ARRAY => OID_JSONB
    OID_UUID_ARRAY => OID_UUID
    OID_TIMESTAMPTZ_ARRAY => OID_TIMESTAMPTZ
    _ => OID_TEXT
  }
}

///|
fn decode_text_string(
  s : String,
  type_oid : Int32,
  type_map : Map[Int32, (Bytes) -> Value]?,
) -> Value raise ProtoError {
  if type_map is Some(map) && map.get(type_oid) is Some(custom_fn) {
    return custom_fn(@utf8.encode(s))
  }
  match type_oid {
    OID_BOOL => Bool(s == "t" || s == "true" || s == "1")
    OID_INT2 | OID_INT4 | OID_INT8 | OID_OID => {
      let v = @string.parse_int64(s) catch {
        _ => raise ProtoError("invalid integer value: \{s}")
      }
      Int(v)
    }
    OID_FLOAT4 | OID_FLOAT8 => {
      let v = @string.parse_double(s) catch {
        _ => raise ProtoError("invalid float value: \{s}")
      }
      Double(v)
    }
    OID_BYTEA => Bytes(decode_bytea_text(@utf8.encode(s)))
    OID_JSON | OID_JSONB => {
      let parsed = @json.parse(s) catch {
        _ => raise ProtoError("invalid JSON value: \{s}")
      }
      Json(parsed)
    }
    OID_UUID => Uuid(s)
    OID_DATE | OID_TIME | OID_TIMESTAMP | OID_TIMESTAMPTZ => Timestamp(s)
    OID_BOOL_ARRAY
    | OID_BYTEA_ARRAY
    | OID_INT2_ARRAY
    | OID_INT4_ARRAY
    | OID_TEXT_ARRAY
    | OID_VARCHAR_ARRAY
    | OID_INT8_ARRAY
    | OID_FLOAT4_ARRAY
    | OID_FLOAT8_ARRAY
    | OID_UUID_ARRAY
    | OID_TIMESTAMPTZ_ARRAY
    | OID_JSONB_ARRAY =>
      Array(parse_pg_array_text(s, array_elem_oid(type_oid), type_map))
    _ => Text(s)
  }
}

///|
fn strip_array_bounds(text : String) -> Int32 raise ProtoError {
  let n = text.length()
  if n == 0 {
    raise ProtoError("invalid PostgreSQL array literal: \{text}")
  }
  if text[0].to_int() == '{'.to_int() {
    return 0
  }
  if text[0].to_int() == '['.to_int() {
    let mut i = 1
    while i < n {
      if text[i].to_int() == '='.to_int() &&
        i + 1 < n &&
        text[i + 1].to_int() == '{'.to_int() {
        return i + 1
      }
      i += 1
    }
  }
  raise ProtoError("invalid PostgreSQL array literal: \{text}")
}

///|
fn parse_pg_array_group(
  text : String,
  start : Int32,
  elem_oid : Int32,
  type_map : Map[Int32, (Bytes) -> Value]?,
) -> (Array[Value], Int32) raise ProtoError {
  let n = text.length()
  if start >= n || text[start].to_int() != '{'.to_int() {
    raise ProtoError("invalid PostgreSQL array literal: \{text}")
  }
  let mut pos = start + 1
  if pos < n && text[pos].to_int() == '}'.to_int() {
    return ([], pos + 1)
  }
  let out : Array[Value] = []
  let cur = StringBuilder()
  let mut in_quotes = false
  let mut escaped = false
  let mut quoted_elem = false
  let mut has_token = false
  let mut expect_elem = false
  while pos < n {
    let cu = text.unsafe_get(pos).to_int()
    if escaped {
      let ch = text.get_char(pos).unwrap()
      cur.write_char(ch)
      escaped = false
      has_token = true
      pos += if ch.to_int() > 0xFFFF { 2 } else { 1 }
    } else if in_quotes {
      if cu == 0x5C {
        escaped = true
        pos += 1
      } else if cu == 0x22 {
        in_quotes = false
        pos += 1
      } else {
        let ch = text.get_char(pos).unwrap()
        cur.write_char(ch)
        pos += if ch.to_int() > 0xFFFF { 2 } else { 1 }
      }
    } else if cu == 0x7B && !has_token {
      let (nested, next_pos) = parse_pg_array_group(
        text, pos, elem_oid, type_map,
      )
      out.push(Array(nested))
      pos = next_pos
      expect_elem = false
      if pos < n && text.unsafe_get(pos).to_int() == 0x2C {
        expect_elem = true
        pos += 1
      } else if pos < n && text.unsafe_get(pos).to_int() == 0x7D {
        return (out, pos + 1)
      } else {
        raise ProtoError("unexpected character after nested PostgreSQL array")
      }
    } else if cu == 0x22 {
      in_quotes = true
      quoted_elem = true
      has_token = true
      pos += 1
    } else if cu == 0x2C {
      if !has_token {
        raise ProtoError("empty element in PostgreSQL array literal: \{text}")
      }
      let token = cur.to_string()
      if !quoted_elem && token == "NULL" {
        out.push(Null)
      } else {
        out.push(decode_text_string(token, elem_oid, type_map))
      }
      cur.reset()
      quoted_elem = false
      has_token = false
      expect_elem = true
      pos += 1
    } else if cu == 0x7D {
      if has_token {
        let token = cur.to_string()
        if !quoted_elem && token == "NULL" {
          out.push(Null)
        } else {
          out.push(decode_text_string(token, elem_oid, type_map))
        }
      } else if expect_elem {
        raise ProtoError("trailing comma in PostgreSQL array literal: \{text}")
      }
      return (out, pos + 1)
    } else {
      let ch = text.get_char(pos).unwrap()
      cur.write_char(ch)
      has_token = true
      pos += if ch.to_int() > 0xFFFF { 2 } else { 1 }
    }
  }
  raise ProtoError("unterminated PostgreSQL array literal: \{text}")
}

///|
fn parse_pg_array_text(
  text : String,
  elem_oid : Int32,
  type_map : Map[Int32, (Bytes) -> Value]?,
) -> Array[Value] raise ProtoError {
  let start = strip_array_bounds(text)
  let (values, end_pos) = parse_pg_array_group(text, start, elem_oid, type_map)
  if end_pos != text.length() {
    raise ProtoError("trailing characters in PostgreSQL array literal: \{text}")
  }
  values
}

///|
/// Decode a column payload into `Value` according to `type_oid` and `format`.
pub fn decode_value(
  raw : BytesView,
  type_oid : Int32,
  format~ : Int32 = 0,
  type_map~ : Map[Int32, (Bytes) -> Value]? = None,
) -> Value raise ProtoError {
  if type_map is Some(map) && map.get(type_oid) is Some(custom_fn) {
    return custom_fn(raw.to_owned())
  }
  if format == 1 {
    return match type_oid {
      OID_BOOL => Bool(raw.length() > 0 && raw[0] != b'\x00')
      OID_INT2 =>
        if raw is [i16be(v)] {
          Int(v.to_int64())
        } else {
          Bytes(raw.to_owned())
        }
      OID_INT4 =>
        if raw is [i32be(v)] {
          Int(v.to_int64())
        } else {
          Bytes(raw.to_owned())
        }
      OID_OID =>
        if raw is [u32be(v)] {
          Int(v.to_int64())
        } else {
          Bytes(raw.to_owned())
        }
      OID_INT8 => if raw is [i64be(v)] { Int(v) } else { Bytes(raw.to_owned()) }
      OID_FLOAT4 =>
        if raw is [u32be(bits)] {
          Double(Float::reinterpret_from_uint(bits).to_double())
        } else {
          Bytes(raw.to_owned())
        }
      OID_FLOAT8 =>
        if raw is [u64be(bits)] {
          Double(bits.reinterpret_as_double())
        } else {
          Bytes(raw.to_owned())
        }
      OID_UUID =>
        if raw.length() == 16 {
          let hex_digits = "0123456789abcdef"
          let sb = StringBuilder(capacity=36)
          for i in 0..<16 {
            if i == 4 || i == 6 || i == 8 || i == 10 {
              sb.write_char('-')
            }
            let b = raw[i].to_int()
            sb.write_char(hex_digits[(b >> 4) & 0xf].to_int().unsafe_to_char())
            sb.write_char(hex_digits[b & 0xf].to_int().unsafe_to_char())
          }
          Uuid(sb.to_string())
        } else {
          Bytes(raw.to_owned())
        }
      OID_TEXT | OID_VARCHAR | OID_BPCHAR => Text(@utf8.decode_lossy(raw))
      OID_JSONB =>
        if raw.length() > 1 && raw[0] == b'\x01' {
          let s = @utf8.decode_lossy(raw[1:])
          Json(@json.parse(s)) catch {
            _ => Text(s)
          }
        } else {
          Bytes(raw.to_owned())
        }
      _ => Bytes(raw.to_owned())
    }
  }
  match type_oid {
    OID_INT2 | OID_INT4 | OID_INT8 | OID_OID if @buf.parse_ascii_int64(raw)
      is Some(v) => Int(v)
    OID_BYTEA => Bytes(decode_bytea_text(raw))
    _ => decode_text_string(@utf8.decode_lossy(raw), type_oid, type_map)
  }
}
