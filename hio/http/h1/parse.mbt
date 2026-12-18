///|
priv enum BodyKind {
  Empty
  Fixed(Int32)
  Chunked
}

///|
priv struct ParsedHead {
  meth : @base.Method
  path : String
  query : String
  host : String
  headers : @base.Headers
  keep_alive : Bool
  expect_continue : Bool
  expect_failed : Bool
  body_kind : BodyKind
}

///|
priv struct H1Reader {
  transport : &@trait.Transport
  buf : @buf.ReadBuf
  mut eof : Bool
  mut waiting_read : Bool
  mut idle_between_reqs : Bool
  mut in_head_timeout : Bool
  read_timeout_ms : Int32
  is_draining : () -> Bool
}

///|
fn H1Reader::new(
  transport : &@trait.Transport,
  read_timeout_ms : Int32,
  is_draining : () -> Bool,
) -> H1Reader {
  {
    transport,
    buf: @buf.ReadBuf::ReadBuf(warm_capacity=256, max_idle_capacity=512),
    eof: false,
    waiting_read: false,
    idle_between_reqs: false,
    in_head_timeout: false,
    read_timeout_ms,
    is_draining,
  }
}

///|
async fn H1Reader::read_once_into_buf(self : H1Reader) -> Bool {
  let mut empty_reads = 0
  for ;; {
    match self.transport.read() {
      Some(chunk) =>
        if chunk.length() == 0 {
          empty_reads += 1
          if empty_reads >= 8 {
            self.eof = true
            return false
          }
          continue
        } else {
          self.buf.push_owned(chunk)
          return true
        }
      None => {
        self.eof = true
        return false
      }
    }
  }
}

///|
async fn H1Reader::fill_raw(
  self : H1Reader,
  is_head : Bool,
  idle_head : Bool,
) -> Bool raise @srv.HttpError {
  ignore(is_head)
  if self.eof {
    return false
  }
  if idle_head && (self.is_draining)() {
    return false
  }
  self.idle_between_reqs = idle_head
  self.waiting_read = true
  defer {
    self.waiting_read = false
    self.idle_between_reqs = false
  }
  let read_op = async fn() { self.read_once_into_buf() }
  if !self.in_head_timeout && self.read_timeout_ms > 0 {
    @exec.with_timeout(self.read_timeout_ms, read_op) catch {
      @exec.TimeoutError => raise @srv.HttpError::ReadTimeout
      err =>
        if @exec.is_being_cancelled() {
          raise @srv.HttpError::Closed
        } else {
          raise @srv.HttpError::IoError(err.to_string())
        }
    }
  } else {
    read_op() catch {
      err =>
        if @exec.is_being_cancelled() {
          raise @srv.HttpError::Closed
        } else {
          raise @srv.HttpError::IoError(err.to_string())
        }
    }
  }
}

///|
async fn H1Reader::fill_with_timeout(
  self : H1Reader,
  timeout_ms : Int32,
  is_head : Bool,
) -> Bool raise @srv.HttpError {
  let eff_ms = if timeout_ms <= 0 {
    self.read_timeout_ms
  } else if self.read_timeout_ms > 0 && self.read_timeout_ms < timeout_ms {
    self.read_timeout_ms
  } else {
    timeout_ms
  }
  if eff_ms <= 0 {
    return self.fill_raw(is_head, false)
  }
  self.in_head_timeout = true
  defer {
    self.in_head_timeout = false
  }
  @exec.with_timeout(eff_ms, () => self.fill_raw(is_head, false)) catch {
    @exec.TimeoutError =>
      raise if is_head {
        @srv.HttpError::HeadTimeout
      } else {
        @srv.HttpError::ReadTimeout
      }
    @srv.HttpError::Closed => raise @srv.HttpError::Closed
    @srv.HttpError::HeadTimeout => raise @srv.HttpError::HeadTimeout
    @srv.HttpError::ReadTimeout => raise @srv.HttpError::ReadTimeout
    @srv.HttpError::IoError(msg) => raise @srv.HttpError::IoError(msg)
    err =>
      if @exec.is_being_cancelled() {
        raise @srv.HttpError::Closed
      } else {
        raise @srv.HttpError::IoError(err.to_string())
      }
  }
}

///|
#inline
fn is_ows(b : Byte) -> Bool {
  b == b' ' || b == b'\t'
}

///|
fn parse_ascii_uint32_digits(
  buf : @buf.ReadBuf,
  off : Int32,
  len : Int32,
) -> Int32? {
  if len <= 0 {
    return None
  }
  let mut acc = 0
  for i in 0..<len {
    let c = buf[off + i].to_int()
    if c < 48 || c > 57 {
      return None
    }
    let d = c - 48
    if acc > (0x7FFF_FFFF - d) / 10 {
      return None
    }
    acc = acc * 10 + d
  }
  Some(acc)
}

///|
fn parse_hex_bytes(raw : BytesView) -> Int32? {
  let mut e = raw.length()
  while e > 0 && is_ows(raw.unsafe_get(e - 1)) {
    e -= 1
  }
  if e <= 0 {
    return None
  }
  let mut acc = 0
  for i in 0..<e {
    let c = raw.unsafe_get(i).to_int()
    let d = if c >= 48 && c <= 57 {
      c - 48
    } else if c >= 97 && c <= 102 {
      c - 87
    } else if c >= 65 && c <= 70 {
      c - 55
    } else {
      return None
    }
    if acc > (0x7FFF_FFFF - d) / 16 {
      return None
    }
    acc = acc * 16 + d
  }
  Some(acc)
}

///|
#inline
fn H1Reader::slice_str(
  self : H1Reader,
  off : Int32,
  len : Int32,
  all_ascii : Bool,
) -> String {
  if len <= 0 {
    ""
  } else if all_ascii {
    self.buf.ascii_to_string(off, len)
  } else {
    @utf8.decode_lossy(self.buf.bytes_view(off, len))
  }
}

///|
fn H1Reader::is_single_token_ci(
  self : H1Reader,
  off : Int32,
  len : Int32,
  lower_tok : Bytes,
) -> Bool {
  let mut s = off
  let mut e = off + len
  while s < e && is_ows(self.buf[s]) {
    s += 1
  }
  while e > s && is_ows(self.buf[e - 1]) {
    e -= 1
  }
  self.buf.equals_ascii_ignore_case(s, e - s, lower_tok)
}

///|
fn H1Reader::has_token_ci(
  self : H1Reader,
  off : Int32,
  len : Int32,
  lower_tok : Bytes,
) -> Bool {
  let end = off + len
  let mut pos = off
  while pos < end {
    let comma = match self.buf.find_byte_in(pos, end, b',') {
      Some(idx) => idx
      None => end
    }
    let mut s = pos
    let mut e = comma
    while s < e && is_ows(self.buf[s]) {
      s += 1
    }
    while e > s && is_ows(self.buf[e - 1]) {
      e -= 1
    }
    if e - s == lower_tok.length() &&
      self.buf.equals_ascii_ignore_case(s, e - s, lower_tok) {
      return true
    }
    pos = comma + 1
  }
  false
}

///|
async fn H1Reader::read_head(
  self : H1Reader,
  cfg : H1Config,
) -> ParsedHead? raise @srv.HttpError {
  while self.buf.is_empty() {
    if !self.fill_raw(false, true) {
      return None
    }
  }

  let head_end = match self.buf.find_crlf2(0) {
    Some(idx) => {
      if idx + 4 > cfg.max_head_len {
        raise @srv.HttpError::BadRequest("request head too large")
      }
      idx
    }
    None => {
      if self.buf.length() > cfg.max_head_len {
        raise @srv.HttpError::BadRequest("request head too large")
      }
      let deadline = if cfg.head_timeout_ms > 0 {
        @time.recent_ms() + cfg.head_timeout_ms.to_int64()
      } else {
        0L
      }
      let mut found = -1
      for ;; {
        let prev_len = self.buf.length()
        let tmo = if cfg.head_timeout_ms <= 0 {
          0
        } else {
          let left = (deadline - @time.recent_ms()).to_int()
          if left <= 0 {
            raise @srv.HttpError::HeadTimeout
          }
          left
        }
        if !self.fill_with_timeout(tmo, true) {
          if self.buf.is_empty() {
            return None
          } else {
            raise @srv.HttpError::BadRequest("truncated request line")
          }
        }
        let scan_from = if prev_len >= 3 { prev_len - 3 } else { 0 }
        match self.buf.find_crlf2(scan_from) {
          Some(idx) => {
            if idx + 4 > cfg.max_head_len {
              raise @srv.HttpError::BadRequest("request head too large")
            }
            found = idx
            break
          }
          None =>
            if self.buf.length() > cfg.max_head_len {
              raise @srv.HttpError::BadRequest("request head too large")
            }
        }
      }
      found
    }
  }

  let all_ascii = self.buf.is_all_ascii(0, head_end)
  if !all_ascii {
    let _ = @utf8.decode(self.buf.bytes_view(0, head_end)) catch {
      _ => raise @srv.HttpError::BadRequest("invalid utf-8 in request head")
    }
  }

  let req_end = match self.buf.find_crlf_in(0, head_end) {
    Some(idx) => idx
    None => head_end
  }
  if self.buf.has_bad_ctl(0, req_end, allow_tab=false) {
    raise @srv.HttpError::BadRequest("control character in request line")
  }
  let sp1 = match self.buf.find_byte_in(0, req_end, b' ') {
    Some(i) if i > 0 => i
    _ => raise @srv.HttpError::BadRequest("malformed request line")
  }
  if !@base.is_token_bytes(self.buf.bytes_view(0, sp1)) {
    raise @srv.HttpError::BadRequest("invalid method token")
  }
  let sp2 = match self.buf.find_byte_in(sp1 + 1, req_end, b' ') {
    Some(i) if i > sp1 + 1 => i
    _ => raise @srv.HttpError::BadRequest("malformed request target")
  }
  for i in (sp1 + 1)..<sp2 {
    let b = self.buf[i]
    if b <= b' ' || b == b'\x7f' {
      raise @srv.HttpError::BadRequest("invalid character in request target")
    }
  }
  let ver_off = sp2 + 1
  let ver_len = req_end - ver_off
  if ver_len != 8 ||
    self.buf[ver_off] != b'H' ||
    self.buf[ver_off + 1] != b'T' ||
    self.buf[ver_off + 2] != b'T' ||
    self.buf[ver_off + 3] != b'P' ||
    self.buf[ver_off + 4] != b'/' ||
    self.buf[ver_off + 5] != b'1' ||
    self.buf[ver_off + 6] != b'.' ||
    (self.buf[ver_off + 7] != b'1' && self.buf[ver_off + 7] != b'0') {
    raise @srv.HttpError::BadRequest("unsupported http version")
  }
  let is_http10 = self.buf[ver_off + 7] == b'0'
  let meth = @base.Method::parse_bytes(self.buf.bytes_view(0, sp1))
  let (path, query) = match self.buf.find_byte_in(sp1 + 1, sp2, b'?') {
    Some(qi) =>
      (
        self.slice_str(sp1 + 1, qi - sp1 - 1, all_ascii),
        self.slice_str(qi + 1, sp2 - qi - 1, all_ascii),
      )
    None => (self.slice_str(sp1 + 1, sp2 - sp1 - 1, all_ascii), "")
  }

  let headers = @base.Headers::with_capacity(8)
  let mut header_cnt = 0
  let mut has_host = false
  let mut host = ""
  let mut has_te = false
  let mut has_cl = false
  let mut cl_val = 0
  let mut conn_close = false
  let mut conn_keep_alive = false
  let mut expect_continue = false
  let mut expect_failed = false

  let mut line_start = req_end + 2
  while line_start < head_end {
    let line_end = match self.buf.find_crlf_in(line_start, head_end) {
      Some(idx) => idx
      None => head_end
    }
    header_cnt += 1
    if header_cnt > cfg.max_header_cnt {
      raise @srv.HttpError::BadRequest("too many headers")
    }
    let colon = match self.buf.find_byte_in(line_start, line_end, b':') {
      Some(i) if i > line_start => i
      _ => raise @srv.HttpError::BadRequest("malformed header field")
    }
    let name_len = colon - line_start
    if !@base.is_token_bytes(self.buf.bytes_view(line_start, name_len)) {
      raise @srv.HttpError::BadRequest("invalid header name")
    }
    let mut vs = colon + 1
    let mut ve = line_end
    while vs < ve && is_ows(self.buf[vs]) {
      vs += 1
    }
    while ve > vs && is_ows(self.buf[ve - 1]) {
      ve -= 1
    }
    let vlen = ve - vs
    let val_ascii = if all_ascii && vlen < 16 {
      for i in vs..<ve {
        let b = self.buf[i]
        if (b < b' ' && b != b'\t') || b == b'\x7f' {
          raise @srv.HttpError::BadRequest("invalid header value")
        }
      }
      true
    } else {
      let val_scan = self.buf.scan_field_value(vs, vlen)
      if val_scan.bad_ctl {
        raise @srv.HttpError::BadRequest("invalid header value")
      }
      !val_scan.non_ascii
    }
    let c0 = self.buf[line_start].to_int() | 0x20
    match name_len {
      4 if c0 == 104 &&
        self.buf.equals_ascii_ignore_case(line_start, 4, b"host") => {
        if has_host {
          raise @srv.HttpError::BadRequest("duplicate host header")
        }
        has_host = true
        host = self.slice_str(vs, vlen, val_ascii)
        headers.append("Host", host)
      }
      6 =>
        if c0 == 97 &&
          self.buf.equals_ascii_ignore_case(line_start, 6, b"accept") {
          headers.append("Accept", self.slice_str(vs, vlen, val_ascii))
        } else if c0 == 99 &&
          self.buf.equals_ascii_ignore_case(line_start, 6, b"cookie") {
          headers.append("Cookie", self.slice_str(vs, vlen, val_ascii))
        } else if c0 == 111 &&
          self.buf.equals_ascii_ignore_case(line_start, 6, b"origin") {
          headers.append("Origin", self.slice_str(vs, vlen, val_ascii))
        } else if c0 == 101 &&
          self.buf.equals_ascii_ignore_case(line_start, 6, b"expect") {
          let val_str = self.slice_str(vs, vlen, val_ascii)
          if !is_http10 && vlen > 0 {
            if self.is_single_token_ci(vs, vlen, b"100-continue") {
              expect_continue = true
            } else {
              expect_failed = true
            }
          }
          headers.append("Expect", val_str)
        } else {
          headers.append(
            self.slice_str(line_start, 6, true),
            self.slice_str(vs, vlen, val_ascii),
          )
        }
      7 if c0 == 114 &&
        self.buf.equals_ascii_ignore_case(line_start, 7, b"referer") =>
        headers.append("Referer", self.slice_str(vs, vlen, val_ascii))
      10 =>
        if c0 == 99 &&
          self.buf.equals_ascii_ignore_case(line_start, 10, b"connection") {
          if self.has_token_ci(vs, vlen, b"close") {
            conn_close = true
          }
          if is_http10 && self.has_token_ci(vs, vlen, b"keep-alive") {
            conn_keep_alive = true
          }
          headers.append("Connection", self.slice_str(vs, vlen, val_ascii))
        } else if c0 == 117 &&
          self.buf.equals_ascii_ignore_case(line_start, 10, b"user-agent") {
          headers.append("User-Agent", self.slice_str(vs, vlen, val_ascii))
        } else {
          headers.append(
            self.slice_str(line_start, 10, true),
            self.slice_str(vs, vlen, val_ascii),
          )
        }
      12 =>
        if c0 == 99 &&
          self.buf.equals_ascii_ignore_case(line_start, 12, b"content-type") {
          headers.append("Content-Type", self.slice_str(vs, vlen, val_ascii))
        } else if c0 == 120 &&
          self.buf.equals_ascii_ignore_case(line_start, 12, b"x-request-id") {
          headers.append("X-Request-Id", self.slice_str(vs, vlen, val_ascii))
        } else {
          headers.append(
            self.slice_str(line_start, 12, true),
            self.slice_str(vs, vlen, val_ascii),
          )
        }
      13 =>
        if c0 == 97 &&
          self.buf.equals_ascii_ignore_case(line_start, 13, b"authorization") {
          headers.append("Authorization", self.slice_str(vs, vlen, val_ascii))
        } else if c0 == 99 &&
          self.buf.equals_ascii_ignore_case(line_start, 13, b"cache-control") {
          headers.append("Cache-Control", self.slice_str(vs, vlen, val_ascii))
        } else if c0 == 105 &&
          self.buf.equals_ascii_ignore_case(line_start, 13, b"if-none-match") {
          headers.append("If-None-Match", self.slice_str(vs, vlen, val_ascii))
        } else {
          headers.append(
            self.slice_str(line_start, 13, true),
            self.slice_str(vs, vlen, val_ascii),
          )
        }
      14 if c0 == 99 &&
        self.buf.equals_ascii_ignore_case(line_start, 14, b"content-length") => {
        let parsed = match parse_ascii_uint32_digits(self.buf, vs, vlen) {
          Some(v) => v
          None => raise @srv.HttpError::BadRequest("invalid content-length")
        }
        if has_cl {
          if parsed != cl_val {
            raise @srv.HttpError::BadRequest("conflicting content-length")
          }
        } else {
          has_cl = true
          cl_val = parsed
        }
        headers.append("Content-Length", self.slice_str(vs, vlen, val_ascii))
      }
      15 =>
        if c0 == 97 &&
          (self.buf[line_start + 7].to_int() | 0x20) == 101 &&
          self.buf.equals_ascii_ignore_case(line_start, 15, b"accept-encoding") {
          headers.append("Accept-Encoding", self.slice_str(vs, vlen, val_ascii))
        } else if c0 == 97 &&
          self.buf.equals_ascii_ignore_case(line_start, 15, b"accept-language") {
          headers.append("Accept-Language", self.slice_str(vs, vlen, val_ascii))
        } else if c0 == 120 &&
          self.buf.equals_ascii_ignore_case(line_start, 15, b"x-forwarded-for") {
          headers.append("X-Forwarded-For", self.slice_str(vs, vlen, val_ascii))
        } else {
          headers.append(
            self.slice_str(line_start, 15, true),
            self.slice_str(vs, vlen, val_ascii),
          )
        }
      17 =>
        if c0 == 116 &&
          self.buf.equals_ascii_ignore_case(
            line_start, 17, b"transfer-encoding",
          ) {
          if is_http10 {
            raise @srv.HttpError::BadRequest("transfer-encoding on HTTP/1.0")
          }
          if has_te {
            raise @srv.HttpError::BadRequest("duplicate transfer-encoding")
          }
          has_te = true
          if !self.is_single_token_ci(vs, vlen, b"chunked") {
            raise @srv.HttpError::BadRequest("unsupported transfer-encoding")
          }
          headers.append(
            "Transfer-Encoding",
            self.slice_str(vs, vlen, val_ascii),
          )
        } else if c0 == 120 &&
          self.buf.equals_ascii_ignore_case(
            line_start, 17, b"x-forwarded-proto",
          ) {
          headers.append(
            "X-Forwarded-Proto",
            self.slice_str(vs, vlen, val_ascii),
          )
        } else if c0 == 105 &&
          self.buf.equals_ascii_ignore_case(
            line_start, 17, b"if-modified-since",
          ) {
          headers.append(
            "If-Modified-Since",
            self.slice_str(vs, vlen, val_ascii),
          )
        } else {
          headers.append(
            self.slice_str(line_start, 17, true),
            self.slice_str(vs, vlen, val_ascii),
          )
        }
      25 if c0 == 117 &&
        self.buf.equals_ascii_ignore_case(
          line_start, 25, b"upgrade-insecure-requests",
        ) =>
        headers.append(
          "Upgrade-Insecure-Requests",
          self.slice_str(vs, vlen, val_ascii),
        )
      _ =>
        headers.append(
          self.slice_str(line_start, name_len, true),
          self.slice_str(vs, vlen, val_ascii),
        )
    }
    line_start = line_end + 2
  }

  self.buf.consume(head_end + 4)

  if !is_http10 && !has_host {
    raise @srv.HttpError::BadRequest("missing host header")
  }
  if has_te && has_cl {
    raise @srv.HttpError::BadRequest(
      "conflicting transfer-encoding and content-length",
    )
  }
  let body_kind = if has_te {
    BodyKind::Chunked
  } else if has_cl {
    if cl_val > cfg.max_body_len {
      raise @srv.HttpError::BodyTooLarge(cfg.max_body_len)
    }
    if cl_val == 0 {
      Empty
    } else {
      Fixed(cl_val)
    }
  } else {
    Empty
  }

  let keep_alive = if !cfg.keep_alive {
    false
  } else if is_http10 {
    conn_keep_alive
  } else {
    !conn_close
  }
  Some({
    meth,
    path,
    query,
    host,
    headers,
    keep_alive,
    expect_continue,
    expect_failed,
    body_kind,
  })
}

///|
priv struct EmptyBodyReader {}

///|
impl @srv.BodyReader for EmptyBodyReader with fn read_chunk(_self) {
  None
}

///|
impl @srv.BodyReader for EmptyBodyReader with fn read_all(_self, max_len~) {
  if max_len < 0 {
    raise @srv.HttpError::BodyTooLarge(max_len)
  }
  b""
}

///|
let empty_body_reader : &@srv.BodyReader = (
    EmptyBodyReader::{ } : EmptyBodyReader)
  as &@srv.BodyReader

///|
priv struct H1BodyReader {
  reader : H1Reader
  kind : BodyKind
  max_body_len : Int32
  max_head_len : Int32
  max_header_cnt : Int32
  head_timeout_ms : Int32
  mut pending_continue : Bool
  mut fixed_rem : Int32
  mut chunk_rem : Int32
  mut total_read : Int32
  mut done : Bool
}

///|
fn H1BodyReader::new(
  reader : H1Reader,
  kind : BodyKind,
  cfg : H1Config,
  expect_continue : Bool,
) -> H1BodyReader {
  let fixed_rem = match kind {
    Fixed(n) => n
    _ => 0
  }
  let done = kind is Empty
  {
    reader,
    kind,
    max_body_len: cfg.max_body_len,
    max_head_len: cfg.max_head_len,
    max_header_cnt: cfg.max_header_cnt,
    head_timeout_ms: cfg.head_timeout_ms,
    pending_continue: expect_continue && !done,
    fixed_rem,
    chunk_rem: 0,
    total_read: 0,
    done,
  }
}

///|
async fn H1BodyReader::maybe_send_continue(
  self : H1BodyReader,
) -> Unit raise @srv.HttpError {
  if self.pending_continue {
    self.pending_continue = false
    self.reader.transport.write(b"HTTP/1.1 100 Continue\r\n\r\n") catch {
      err => raise @srv.HttpError::IoError(err.message())
    }
  }
}

///|
fn H1BodyReader::account_bytes(
  self : H1BodyReader,
  n : Int32,
) -> Unit raise @srv.HttpError {
  if n > self.max_body_len - self.total_read {
    raise @srv.HttpError::BodyTooLarge(self.max_body_len)
  }
  self.total_read += n
}

///|
fn H1BodyReader::take_from_buf(
  self : H1BodyReader,
  take : Int32,
) -> Bytes raise @srv.HttpError {
  self.account_bytes(take)
  let out = self.reader.buf.slice_bytes(0, take)
  self.reader.buf.consume(take)
  out
}

///|
fn H1BodyReader::can_drain_cheaply(
  self : H1BodyReader,
  max_drain : Int32,
) -> Bool {
  self.done || (self.kind is Fixed(_) && self.fixed_rem <= max_drain)
}

///|
async fn H1Reader::read_crlf_line_end(
  self : H1Reader,
  max_len : Int32,
  deadline : Int64,
  has_deadline : Bool,
  too_large_msg : String,
  eof_msg : String,
) -> Int32 raise @srv.HttpError {
  let mut scan = 0
  for ;; {
    match self.buf.find_crlf(scan) {
      Some(idx) => {
        if idx > max_len {
          raise @srv.HttpError::BadRequest(too_large_msg)
        }
        if self.buf.has_bad_ctl(0, idx, allow_tab=true) {
          raise @srv.HttpError::BadRequest("invalid control byte in chunk line")
        }
        return idx
      }
      None => {
        let len = self.buf.length()
        if len > max_len &&
          !(len > 0 && len - 1 == max_len && self.buf[len - 1] == b'\r') {
          raise @srv.HttpError::BadRequest(too_large_msg)
        }
        scan = if len > 0 { len - 1 } else { 0 }
        let ok = if has_deadline {
          let left = (deadline - @time.recent_ms()).to_int()
          if left <= 0 {
            raise @srv.HttpError::ReadTimeout
          }
          self.fill_with_timeout(left, false)
        } else {
          self.fill_raw(false, false)
        }
        if !ok {
          raise @srv.HttpError::BadRequest(eof_msg)
        }
      }
    }
  }
}

///|
/// Copy into an owned piece only when the application requests a piece.
/// Aggregation and draining consume directly from the connection read window.
priv enum ChunkTarget {
  Piece
  Collect(@buf.ByteBuf)
  Drain
}

///|
async fn H1BodyReader::read_chunked_piece(
  self : H1BodyReader,
  target : ChunkTarget,
  budget : Int32,
) -> Bytes? raise @srv.HttpError {
  if self.done {
    return None
  }
  self.maybe_send_continue()
  let start = self.total_read
  for ;; {
    if self.chunk_rem == 0 {
      let line_end = self.reader.read_crlf_line_end(
        4096, 0L, false, "chunk size line too large", "truncated chunk size",
      )
      let hex_end = match self.reader.buf.find_byte_in(0, line_end, b';') {
        Some(idx) => idx
        None => line_end
      }
      let sz = match parse_hex_bytes(self.reader.buf.bytes_view(0, hex_end)) {
        Some(v) => v
        None => raise @srv.HttpError::BadRequest("invalid chunk size")
      }
      self.reader.buf.consume(line_end + 2)
      if sz == 0 {
        let tr_deadline = if self.head_timeout_ms > 0 {
          @time.recent_ms() + self.head_timeout_ms.to_int64()
        } else {
          0L
        }
        let mut rem_tr = self.max_head_len
        let mut tr_cnt = 0
        for ;; {
          let tr_end = self.reader.read_crlf_line_end(
            rem_tr,
            tr_deadline,
            self.head_timeout_ms > 0,
            "chunk trailer too large",
            "truncated chunk trailer",
          )
          self.reader.buf.consume(tr_end + 2)
          rem_tr -= tr_end + 2
          if tr_end == 0 {
            break
          }
          tr_cnt += 1
          if tr_cnt > self.max_header_cnt {
            raise @srv.HttpError::BadRequest("too many chunk trailers")
          }
        }
        self.done = true
        return None
      }
      self.chunk_rem = sz
    }
    if self.chunk_rem > self.max_body_len - self.total_read {
      raise @srv.HttpError::BodyTooLarge(self.max_body_len)
    }
    if self.chunk_rem > budget - (self.total_read - start) {
      raise @srv.HttpError::BodyTooLarge(budget)
    }
    if self.reader.buf.is_empty() {
      if !self.reader.fill_raw(false, false) {
        raise @srv.HttpError::BadRequest("unexpected eof inside chunk")
      }
    }
    let avail = self.reader.buf.length()
    let take = if avail < self.chunk_rem { avail } else { self.chunk_rem }
    let out = match target {
      Piece => self.reader.buf.slice_bytes(0, take)
      Collect(buf) => {
        buf.write_bytesview(self.reader.buf.bytes_view(0, take))
        b""
      }
      Drain => b""
    }
    self.reader.buf.consume(take)
    self.total_read += take
    self.chunk_rem -= take
    if self.chunk_rem == 0 {
      while self.reader.buf.length() < 2 {
        if !self.reader.fill_raw(false, false) {
          raise @srv.HttpError::BadRequest("missing chunk crlf")
        }
      }
      if self.reader.buf[0] != b'\r' || self.reader.buf[1] != b'\n' {
        raise @srv.HttpError::BadRequest("invalid chunk terminator")
      }
      self.reader.buf.consume(2)
    }
    if target is Piece {
      return Some(out)
    }
  }
}

///|
impl @srv.BodyReader for H1BodyReader with fn read_chunk(self) {
  if self.done {
    return None
  }
  match self.kind {
    Empty => {
      self.done = true
      None
    }
    Fixed(_) => {
      if self.fixed_rem <= 0 {
        self.done = true
        return None
      }
      self.maybe_send_continue()
      if self.reader.buf.is_empty() {
        if !self.reader.fill_raw(false, false) {
          raise @srv.HttpError::BadRequest("unexpected eof in request body")
        }
      }
      let avail = self.reader.buf.length()
      let take = if avail < self.fixed_rem { avail } else { self.fixed_rem }
      let out = self.take_from_buf(take)
      self.fixed_rem -= take
      if self.fixed_rem == 0 {
        self.done = true
      }
      Some(out)
    }
    Chunked => self.read_chunked_piece(Piece, self.max_body_len)
  }
}

///|
impl @srv.BodyReader for H1BodyReader with fn read_all(self, max_len~) {
  if self.done {
    return b""
  }
  let rem_cfg = self.max_body_len - self.total_read
  if rem_cfg < 0 {
    raise @srv.HttpError::BodyTooLarge(self.max_body_len)
  }
  if max_len < 0 {
    raise @srv.HttpError::BodyTooLarge(max_len)
  }
  let budget = if max_len < rem_cfg { max_len } else { rem_cfg }
  if self.kind is Fixed(_) {
    let need = self.fixed_rem
    if need > budget {
      raise @srv.HttpError::BodyTooLarge(
        if need > rem_cfg {
          self.max_body_len
        } else {
          max_len
        },
      )
    }
    if need <= 0 {
      self.done = true
      return b""
    }
    self.maybe_send_continue()
    if self.reader.buf.length() >= need {
      let out = self.reader.buf.slice_bytes(0, need)
      self.reader.buf.consume(need)
      self.total_read += need
      self.fixed_rem = 0
      self.done = true
      return out
    }
    let init_cap = if need < 65536 { need } else { 65536 }
    let acc = @buf.ByteBuf::ByteBuf(capacity=init_cap)
    while acc.length() < need {
      if self.reader.buf.is_empty() {
        if !self.reader.fill_raw(false, false) {
          raise @srv.HttpError::BadRequest("unexpected eof in request body")
        }
      }
      let avail = self.reader.buf.length()
      let rem = need - acc.length()
      let take = if avail < rem { avail } else { rem }
      acc.write_bytesview(self.reader.buf.bytes_view(0, take))
      self.reader.buf.consume(take)
    }
    self.total_read += need
    self.fixed_rem = 0
    self.done = true
    return acc.to_bytes()
  }
  let buf = @buf.ByteBuf::ByteBuf(capacity=budget.min(4096))
  ignore(self.read_chunked_piece(Collect(buf), budget))
  buf.to_bytes()
}

///|
async fn H1BodyReader::drain_unread(
  self : H1BodyReader,
  max_drain : Int32,
) -> Bool {
  if self.done {
    return true
  }
  if self.kind is Chunked {
    ignore(
      self.read_chunked_piece(Drain, max_drain) catch {
        _ => return false
      },
    )
    return true
  }
  if self.kind is Fixed(_) && self.fixed_rem > max_drain {
    return false
  }
  while self.fixed_rem > 0 {
    if self.reader.buf.is_empty() {
      guard (self.reader.fill_raw(false, false) catch { _ => false }) else {
        return false
      }
    }
    let n = self.fixed_rem.min(self.reader.buf.length())
    self.reader.buf.consume(n)
    self.fixed_rem -= n
    self.total_read += n
  }
  self.done = true
  true
}
