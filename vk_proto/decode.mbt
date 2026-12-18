///|
/// Incremental RESP3 / RESP2 streaming decoder.

///|
const MAX_LINE : Int32 = 65536

///|
const MAX_BULK : Int64 = 512L * 1024L * 1024L

///|
const MAX_ELEMENTS : Int64 = 1000000L

///|
const MAX_DEPTH : Int32 = 128

///|
priv enum Source {
  View(BytesView)
  Buf(@buf.ReadBuf)
}

///|
priv enum ContainerKind {
  ArrayKind
  SetKind
  PushKind
  MapKind
  AttrKind
}

///|
priv struct PartialFrame {
  kind : ContainerKind
  expected : Int32
  items : Array[Resp]
  pairs : Array[(Resp, Resp)]
  mut has_pending_key : Bool
  mut pending_key : Resp
  mut completed_pairs : Int32
  mut awaiting_attr_target : Bool
}

///|
/// Streaming incremental decoder for RESP3 and RESP2 wire frames.
pub struct Decoder {
  priv buf : @buf.ReadBuf
  priv stack : Array[PartialFrame]
}

///|
/// Create an empty RESP decoder with no buffered bytes.
pub fn Decoder::Decoder() -> Decoder {
  { buf: ReadBuf(), stack: [], }
}

///|
/// Discard any buffered incomplete frame bytes and reset parser state.
pub fn Decoder::clear(self : Decoder) -> Unit {
  self.buf.clear()
  self.stack.clear()
}

///|
fn Source::at(self : Source, off : Int32) -> Byte {
  match self {
    View(v) => v[off]
    Buf(rb) => rb.at(off)
  }
}

///|
fn Source::find_crlf_in(
  self : Source,
  from : Int32,
  end_limit : Int32,
) -> Int32? {
  match self {
    View(v) =>
      match v[from:end_limit].find(b"\r\n") {
        Some(rel) => Some(from + rel)
        None => None
      }
    Buf(rb) => rb.find_crlf_in(from, end_limit)
  }
}

///|
fn Source::slice_bytes(self : Source, start : Int32, end : Int32) -> Bytes {
  match self {
    View(v) => v[start:end].to_owned()
    Buf(rb) => rb.slice_bytes(start, end - start)
  }
}

///|
fn Source::slice_utf8(self : Source, start : Int32, end : Int32) -> String {
  match self {
    View(v) => @utf8.decode_lossy(v[start:end])
    Buf(rb) => rb.decode_utf8(start, end - start)
  }
}

///|
fn Source::parse_i64_range(
  self : Source,
  start : Int32,
  end : Int32,
) -> Int64 raise RespError {
  let parsed = match self {
    View(v) => @buf.parse_ascii_int64(v[start:end])
    Buf(rb) => rb.parse_ascii_int64(start, end - start)
  }
  match parsed {
    Some(n) => n
    None => {
      let text = self.slice_utf8(start, end)
      raise RespError("invalid RESP integer: \{text}")
    }
  }
}

///|
fn parse_resp_double(text : String) -> Double? {
  match text {
    "inf" | "+inf" => Some(1.0 / 0.0)
    "-inf" => Some(-1.0 / 0.0)
    "nan" => Some(0.0 / 0.0)
    _ => Some(@string.parse_double(text)) catch { _ => None }
  }
}

///|
fn parse_double_range(
  src : Source,
  start : Int32,
  end : Int32,
) -> Double raise RespError {
  let text = src.slice_utf8(start, end)
  match parse_resp_double(text) {
    Some(d) => d
    None => raise RespError("invalid RESP double: \{text}")
  }
}

///|
fn parse_len(
  src : Source,
  start : Int32,
  end : Int32,
  is_bytes : Bool,
  allow_null : Bool,
  label : String,
) -> Int64 raise RespError {
  let value = src.parse_i64_range(start, end)
  let min = if allow_null { -1L } else { 0L }
  if value < min {
    raise RespError("negative RESP \{label} length: \{value}")
  }
  let max = if is_bytes { MAX_BULK } else { MAX_ELEMENTS }
  if value > max {
    raise RespError("RESP \{label} length too large: \{value}")
  }
  value
}

///|
fn parse_bulk_payload(
  src : Source,
  rest_start : Int32,
  total_len : Int32,
  len : Int64,
) -> (Bytes, Int32)? raise RespError {
  let n = len.to_int()
  if total_len - rest_start < n + 2 {
    return None
  }
  let end = rest_start + n
  if src.at(end) != b'\r' || src.at(end + 1) != b'\n' {
    raise RespError("RESP bulk payload missing CRLF")
  }
  Some((src.slice_bytes(rest_start, end), end + 2))
}

///|
fn parse_bulk_only(
  src : Source,
  line_start : Int32,
  crlf : Int32,
  next_line : Int32,
  total_len : Int32,
  allow_null : Bool,
  label : String,
) -> (Bytes?, Int32)? raise RespError {
  let len = parse_len(src, line_start, crlf, true, allow_null, label)
  if len == -1L {
    return Some((None, next_line))
  }
  match parse_bulk_payload(src, next_line, total_len, len) {
    None => None
    Some((data, end)) => Some((Some(data), end))
  }
}

///|
fn finish_value(
  stack : Array[PartialFrame],
  out : Array[Resp],
  initial_val : Resp,
) -> Unit {
  let mut val = initial_val
  for ;; {
    if stack.is_empty() {
      out.push(val)
      return
    }
    let top = stack[stack.length() - 1]
    match top.kind {
      ArrayKind | SetKind | PushKind => {
        top.items.push(val)
        if top.items.length() < top.expected {
          return
        }
        ignore(stack.pop())
        val = match top.kind {
          SetKind => Set(top.items)
          PushKind => Push(top.items)
          _ => Array(top.items)
        }
      }
      MapKind => {
        if !top.has_pending_key {
          top.pending_key = val
          top.has_pending_key = true
          return
        }
        top.pairs.push((top.pending_key, val))
        top.has_pending_key = false
        if top.pairs.length() < top.expected {
          return
        }
        ignore(stack.pop())
        val = Map(top.pairs)
      }
      AttrKind => {
        if !top.awaiting_attr_target {
          if !top.has_pending_key {
            top.pending_key = val
            top.has_pending_key = true
            return
          }
          top.has_pending_key = false
          top.completed_pairs += 1
          if top.completed_pairs >= top.expected {
            top.awaiting_attr_target = true
          }
          return
        }
        ignore(stack.pop())
      }
    }
  }
}

///|
fn step_parse(
  src : Source,
  start : Int32,
  total_len : Int32,
  stack : Array[PartialFrame],
  out : Array[Resp],
) -> Int32? raise RespError {
  if start >= total_len {
    return None
  }
  if stack.length() >= MAX_DEPTH {
    raise RespError("RESP nesting too deep")
  }
  let kind = src.at(start)
  let line_start = start + 1
  let scan_end = if total_len - start > MAX_LINE + 2 {
    start + MAX_LINE + 2
  } else {
    total_len
  }
  let crlf = match src.find_crlf_in(line_start, scan_end) {
    Some(pos) => pos
    None => {
      if total_len - start > MAX_LINE {
        raise RespError("RESP line too long")
      }
      return None
    }
  }
  if crlf - start > MAX_LINE {
    raise RespError("RESP line too long")
  }
  let next_line = crlf + 2
  match kind {
    b'+' => {
      finish_value(stack, out, Simple(src.slice_utf8(line_start, crlf)))
      Some(next_line)
    }
    b'-' => {
      finish_value(stack, out, Error(src.slice_utf8(line_start, crlf)))
      Some(next_line)
    }
    b':' => {
      finish_value(stack, out, Int(src.parse_i64_range(line_start, crlf)))
      Some(next_line)
    }
    b'(' => {
      finish_value(stack, out, Big(src.slice_utf8(line_start, crlf)))
      Some(next_line)
    }
    b',' => {
      finish_value(
        stack,
        out,
        Double(parse_double_range(src, line_start, crlf)),
      )
      Some(next_line)
    }
    b'_' => {
      if crlf != line_start {
        raise RespError("invalid RESP null line")
      }
      finish_value(stack, out, Null)
      Some(next_line)
    }
    b'#' =>
      if crlf - line_start == 1 {
        let ch = src.at(line_start)
        if ch == b't' {
          finish_value(stack, out, Bool(true))
          Some(next_line)
        } else if ch == b'f' {
          finish_value(stack, out, Bool(false))
          Some(next_line)
        } else {
          let text = src.slice_utf8(line_start, crlf)
          raise RespError("invalid RESP bool: \{text}")
        }
      } else {
        let text = src.slice_utf8(line_start, crlf)
        raise RespError("invalid RESP bool: \{text}")
      }
    b'$' =>
      match
        parse_bulk_only(
          src, line_start, crlf, next_line, total_len, true, "bulk",
        ) {
        None => None
        Some((None, next)) => {
          finish_value(stack, out, Null)
          Some(next)
        }
        Some((Some(data), next)) => {
          finish_value(stack, out, Bulk(data))
          Some(next)
        }
      }
    b'!' =>
      match
        parse_bulk_only(
          src, line_start, crlf, next_line, total_len, false, "blob error",
        ) {
        None => None
        Some((data_opt, next)) => {
          finish_value(stack, out, BlobError(data_opt.unwrap()))
          Some(next)
        }
      }
    b'=' => {
      let n = parse_len(src, line_start, crlf, true, false, "verbatim").to_int()
      if total_len - next_line < n + 2 {
        return None
      }
      let end = next_line + n
      if src.at(end) != b'\r' || src.at(end + 1) != b'\n' {
        raise RespError("RESP verbatim payload missing CRLF")
      }
      if n < 4 || src.at(next_line + 3) != b':' {
        raise RespError("invalid RESP verbatim payload")
      }
      let fmt = src.slice_utf8(next_line, next_line + 3)
      let payload = src.slice_bytes(next_line + 4, end)
      finish_value(stack, out, Verbatim(fmt, payload))
      Some(end + 2)
    }
    b'*' | b'~' | b'>' => {
      let count = parse_len(src, line_start, crlf, false, kind == b'*', "array")
      if count == -1L {
        finish_value(stack, out, Null)
        return Some(next_line)
      }
      let n = count.to_int()
      if n == 0 {
        let empty_val = match kind {
          b'~' => Set([])
          b'>' => Push([])
          _ => Array([])
        }
        finish_value(stack, out, empty_val)
        return Some(next_line)
      }
      let ckind = match kind {
        b'~' => SetKind
        b'>' => PushKind
        _ => ArrayKind
      }
      let cap = if n > 4096 { 4096 } else { n }
      stack.push({
        kind: ckind,
        expected: n,
        items: Array(capacity=cap),
        pairs: [],
        has_pending_key: false,
        pending_key: Null,
        completed_pairs: 0,
        awaiting_attr_target: false,
      })
      Some(next_line)
    }
    b'%' => {
      let count = parse_len(src, line_start, crlf, false, false, "map")
      let n = count.to_int()
      if n == 0 {
        finish_value(stack, out, Map([]))
        return Some(next_line)
      }
      let cap = if n > 4096 { 4096 } else { n }
      stack.push({
        kind: MapKind,
        expected: n,
        items: [],
        pairs: Array(capacity=cap),
        has_pending_key: false,
        pending_key: Null,
        completed_pairs: 0,
        awaiting_attr_target: false,
      })
      Some(next_line)
    }
    b'|' => {
      let count = parse_len(src, line_start, crlf, false, false, "attribute")
      let n = count.to_int()
      stack.push({
        kind: AttrKind,
        expected: n,
        items: [],
        pairs: [],
        has_pending_key: false,
        pending_key: Null,
        completed_pairs: 0,
        awaiting_attr_target: n == 0,
      })
      Some(next_line)
    }
    _ => raise RespError("invalid RESP3 prefix byte: \{kind.to_int()}")
  }
}

///|
fn drain_source(
  src : Source,
  total_len : Int32,
  stack : Array[PartialFrame],
) -> (Array[Resp], Int32) raise RespError {
  let out : Array[Resp] = []
  let mut cursor = 0
  while cursor < total_len {
    match step_parse(src, cursor, total_len, stack, out) {
      None => break
      Some(next) => cursor = next
    }
  }
  (out, cursor)
}

///|
/// Feed an incoming byte chunk and return any complete RESP values decoded from it.
pub fn Decoder::feed(
  self : Decoder,
  chunk : BytesView,
) -> Array[Resp] raise RespError {
  if self.buf.is_empty() {
    let (out, cursor) = drain_source(View(chunk), chunk.length(), self.stack)
    if cursor < chunk.length() {
      self.buf.push(chunk[cursor:])
    }
    return out
  }
  self.buf.push(chunk)
  let (out, cursor) = drain_source(Buf(self.buf), self.buf.length(), self.stack)
  self.buf.consume(cursor)
  out
}
