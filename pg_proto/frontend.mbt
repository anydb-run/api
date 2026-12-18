///|
/// PostgreSQL Wire v3 frontend message encoders using single-pass `@buf.ByteBuf`
/// with in-place `patch_uint32_be` frame lengths (zero intermediate buffer copies).

///|
fn begin_frame(out : @buf.ByteBuf, tag : Byte) -> Int32 {
  out.write_byte(tag)
  let len_off = out.length()
  out.write_uint32_be(0U)
  len_off
}

///|
fn end_frame(out : @buf.ByteBuf, len_off : Int32) -> Unit {
  let frame_len = (out.length() - len_off).reinterpret_as_uint()
  out.patch_uint32_be(len_off, frame_len)
}

///|
/// Maximum number of bind parameters in one PostgreSQL extended query
/// (the wire count is an unsigned 16-bit integer).
pub const MAX_PARAMS : Int32 = 65535

///|
/// Raise `ProtoError("too many parameters")` when `params` exceeds `MAX_PARAMS`.
pub fn check_param_count(params : ArrayView[Param]) -> Unit raise ProtoError {
  if params.length() > MAX_PARAMS {
    raise ProtoError("too many parameters")
  }
}

///|
/// Write a 16-bit wire count; callers validate `n` with `check_param_count`.
fn write_count(out : @buf.ByteBuf, n : Int32) -> Unit {
  out.write_uint16_be(n.reinterpret_as_uint().to_uint16())
}

///|
/// Encode the PostgreSQL `StartupMessage` for `database`, `user`, and optional `extra` parameters.
pub fn startup(
  database : String,
  user : String,
  extra~ : Array[(String, String)] = [],
) -> Bytes {
  let out = @buf.ByteBuf(capacity=128)
  out.write_uint32_be(0U)
  out.write_uint32_be(PROTOCOL_VERSION_3.reinterpret_as_uint())
  write_cstring_into(out, "user")
  write_cstring_into(out, user)
  write_cstring_into(out, "database")
  write_cstring_into(out, database)
  for pair in extra {
    write_cstring_into(out, pair.0)
    write_cstring_into(out, pair.1)
  }
  out.write_byte(b'\x00')
  out.patch_uint32_be(0, out.length().reinterpret_as_uint())
  out.to_bytes()
}

///|
/// Write a PostgreSQL simple `Query` (`'Q'`) frame into `out`.
pub fn write_simple_query_into(out : @buf.ByteBuf, sql : String) -> Unit {
  let len_off = begin_frame(out, b'Q')
  write_cstring_into(out, sql)
  end_frame(out, len_off)
}

///|
fn write_parse_params_into(
  out : @buf.ByteBuf,
  stmt_name : String,
  sql : String,
  params : ArrayView[Param],
) -> Unit {
  let len_off = begin_frame(out, b'P')
  write_cstring_into(out, stmt_name)
  write_cstring_into(out, sql)
  write_count(out, params.length())
  for param in params {
    out.write_uint32_be(param.oid().reinterpret_as_uint())
  }
  end_frame(out, len_off)
}

///|
/// Return `true` when `@pg_proto.decode_value` has an exact binary (`format = 1`)
/// decoder matching the text representation for `type_oid`.
pub fn supports_binary_result(type_oid : Int32) -> Bool {
  match type_oid {
    OID_BOOL
    | OID_INT2
    | OID_INT4
    | OID_INT8
    | OID_OID
    | OID_FLOAT4
    | OID_FLOAT8
    | OID_BYTEA
    | OID_UUID
    | OID_JSONB => true
    _ => false
  }
}

///|
fn write_bind_into(
  out : @buf.ByteBuf,
  portal : String,
  stmt_name : String,
  params : ArrayView[Param],
  result_formats~ : ArrayView[Int32] = [],
) -> Unit {
  let len_off = begin_frame(out, b'B')
  write_cstring_into(out, portal)
  write_cstring_into(out, stmt_name)
  let mut has_binary = false
  for param in params {
    if param is Bytes(_) {
      has_binary = true
      break
    }
  }
  if has_binary {
    write_count(out, params.length())
    for param in params {
      write_count(out, if param is Bytes(_) { 1 } else { 0 })
    }
  } else {
    write_count(out, 0) // all parameters in text format
  }
  write_count(out, params.length())
  for param in params {
    write_param_into(out, param)
  }
  if result_formats.is_empty() {
    write_count(out, 0) // all result columns in text format
  } else {
    write_count(out, result_formats.length())
    for fmt in result_formats {
      write_count(out, fmt)
    }
  }
  end_frame(out, len_off)
}

///|
fn write_describe_portal_into(out : @buf.ByteBuf, name~ : String = "") -> Unit {
  let len_off = begin_frame(out, b'D')
  out.write_byte(b'P')
  write_cstring_into(out, name)
  end_frame(out, len_off)
}

///|
fn write_execute_into(
  out : @buf.ByteBuf,
  portal~ : String = "",
  max_rows~ : Int32 = 0,
) -> Unit {
  let len_off = begin_frame(out, b'E')
  write_cstring_into(out, portal)
  out.write_uint32_be(max_rows.reinterpret_as_uint())
  end_frame(out, len_off)
}

///|
/// Write a `Close` (`'C'`, target `'S'`) frame for a prepared statement into `out`.
pub fn write_close_stmt_into(out : @buf.ByteBuf, name : String) -> Unit {
  let len_off = begin_frame(out, b'C')
  out.write_byte(b'S')
  write_cstring_into(out, name)
  end_frame(out, len_off)
}

///|
/// Write a PostgreSQL `Sync` (`'S'`) frame into `out`.
pub fn write_sync_into(out : @buf.ByteBuf) -> Unit {
  out.write_byte(b'S')
  out.write_uint32_be(4U)
}

///|
/// Write an unnamed extended query (`Parse` + `Bind` + `Describe(P)` + `Execute` + `Sync`) into `out`.
/// Callers must first validate `params` with `check_param_count`.
pub fn write_extended_unnamed_into(
  out : @buf.ByteBuf,
  sql : String,
  params : ArrayView[Param],
) -> Unit {
  write_parse_params_into(out, "", sql, params)
  write_bind_into(out, "", "", params)
  write_describe_portal_into(out)
  write_execute_into(out)
  write_sync_into(out)
}

///|
/// Write 1-RTT cache-miss prepared query directly into `out`:
/// `Parse` + `Bind` + `Describe(P)` + `Execute` + `Sync`.
/// Callers must first validate `params` with `check_param_count`.
pub fn write_prepare_and_execute_into(
  out : @buf.ByteBuf,
  stmt_name : String,
  sql : String,
  params : ArrayView[Param],
) -> Unit {
  write_parse_params_into(out, stmt_name, sql, params)
  write_bind_into(out, "", stmt_name, params)
  write_describe_portal_into(out)
  write_execute_into(out)
  write_sync_into(out)
}

///|
/// Encode 1-RTT cache-miss prepared query: `Parse` + `Bind` + `Describe(P)` +
/// `Execute` + `Sync` in a single round-trip.
/// Raises `ProtoError` when `params` exceeds `MAX_PARAMS`.
pub fn encode_prepare_and_execute(
  stmt_name : String,
  sql : String,
  params : Array[Param],
) -> Bytes raise ProtoError {
  check_param_count(params)
  let out = @buf.ByteBuf(capacity=sql.length() + params.length() * 16 + 96)
  write_prepare_and_execute_into(out, stmt_name, sql, params)
  out.to_bytes()
}

///|
/// PostgreSQL `Terminate` (`'X'`) frontend frame, sent before a graceful close.
pub let terminate_frame : Bytes = b"X\x00\x00\x00\x04"

///|
/// Encode 16-byte PostgreSQL `CancelRequest` message (protocol code 80877102).
pub fn cancel_request(pid : Int32, secret : Int32) -> Bytes {
  let out = @buf.ByteBuf(capacity=16)
  out.write_uint32_be(16U)
  out.write_uint32_be(80877102U)
  out.write_uint32_be(pid.reinterpret_as_uint())
  out.write_uint32_be(secret.reinterpret_as_uint())
  out.to_bytes()
}

///|
/// Encode a PostgreSQL `CopyData` (`'d'`) frontend frame.
pub fn copy_data(chunk : BytesView) -> Bytes {
  encode_frame(b'd', chunk)
}

///|
/// Write a PostgreSQL `CopyData` (`'d'`) frame directly into `out`.
pub fn write_copy_data_into(out : @buf.ByteBuf, chunk : BytesView) -> Unit {
  let len_off = begin_frame(out, b'd')
  out.write_bytesview(chunk)
  end_frame(out, len_off)
}

///|
/// Encode a PostgreSQL `CopyDone` (`'c'`) frontend frame.
pub fn copy_done() -> Bytes {
  b"c\x00\x00\x00\x04"
}

///|
/// Encode a PostgreSQL `CopyFail` (`'f'`) frontend frame.
pub fn copy_fail(msg : String) -> Bytes {
  let out = @buf.ByteBuf(capacity=msg.length() + 8)
  let len_off = begin_frame(out, b'f')
  write_cstring_into(out, msg)
  end_frame(out, len_off)
  out.to_bytes()
}

///|
/// Write `Bind` + `Execute` + `Sync` for an already-prepared statement into `out`.
/// `result_formats` optionally sets per-column result format codes (`0` text, `1` binary).
/// Callers must first validate `params` with `check_param_count`.
pub fn write_execute_prepared_into(
  out : @buf.ByteBuf,
  stmt_name : String,
  params : ArrayView[Param],
  result_formats~ : ArrayView[Int32] = [],
) -> Unit {
  write_bind_into(out, "", stmt_name, params, result_formats~)
  write_execute_into(out)
  write_sync_into(out)
}
