///|
fn write_crlf(buf : @buf.ByteBuf) -> Unit {
  buf.write_byte(b'\r')
  buf.write_byte(b'\n')
}

///|
fn ascii_i64_len(value : Int64) -> Int32 {
  if value == 0L {
    return 1
  }
  let mut len = if value < 0L { 1 } else { 0 }
  let mut mag = if value < 0L {
    0UL - value.reinterpret_as_uint64()
  } else {
    value.reinterpret_as_uint64()
  }
  while mag > 0UL {
    len += 1
    mag = mag / 10UL
  }
  len
}

///|
fn write_array_header(buf : @buf.ByteBuf, len : Int32) -> Unit {
  buf.write_byte(b'*')
  buf.write_ascii_int64(len.to_int64())
  write_crlf(buf)
}

///|
fn write_bulk_bytes(buf : @buf.ByteBuf, data : BytesView) -> Unit {
  buf.write_byte(b'$')
  buf.write_ascii_int64(data.length().to_int64())
  write_crlf(buf)
  buf.write_bytesview(data)
  write_crlf(buf)
}

///|
fn write_bulk_ascii(buf : @buf.ByteBuf, text : String) -> Unit {
  buf.write_byte(b'$')
  buf.write_ascii_int64(text.length().to_int64())
  write_crlf(buf)
  buf.write_string_utf8(text)
  write_crlf(buf)
}

///|
fn write_bulk_i64(buf : @buf.ByteBuf, value : Int64) -> Unit {
  buf.write_byte(b'$')
  buf.write_ascii_int64(ascii_i64_len(value).to_int64())
  write_crlf(buf)
  buf.write_ascii_int64(value)
  write_crlf(buf)
}

///|
fn write_bulk_utf8(buf : @buf.ByteBuf, text : String) -> Unit {
  let len = @buf.utf8_byte_length(text)
  buf.write_byte(b'$')
  buf.write_ascii_int64(len.to_int64())
  write_crlf(buf)
  buf.write_string_utf8(text)
  write_crlf(buf)
}

///|
/// Valkey float text: `inf` / `-inf` for infinities (MoonBit prints
/// `Infinity`), and `nan` so the server rejects it with an explicit error.
fn double_text(f : Double) -> String {
  if f.is_nan() {
    "nan"
  } else if f.is_inf() {
    if f > 0.0 {
      "inf"
    } else {
      "-inf"
    }
  } else {
    f.to_string()
  }
}

///|
fn write_arg(buf : @buf.ByteBuf, arg : Arg) -> Unit {
  match arg {
    Text(s) => write_bulk_utf8(buf, s)
    Bytes(b) => write_bulk_bytes(buf, b)
    Int(i) => write_bulk_i64(buf, i)
    Double(f) => write_bulk_ascii(buf, double_text(f))
    Bool(b) =>
      buf.write_bytesview(if b { b"$1\r\n1\r\n" } else { b"$1\r\n0\r\n" })
  }
}

///|
/// Encode a single Valkey command argument list into `buf` as a RESP array of bulk strings.
pub fn encode_command_into(buf : @buf.ByteBuf, args : ArrayView[Arg]) -> Unit {
  write_array_header(buf, args.length())
  for arg in args {
    write_arg(buf, arg)
  }
}

///|
/// Encode a sequence of pipelined commands consecutively into `buf`.
pub fn encode_pipeline_into(
  buf : @buf.ByteBuf,
  commands : ArrayView[Array[Arg]],
) -> Unit {
  for args in commands {
    encode_command_into(buf, args)
  }
}
