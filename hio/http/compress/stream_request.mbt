///|
/// The layer owns the decoder lease. EOF, cancellation and an early
/// response all revoke it before another request can borrow the decoder.
priv struct ZstdBody {
  source : &@srv.BodyReader
  layer : CompressLayer
  mut decoder : @zstd.StreamDecompressor?
  mut received : Int32
  mut output_limit : Int32
  mut closed : Bool
  mut eof : Bool
}

///|
fn ZstdBody::release(self : ZstdBody) -> Unit {
  self.closed = true
  if self.decoder is Some(d) {
    self.decoder = None
    let pool = self.layer.pool
    if pool.stream_decomp.length() < pool.max_idle {
      pool.stream_decomp.push(d)
    }
  }
}

///|
impl @srv.BodyReader for ZstdBody with fn read_chunk(self) {
  if self.eof {
    return None
  }
  errdefer self.release()
  let limit = self.layer.cfg.max_req_body_len
  for ;; {
    guard !self.closed else { raise Closed }
    let chunk = self.source.read_chunk()
    // Never retain a decoder across an await. The handler may have ended.
    guard !self.closed else { raise Closed }
    guard chunk is Some(input) else {
      guard self.decoder is Some(d) else {
        raise BadRequest("empty zstd request body")
      }
      d.finish() catch {
        _ => raise BadRequest("incomplete zstd request body")
      }
      self.eof = true
      self.release()
      return None
    }
    if input.is_empty() {
      continue
    }
    guard input.length() <= limit - self.received else {
      raise BodyTooLarge(limit)
    }
    self.received += input.length()
    let decoder = match self.decoder {
      Some(d) => d
      None => {
        let d = self.layer.pool.take_stream_decomp(
          self.layer.cfg.effective_max_req_window_log(),
          self.output_limit,
        ) catch {
          _ => raise IoError("decompressor init failed")
        }
        self.decoder = Some(d)
        d
      }
    }
    let out = decoder.push(input) catch {
      OutputTooLarge(_) => raise BodyTooLarge(self.output_limit)
      _ => raise BadRequest("invalid zstd request body")
    }
    if !out.is_empty() {
      return Some(out)
    }
  }
}

///|
impl @srv.BodyReader for ZstdBody with fn read_all(self, max_len~) {
  errdefer self.release()
  // Bound native output before the first push, even for a single large frame.
  if self.decoder is None && max_len >= 0 && max_len < self.output_limit {
    self.output_limit = max_len
  }
  @srv.collect_body(self, max_len~)
}
