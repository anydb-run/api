///|
/// RESP3 value & command argument types with `ToArg` / `FromResp` traits.

///|
/// Typed command argument encoded as a RESP bulk string on the wire.
#derive(Eq, Debug)
pub(all) enum Arg {
  Text(String)
  Bytes(Bytes)
  Int(Int64)
  Double(Double)
  Bool(Bool)
}

///|
/// Conversion into a Valkey command `Arg`.
pub(open) trait ToArg {
  fn to_arg(Self) -> Arg
}

///|
pub impl ToArg for Arg with fn to_arg(self) {
  self
}

///|
pub impl ToArg for String with fn to_arg(self) {
  Text(self)
}

///|
pub impl ToArg for Bytes with fn to_arg(self) {
  Bytes(self)
}

///|
pub impl ToArg for BytesView with fn to_arg(self) {
  Bytes(self.to_owned())
}

///|
pub impl ToArg for StringView with fn to_arg(self) {
  Text(self.to_owned())
}

///|
pub impl ToArg for Int32 with fn to_arg(self) {
  Int(self.to_int64())
}

///|
pub impl ToArg for Int64 with fn to_arg(self) {
  Int(self)
}

///|
pub impl ToArg for Double with fn to_arg(self) {
  Double(self)
}

///|
pub impl ToArg for Bool with fn to_arg(self) {
  Bool(self)
}

///|
/// Decoded RESP3 / RESP2 protocol value.
#derive(Eq, Debug)
pub(all) enum Resp {
  Simple(String)
  Bulk(Bytes)
  Int(Int64)
  Double(Double)
  Bool(Bool)
  Null
  Array(Array[Resp])
  Map(Array[(Resp, Resp)])
  Set(Array[Resp])
  Error(String)
  BlobError(Bytes)
  Verbatim(String, Bytes)
  Push(Array[Resp])
  Big(String)
}

///|
/// Return whether this RESP value is `Null`.
pub fn Resp::is_null(self : Resp) -> Bool {
  self is Null
}

///|
/// Return whether this RESP value is an `Error` or `BlobError`.
pub fn Resp::is_error(self : Resp) -> Bool {
  match self {
    Error(_) | BlobError(_) => true
    _ => false
  }
}

///|
/// Return the error message string if this value is an `Error` or `BlobError`.
pub fn Resp::error_message(self : Resp) -> String? {
  match self {
    Error(msg) => Some(msg)
    BlobError(raw) => Some(@utf8.decode_lossy(raw))
    _ => None
  }
}

///|
/// Coerce scalar RESP values (strings, bytes, ints, doubles, bools) to `String`.
pub fn Resp::as_text(self : Resp) -> String? {
  match self {
    Simple(s) | Big(s) => Some(s)
    Bulk(b) | Verbatim(_, b) => Some(@utf8.decode_lossy(b))
    Int(i) => Some(i.to_string())
    Double(d) => Some(d.to_string())
    Bool(b) => Some(if b { "1" } else { "0" })
    _ => None
  }
}

///|
/// Coerce bulk, verbatim, simple, or big-number RESP values to `Bytes`.
pub fn Resp::as_bytes(self : Resp) -> Bytes? {
  match self {
    Bulk(b) | Verbatim(_, b) => Some(b)
    Simple(s) | Big(s) => Some(@utf8.encode(s))
    _ => None
  }
}

///|
/// Coerce integer, numeric string, bulk, or boolean RESP values to `Int64`.
pub fn Resp::as_int(self : Resp) -> Int64? {
  match self {
    Int(i) => Some(i)
    Simple(s) | Big(s) => Some(@string.parse_int64(s)) catch { _ => None }
    Bulk(b) => @buf.parse_ascii_int64(b)
    Bool(b) => Some(if b { 1L } else { 0L })
    _ => None
  }
}

///|
/// Coerce double, integer, or numeric string/bulk RESP values to `Double`.
pub fn Resp::as_double(self : Resp) -> Double? {
  match self {
    Double(d) => Some(d)
    Int(i) => Some(i.to_double())
    Simple(s) => parse_resp_double(s)
    Bulk(b) => parse_resp_double(@utf8.decode_lossy(b))
    _ => None
  }
}

///|
/// Coerce boolean, integer, or `"0"`/`"1"`/`"true"`/`"false"`/`"OK"` RESP values to `Bool`.
pub fn Resp::as_bool(self : Resp) -> Bool? {
  match self {
    Bool(b) => Some(b)
    Int(i) => Some(i != 0L)
    Simple("OK") | Simple("1") | Simple("true") => Some(true)
    Simple("0") | Simple("false") => Some(false)
    Bulk(b) =>
      if b == b"1" || b == b"true" {
        Some(true)
      } else if b == b"0" || b == b"false" {
        Some(false)
      } else {
        None
      }
    _ => None
  }
}

///|
/// Conversion from a decoded `Resp` value into a typed result.
pub(open) trait FromResp {
  fn from_resp(Resp) -> Self raise RespError
}

///|
pub impl FromResp for Resp with fn from_resp(r) {
  r
}

///|
pub impl FromResp for String with fn from_resp(r) {
  match r.as_text() {
    Some(s) => s
    None => raise RespError("expected String from RESP")
  }
}

///|
pub impl FromResp for Bytes with fn from_resp(r) {
  match r.as_bytes() {
    Some(b) => b
    None => raise RespError("expected Bytes from RESP")
  }
}

///|
pub impl FromResp for Int64 with fn from_resp(r) {
  match r.as_int() {
    Some(i) => i
    None => raise RespError("expected Int64 from RESP")
  }
}

///|
pub impl FromResp for Int32 with fn from_resp(r) {
  match r.as_int() {
    Some(i) =>
      if i < -2147483648L || i > 2147483647L {
        raise RespError("Int32 overflow: \{i}")
      } else {
        i.to_int()
      }
    None => raise RespError("expected Int32 from RESP")
  }
}

///|
pub impl FromResp for Double with fn from_resp(r) {
  match r.as_double() {
    Some(d) => d
    None => raise RespError("expected Double from RESP")
  }
}

///|
pub impl FromResp for Bool with fn from_resp(r) {
  match r.as_bool() {
    Some(b) => b
    None => raise RespError("expected Bool from RESP")
  }
}

///|
pub impl[T : FromResp] FromResp for T? with fn from_resp(r) {
  match r {
    Null => None
    other => Some(T::from_resp(other))
  }
}

///|
pub impl[T : FromResp] FromResp for Array[T] with fn from_resp(r) {
  match r {
    Array(items) | Set(items) => {
      let out : Array[T] = Array(capacity=items.length())
      for item in items {
        out.push(T::from_resp(item))
      }
      out
    }
    _ => raise RespError("expected Array/Set from RESP")
  }
}

///|
pub impl[K : FromResp + Eq + Hash, V : FromResp] FromResp for Map[K, V] with fn from_resp(
  r,
) {
  let out : Map[K, V] = Map([])
  match r {
    Map(pairs) =>
      for pair in pairs {
        let k = FromResp::from_resp(pair.0)
        out[k] = V::from_resp(pair.1)
      }
    Array(items) => {
      if items.length() % 2 != 0 {
        raise RespError("expected even-length Array for Map")
      }
      let mut i = 0
      while i + 1 < items.length() {
        let k = FromResp::from_resp(items[i])
        out[k] = V::from_resp(items[i + 1])
        i += 2
      }
    }
    _ => raise RespError("expected Map/Array from RESP")
  }
  out
}
