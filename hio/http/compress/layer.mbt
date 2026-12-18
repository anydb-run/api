///|
/// `@srv.Layer` middleware performing bounded request decompression (`Content-Encoding: zstd`)
/// and Chrome/RFC 9659-compliant response compression (`window_log <= 23`).
pub struct CompressLayer {
  priv cfg : CompressConfig
  priv pool : CodecPool
}

///|
/// Creates a `CompressLayer` with reusable compressor context pools.
pub fn CompressLayer::CompressLayer(
  cfg~ : CompressConfig = CompressConfig::default(),
) -> CompressLayer {
  { cfg, pool: CodecPool::new(), }
}

///|
pub impl @srv.Layer for CompressLayer with fn wrap(self, inner) {
  let layer = self
  @srv.FnService(async fn(req, sink) {
    if !layer.cfg.enabled {
      inner.handle(req, sink)
      return
    }
    let count = if layer.cfg.req_decompress {
      guard scan_codings(req.headers, layer.cfg.max_req_layers, None) is Some(n) else {
        @srv.send_text(sink, 415, "unsupported content-encoding")
        return
      }
      n
    } else {
      0
    }
    let mut reader : ZstdBody? = None
    defer (if reader is Some(r) { r.release() })
    let eff_req = if count == 0 {
      req
    } else if count == 1 && layer.cfg.stream_req_decompress {
      let r = ZstdBody::{
        source: req.body,
        layer,
        decoder: None,
        received: 0,
        output_limit: layer.cfg.max_req_body_len,
        closed: false,
        eof: false,
      }
      reader = Some(r)
      decoded_request(req, r, None)
    } else {
      layer.decode_buffered(req, count) catch {
        DecodeError(status, reason) => {
          @srv.send_text(sink, status, reason)
          return
        }
      }
    }
    let csink = CompressSink::{
      inner: sink,
      meth: eff_req.meth,
      choice: negotiate(eff_req.headers),
      cfg: layer.cfg,
      pool: layer.pool,
      state: Initial,
    }
    defer (if csink.state is Streaming(sc) {
      csink.state = Finished
      layer.pool.put_stream(sc)
    })
    inner.handle(eff_req, csink) catch {
      @srv.HttpError::BodyTooLarge(_) if reader is Some(_) &&
        csink.state is Initial => {
        @srv.send_text(
          sink,
          @base.STATUS_PAYLOAD_TOO_LARGE,
          "request body exceeds limit",
        )
        return
      }
      @srv.HttpError::BadRequest(_) if reader is Some(_) &&
        csink.state is Initial => {
        @srv.send_text(
          sink,
          @base.STATUS_BAD_REQUEST,
          "invalid zstd request body",
        )
        return
      }
      err => raise err
    }
    // Finish the zstd frame before the protocol sink auto-finishes.
    if csink.state is Streaming(_) && !sink.is_closed() {
      @srv.RespSink::finish(csink)
    }
  })
}
