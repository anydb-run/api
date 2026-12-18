///|
/// PostgreSQL Wire v3 backend message decoders.

///|
/// Column metadata decoded from a PostgreSQL `RowDescription` (`'T'`) message.
#derive(Eq, Debug)
pub struct Column {
  name : String
  table_oid : Int32
  column_id : Int32
  type_oid : Int32
  type_size : Int32
  type_modifier : Int32
  format : Int32
}

///|
/// Backend `Authentication*` (`'R'`) challenge or completion message.
#derive(Eq, Debug)
pub(all) enum AuthMessage {
  AuthOk
  CleartextPassword
  Md5Password(Bytes)
  Sasl(Array[String])
  SaslContinue(String)
  SaslFinal(String)
  OtherAuth(Int32)
}

///|
fn cstring(view : BytesView) -> (String, BytesView) raise ProtoError {
  for i in 0..<view.length() {
    if view[i] == b'\x00' {
      return (@utf8.decode_lossy(view[:i]), view[i + 1:])
    }
  }
  raise ProtoError("missing NUL terminator in PostgreSQL message")
}

///|
/// Parse an `Authentication*` (`'R'`) message payload.
pub fn parse_auth(payload : BytesView) -> AuthMessage raise ProtoError {
  guard payload is [i32be(code), .. rest] else {
    raise ProtoError("short Authentication message")
  }
  match code {
    0 => AuthOk
    3 => CleartextPassword
    5 => {
      if rest.length() != 4 {
        raise ProtoError("invalid MD5 salt length")
      }
      Md5Password(rest.to_owned())
    }
    10 => {
      let mechanisms : Array[String] = []
      let mut view = rest
      while view.length() > 0 && view[0] != b'\x00' {
        let (name, next) = cstring(view)
        mechanisms.push(name)
        view = next
      }
      Sasl(mechanisms)
    }
    11 => SaslContinue(@utf8.decode_lossy(rest))
    12 => SaslFinal(@utf8.decode_lossy(rest))
    other => OtherAuth(other)
  }
}

///|
/// Parse a `RowDescription` (`'T'`) message payload into column descriptors.
pub fn parse_row_description(
  payload : BytesView,
) -> Array[Column] raise ProtoError {
  guard payload is [u16be(count), .. rest] else {
    raise ProtoError("short RowDescription")
  }
  let cap = count.reinterpret_as_int()
  let columns : Array[Column] = Array(capacity=cap)
  let mut view = rest
  for _ in 0..<cap {
    let (name, after_name) = cstring(view)
    guard after_name
      is [
        i32be(table_oid),
        i16be(column_id),
        i32be(type_oid),
        i16be(type_size),
        i32be(type_modifier),
        i16be(format),
        .. next,
      ] else {
      raise ProtoError("truncated RowDescription column")
    }
    columns.push({
      name,
      table_oid,
      column_id: column_id.to_int(),
      type_oid,
      type_size: type_size.to_int(),
      type_modifier,
      format: format.to_int(),
    })
    view = next
  }
  columns
}

///|
/// Return a copy of `self` with result format code replaced (`0` text, `1` binary).
pub fn Column::with_format(self : Column, format : Int32) -> Column {
  { ..self, format, }
}

///|
/// Parse a `DataRow` (`'D'`) message payload into decoded column `Value`s.
pub fn parse_data_row(
  payload : BytesView,
  columns : Array[Column],
  type_map~ : Map[Int32, (Bytes) -> Value]? = None,
) -> Array[Value] raise ProtoError {
  guard payload is [u16be(count), .. rest] else {
    raise ProtoError("short DataRow")
  }
  let cap = count.reinterpret_as_int()
  let values : Array[Value] = Array(capacity=cap)
  let mut view = rest
  for i in 0..<cap {
    guard view is [i32be(len), .. after_len] else {
      raise ProtoError("truncated DataRow field length")
    }
    if len == -1 {
      values.push(Null)
      view = after_len
    } else {
      if len < 0 || after_len.length() < len {
        raise ProtoError("invalid DataRow field length: \{len}")
      }
      let (oid, fmt) = if i < columns.length() {
        (columns[i].type_oid, columns[i].format)
      } else {
        (OID_TEXT, 0)
      }
      values.push(decode_value(after_len[:len], oid, format=fmt, type_map~))
      view = after_len[len:]
    }
  }
  values
}

///|
/// Parse a `CommandComplete` (`'C'`) tag string, stripping any trailing NUL byte.
pub fn parse_command_complete(payload : BytesView) -> String {
  let len = if payload.length() > 0 && payload[payload.length() - 1] == b'\x00' {
    payload.length() - 1
  } else {
    payload.length()
  }
  @utf8.decode_lossy(payload[:len])
}

///|
/// Extract the affected row count from a PostgreSQL command completion `tag`.
pub fn affected_rows_from_tag(tag : String) -> Int64 {
  let slice : StringView = match tag.rev_find(" ") {
    Some(idx) => tag[idx + 1:]
    None => tag
  }
  @string.parse_int64(slice) catch {
    _ => 0L
  }
}

///|
/// Parse an `ErrorResponse` (`'E'`) or `NoticeResponse` (`'N'`) payload into `ServerError`.
pub fn parse_error(payload : BytesView) -> ServerError raise ProtoError {
  let mut severity = ""
  let mut code = ""
  let mut message = ""
  let mut detail : String? = None
  let mut hint : String? = None
  let mut position : String? = None
  let mut schema : String? = None
  let mut table : String? = None
  let mut column : String? = None
  let mut constraint : String? = None
  let mut data_type : String? = None
  let mut view = payload
  while view.length() > 0 {
    let field = view[0]
    if field == b'\x00' {
      break
    }
    let (val, next) = cstring(view[1:])
    match field {
      b'S' => if severity == "" { severity = val }
      b'V' => severity = val
      b'C' => code = val
      b'M' => message = val
      b'D' => detail = Some(val)
      b'H' => hint = Some(val)
      b'P' => position = Some(val)
      b's' => schema = Some(val)
      b't' => table = Some(val)
      b'c' => column = Some(val)
      b'n' => constraint = Some(val)
      b'd' => data_type = Some(val)
      _ => ()
    }
    view = next
  }
  {
    severity,
    code,
    message,
    detail,
    hint,
    position,
    schema,
    table,
    column,
    constraint,
    data_type,
  }
}

///|
/// Parse a `NotificationResponse` (`'A'`) payload into `(backend_pid, channel, payload)`.
pub fn parse_notification(
  payload : BytesView,
) -> (Int32, String, String) raise ProtoError {
  guard payload is [i32be(pid), .. rest] else {
    raise ProtoError("short NotificationResponse")
  }
  let (channel, after_ch) = cstring(rest)
  let (body, _) = cstring(after_ch)
  (pid, channel, body)
}

///|
/// Parse a `ParameterStatus` (`'S'`) payload into `(name, value)`.
pub fn parse_parameter_status(
  payload : BytesView,
) -> (String, String) raise ProtoError {
  let (name, rest) = cstring(payload)
  let (val, _) = cstring(rest)
  (name, val)
}

///|
/// Parse a `BackendKeyData` (`'K'`) payload into `(pid, secret_key)`.
pub fn parse_backend_key(
  payload : BytesView,
) -> (Int32, Int32) raise ProtoError {
  guard payload is [i32be(pid), i32be(secret)] else {
    raise ProtoError("invalid BackendKeyData")
  }
  (pid, secret)
}

///|
/// Parse a `ReadyForQuery` (`'Z'`) payload and return the transaction status byte.
pub fn parse_ready_for_query(payload : BytesView) -> Byte raise ProtoError {
  if payload.length() != 1 {
    raise ProtoError("invalid ReadyForQuery")
  }
  payload[0]
}

///|
/// Parse `CopyInResponse` (`'G'`) / `CopyOutResponse` (`'H'`) payload into
/// `(overall_format, column_formats)`.
pub fn parse_copy_response(
  payload : BytesView,
) -> (Byte, Array[Int32]) raise ProtoError {
  guard payload is [overall_fmt, u16be(cols), .. rest] else {
    raise ProtoError("short CopyResponse")
  }
  let cap = cols.reinterpret_as_int()
  let formats : Array[Int32] = Array(capacity=cap)
  let mut view = rest
  for _ in 0..<cap {
    guard view is [i16be(f), .. next] else {
      raise ProtoError("truncated CopyResponse column formats")
    }
    formats.push(f.to_int())
    view = next
  }
  (overall_fmt, formats)
}
