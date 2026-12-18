///|
/// The loopback control routes and the refresh task share one worker.
priv struct Rotation {
  mut pending : @tls.CertBundle?
}

///|
impl @tls.CertLoader for Rotation with fn load(self, _, _current) {
  let next = self.pending
  self.pending = None
  next
}

///|
priv struct Names {
  first : @tls.CertBundle
  second : @tls.CertBundle
}

///|
impl @tls.CertLoader for Names with fn load(self, host, _) {
  match host {
    "a.example.test" | "wrong.example.test" => Some(self.first)
    "b.example.test" => Some(self.second)
    _ => None
  }
}

///|
fn test_identity(tag : String, host : String) -> @tls.CertBundle raise {
  let cert = "_build/\{tag}.pem"
  let key = "_build/\{tag}.key"
  guard @tls.generate_test_cert_pem(cert, key, common_name=host) else {
    fail("SNI fixture")
  }
  @tls.CertBundle::files(cert, key)
}

///|
/// Byte views with a non-zero offset exercise the native write path.
fn binary_stream(
  size : Int32,
  count : Int32,
) -> async (@srv.Request, &@srv.RespSink) -> Unit {
  let block = Bytes::make(size + 2, b'\xff')
  (_, sink) => {
    let headers = @base.Headers()
    headers.set("Content-Type", "application/octet-stream")
    sink.send_head(200, headers)
    for _ in 0..<count {
      if !sink.write_chunk(block[1:size + 1]) {
        break
      }
    }
  }
}

///|
/// Loopback-only HTTP/1.1, HTTP/2 and HTTP/3 interoperability fixture.
fn main {
  let args = @env.args()
  let cert = "_build/hio-interop_cert.pem"
  let key = "_build/hio-interop_key.pem"
  guard @tls.generate_test_cert_pem(cert, key) else { fail("test TLS") }
  let data = Bytes::make(8192, b'a')
  let frames = Array::make(8192, Bytes::make(128, b'\xff'))
  let app = @srv.Router()
    .get("/batched", (_, sink) => {
      let headers = @base.Headers()
      headers.set("Content-Type", "application/octet-stream")
      sink.send_head(200, headers)
      ignore(@srv.write_frames(sink, frames[:]))
    })
    .get("/", (_, sink) => @srv.send_bytes(sink, 200, "text/plain", data))
    .get("/small", binary_stream(128, 8192))
    .get("/binary", binary_stream(65536, 256))
    .get("/stream", (_, sink) => {
      sink.send_head(200, @base.Headers())
      for _ in 0..<24 {
        if !sink.write_chunk(data) {
          break
        }
      }
    })
    .post("/duplex", (req, sink) => {
      let headers = @base.Headers()
      headers.set("Content-Type", "application/octet-stream")
      sink.send_head(200, headers)
      while req.body.read_chunk() is Some(chunk) {
        if !sink.write_chunk(chunk) {
          break
        }
      }
    })
    .post("/echo", (req, sink) => {
      @srv.send_bytes(
        sink,
        200,
        "application/octet-stream",
        req.body.read_all(max_len=1048576),
      )
    })
  let defaults = @native.ServerConfig::default()
  let certificates = if args.contains("--sni") {
    @tls.ServerTls::new(Names::{
      first: test_identity("sni-a", "a.example.test"),
      second: test_identity("sni-b", "b.example.test"),
    })
  } else if args.contains("--rotate") {
    guard !args.contains("--plain") && !args.contains("--workers") else {
      fail("--rotate requires TLS and one worker")
    }
    let next_cert = "_build/hio-rotate_cert.pem"
    let next_key = "_build/hio-rotate_key.pem"
    guard @tls.generate_test_cert_pem(next_cert, next_key) else {
      fail("rotation TLS")
    }
    let loader = Rotation::{ pending: Some(@tls.CertBundle::files(cert, key)), }
    ignore(
      app
      .post("/rotate", (_, sink) => {
        loader.pending = Some(@tls.CertBundle::files(next_cert, next_key))
        @srv.send_text(sink, 202, "rotation queued")
      })
      .post("/mismatch", (_, sink) => {
        loader.pending = Some(@tls.CertBundle::files(next_cert, key))
        @srv.send_text(sink, 202, "mismatched key queued")
      }),
    )
    @tls.ServerTls::single(loader, refresh={
      ..@tls.CertRefresh::default(),
      renew_before_s: 4000000,
      check_interval_s: 1,
      retry_s: 1,
    })
  } else {
    @tls.ServerTls::files(cert, key)
  }
  let cfg : @native.ServerConfig = {
    ..defaults,
    compress: {
      ..defaults.compress,
      stream_req_decompress: args.contains("--stream-zstd"),
    },
    tls: if args.contains("--plain") {
      None
    } else {
      Some({ ..certificates, force_software_tls: args.contains("--software"), })
    },
    ready_file: Some("_build/hio-interop.port"),
  }
  if args.contains("--workers") {
    @native.serve_workers(
      "127.0.0.1",
      0,
      app,
      cfg~,
      workers=2,
      h3_port_base=15443,
    )
    return
  }
  let server = @native.Server(app, cfg~)
  @sys.run(() => {
    if args.contains("--tcp-only") || cfg.tls is None {
      server.serve("127.0.0.1", 0)
    } else {
      server.serve_h3("127.0.0.1", 0)
    }
  })
}
