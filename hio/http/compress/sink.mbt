///|
priv struct CompressSink {
  inner : &@srv.RespSink
  meth : @base.Method
  choice : Choice
  cfg : CompressConfig
  pool : CodecPool
  mut state : ResponseState
}

///|
/// The first write commits the representation for the entire response.
priv enum ResponseState {
  Initial
  Plain
  Streaming(@zstd.StreamCompressor)
  Finished
  Rejected
}

///|
priv enum Action {
  Pass
  Encode
  Reject
}

///|
/// Apply the same variant selection to streaming and buffered responses.
/// The size threshold is an optimization only when identity is acceptable.
fn CompressSink::select(
  self : CompressSink,
  status : Int32,
  headers : @base.Headers,
  len : Int32?,
) -> Action {
  let eligible = match classify(self.meth, status, headers) {
    Unmanaged => return Pass
    Negotiable => true
    IdentityOnly => false
  }
  if eligible || !self.choice.identity {
    ensure_vary_accept_encoding(headers)
  }
  if self.meth is Head {
    return Pass
  }
  if self.choice.zstd && eligible {
    if self.choice.identity && len is Some(n) && n < self.cfg.min_len {
      return Pass
    }
    return Encode
  }
  if self.choice.identity {
    Pass
  } else {
    Reject
  }
}

///|
fn set_zstd(headers : @base.Headers, len : Int32?) -> Unit {
  headers.remove("accept-ranges")
  headers.set("Content-Encoding", "zstd")
  weaken_strong_etag(headers)
  if len is Some(n) && !headers.has("transfer-encoding") {
    headers.set("Content-Length", n.to_string())
  } else {
    headers.remove("content-length")
  }
}

///|
async fn CompressSink::reject(self : CompressSink) -> Unit raise @srv.HttpError {
  self.state = Rejected
  let headers = @base.Headers()
  ensure_vary_accept_encoding(headers)
  @srv.send_empty(self.inner, 406, headers~)
}

///|
impl @srv.RespSink for CompressSink with fn send_head(self, status, headers) {
  guard self.state is Initial else { return }
  let len = headers.get("content-length").bind(v => @base.parse_dec_nonneg(v))
  match self.select(status, headers, len) {
    Pass => {
      self.state = Plain
      return self.inner.send_head(status, headers)
    }
    Reject => return self.reject()
    Encode => ()
  }
  let sc = self.pool.take_stream(
    self.cfg.effective_level(),
    self.cfg.effective_stream_window_log(),
  ) catch {
    e => raise IoError(e.message())
  }
  self.state = Streaming(sc)
  set_zstd(headers, None)
  self.inner.send_head(status, headers)
}

///|
impl @srv.RespSink for CompressSink with fn write_chunk(self, chunk) {
  if self.state is Initial {
    @srv.RespSink::send_head(self, @base.STATUS_OK, @base.Headers())
  }
  if self.state is Plain {
    return self.inner.write_chunk(chunk)
  }
  guard self.state is Streaming(sc) else { return false }
  if chunk.is_empty() {
    return !self.inner.is_closed()
  }
  let wire = sc.push_flush(chunk) catch { e => raise IoError(e.message()) }
  if wire.is_empty() {
    !self.inner.is_closed()
  } else {
    self.inner.write_chunk(wire)
  }
}

///|
impl @srv.RespSink for CompressSink with fn finish(self) {
  let previous = self.state
  if previous is Rejected || previous is Finished {
    return
  }
  self.state = Finished
  if previous is Streaming(sc) {
    let tail = {
      defer self.pool.put_stream(sc)
      sc.finish() catch {
        e => raise IoError(e.message())
      }
    }
    if !tail.is_empty() && !self.inner.write_chunk(tail) {
      raise Closed
    }
  }
  self.inner.finish()
}

///|
fn CompressSink::compress(
  self : CompressSink,
  body : BytesView,
) -> Bytes raise @zstd_core.ZstdError {
  let comp = self.pool.take_one_shot(
    self.cfg.effective_level(),
    self.cfg.effective_window_log(),
  )
  defer self.pool.put_one_shot(comp)
  comp.compress(body)
}

///|
impl @srv.RespSink for CompressSink with fn send_full(
  self,
  status,
  headers,
  body,
) {
  match self.state {
    Finished | Rejected => return
    Streaming(_) | Plain => {
      if !body.is_empty() && !@srv.RespSink::write_chunk(self, body) {
        raise Closed
      }
      return @srv.RespSink::finish(self)
    }
    Initial => self.state = Finished
  }
  match self.select(status, headers, Some(body.length())) {
    Pass => return self.inner.send_full(status, headers, body)
    Reject => return self.reject()
    Encode => ()
  }
  let compressed = self.compress(body) catch {
    e =>
      if self.choice.identity {
        return self.inner.send_full(status, headers, body)
      } else {
        raise IoError(e.message())
      }
  }
  if self.choice.identity && compressed.length() >= body.length() {
    self.inner.send_full(status, headers, body)
  } else {
    set_zstd(headers, Some(compressed.length()))
    self.inner.send_full(status, headers, compressed)
  }
}

///|
impl @srv.RespSink for CompressSink with fn is_closed(self) {
  self.state is Rejected || self.inner.is_closed()
}
