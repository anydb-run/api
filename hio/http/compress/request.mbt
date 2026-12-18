///|
priv suberror DecodeError {
  DecodeError(Int32, String)
}

///|
async fn CompressLayer::decode_buffered(
  self : CompressLayer,
  req : @srv.Request,
  count : Int32,
) -> @srv.Request raise DecodeError {
  let limit = self.cfg.max_req_body_len
  let mut body = req.body.read_all(max_len=limit) catch {
    BodyTooLarge(_) =>
      raise DecodeError(
        @base.STATUS_PAYLOAD_TOO_LARGE,
        "compressed request body too large",
      )
    _ =>
      raise DecodeError(
        @base.STATUS_BAD_REQUEST,
        "failed to read compressed request body",
      )
  }
  if body.is_empty() {
    raise DecodeError(@base.STATUS_BAD_REQUEST, "empty zstd request body")
  }
  let decoder = self.pool.take_decomp(
    self.cfg.effective_max_req_window_log(),
    limit,
  ) catch {
    _ =>
      raise DecodeError(@base.STATUS_INTERNAL_ERROR, "decompressor init failed")
  }
  defer self.pool.put_decomp(decoder)
  for _ in 0..<count {
    if body.is_empty() {
      raise DecodeError(@base.STATUS_BAD_REQUEST, "invalid zstd request body")
    }
    body = decoder.decompress(body) catch {
      OutputTooLarge(_) =>
        raise DecodeError(
          @base.STATUS_PAYLOAD_TOO_LARGE,
          "decompressed request body exceeds limit",
        )
      _ =>
        raise DecodeError(@base.STATUS_BAD_REQUEST, "invalid zstd request body")
    }
  }
  decoded_request(req, @srv.BytesBody(body), Some(body.length()))
}

///|
fn decoded_request(
  req : @srv.Request,
  body : &@srv.BodyReader,
  length : Int32?,
) -> @srv.Request {
  req.headers.remove("content-encoding")
  req.headers.remove("transfer-encoding")
  match length {
    Some(n) => req.headers.set("Content-Length", n.to_string())
    None => req.headers.remove("content-length")
  }
  req.with_body(body)
}
