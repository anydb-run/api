///|
fn make_test_headers() -> @base.Headers {
  @base.Headers::from_array([
    ("Host", "api.example.com"),
    ("User-Agent", "Mozilla/5.0"),
    ("Accept", "application/octet-stream"),
    ("Accept-Language", "zh-CN,zh;q=0.9"),
    ("Origin", "https://app.example.com"),
    (
      "Cookie", "a=1; b=two; theme=dark; lang=zh; i=abcdefghijklmnopqrstuv1234; sid=bob",
    ),
    ("X-Forwarded-For", "198.51.100.77, 10.0.0.1"),
    ("Content-Type", "application/octet-stream"),
    ("Content-Length", "64"),
    ("Connection", "keep-alive"),
  ])
}

///|
fn bench_headers_get_set(hdr : @base.Headers) -> Int32 {
  let mut acc = 0
  for _ in 0..<64 {
    if hdr.has("content-type") {
      acc += 1
    }
    if hdr.get("x-forwarded-for") is Some(v) {
      acc += v.length()
    }
    hdr.set("X-Request-Id", "req-42")
    hdr.remove("x-request-id")
  }
  acc
}

///|
fn bench_cookie_get_multi(hdr : @base.Headers) -> Int32 {
  let mut acc = 0
  for _ in 0..<64 {
    if @base.cookie_get(hdr, "i") is Some(v) {
      acc += v.length()
    }
  }
  acc
}

///|
fn make_router_16() -> &@srv.Service {
  let r = @srv.Router()
  for i in 0..<15 {
    let idx = i
    let _ = r.get("/r/\{idx}", (_req, sink) => {
      @srv.send_bytes(sink, @base.STATUS_OK, "text/plain", b"ok")
    })
  }
  let _ = r.put("/todo", (req, sink) => {
    let body = req.body.read_all(max_len=1024)
    @srv.send_bytes(sink, @base.STATUS_OK, "application/octet-stream", body)
  })
  r
  .layer(@mw.Cors().with_credential(true))
  .layer(@mw.RealIp().trusted())
  .layer(@mw.TraceLog())
}

///|
async fn bench_router_dispatch(
  svc : &@srv.Service,
  hdr : @base.Headers,
) -> Int32 {
  let mut acc = 0
  let payload = Bytes::make(64, b'\x41')
  for _ in 0..<16 {
    let sink = @srv.MemSink()
    let req = @srv.Request(
      Put,
      "/todo",
      host="api.example.com",
      headers=hdr,
      peer_ip="127.0.0.1",
      body=@srv.BytesBody(payload),
    )
    svc.handle(req, sink)
    acc += sink.status()
  }
  acc
}

///|
async fn drain_pipe_len(t : &@net.Transport) -> Int32 {
  let mut total = 0
  for ;; {
    match t.read() {
      Some(chunk) => total += chunk.length()
      None => break
    }
  }
  total
}

///|
async fn bench_h1_pipelined(svc : &@srv.Service, wire_req : Bytes) -> Int32 {
  let (client, server) = @net.mock_pipe()
  let (_, resp_len) = @exec.join2(
    () => @h1.serve_conn(server, "127.0.0.1", svc),
    () => {
      client.write(wire_req)
      let n = drain_pipe_len(client)
      client.close()
      n
    },
  )
  resp_len
}

///|
fn build_get_pipeline(n : Int32) -> Bytes {
  let one = "GET /r/14?v=1 HTTP/1.1\r\nHost: api.example.com\r\nAccept: */*\r\nUser-Agent: bench\r\n\r\n"
  let last = "GET /r/14?v=1 HTTP/1.1\r\nHost: api.example.com\r\nAccept: */*\r\nConnection: close\r\n\r\n"
  let sb = StringBuilder(capacity=one.length() * n)
  for i in 0..<n {
    if i + 1 == n {
      sb.write_string(last)
    } else {
      sb.write_string(one)
    }
  }
  @utf8.encode(sb.to_string())
}

///|
fn build_put_pipeline(n : Int32) -> Bytes {
  let body = "A".repeat(64)
  let one = "PUT /todo HTTP/1.1\r\nHost: api.example.com\r\nUser-Agent: Mozilla/5.0\r\nAccept: application/octet-stream\r\nAccept-Language: zh-CN\r\nOrigin: https://app.example.com\r\nCookie: a=1; i=abcdefghijklmnopqrstuv1234; sid=bob\r\nX-Forwarded-For: 198.51.100.77\r\nContent-Type: application/octet-stream\r\nContent-Length: 64\r\n\r\n" +
    body
  let last = "PUT /todo HTTP/1.1\r\nHost: api.example.com\r\nUser-Agent: Mozilla/5.0\r\nAccept: application/octet-stream\r\nAccept-Language: zh-CN\r\nOrigin: https://app.example.com\r\nCookie: a=1; i=abcdefghijklmnopqrstuv1234; sid=bob\r\nX-Forwarded-For: 198.51.100.77\r\nContent-Type: application/octet-stream\r\nContent-Length: 64\r\nConnection: close\r\n\r\n" +
    body
  let sb = StringBuilder(capacity=one.length() * n)
  for i in 0..<n {
    if i + 1 == n {
      sb.write_string(last)
    } else {
      sb.write_string(one)
    }
  }
  @utf8.encode(sb.to_string())
}

///|
fn metric_json(id : String, us : Double, ops : Int32) -> Json {
  let obj : Map[String, Json] = Map([], capacity=3)
  obj["id"] = Json::string(id)
  obj["us"] = Json::number(us)
  obj["ops"] = Json::number(ops.to_double())
  Json::object(obj)
}

///|
async fn run_benchmarks() -> Unit {
  let hdr = make_test_headers()
  let svc = make_router_16()
  let get_pipe = build_get_pipeline(20)
  let put_pipe = build_put_pipeline(10)

  let (hdr_us, s0) = @bench_util.measure_us(() => bench_headers_get_set(hdr))
  let (ck_us, s1) = @bench_util.measure_us(() => bench_cookie_get_multi(hdr))
  let (rt_us, s2) = @bench_util.measure_async_us(() => {
    bench_router_dispatch(svc, hdr)
  })
  let (h1_get_us, s3) = @bench_util.measure_async_us(() => {
    bench_h1_pipelined(svc, get_pipe)
  })
  let (h1_put_us, s4) = @bench_util.measure_async_us(() => {
    bench_h1_pipelined(svc, put_pipe)
  })

  let root : Map[String, Json] = Map([], capacity=2)
  root["sink"] = Json::number((s0 ^ s1 ^ s2 ^ s3 ^ s4).to_double())
  root["benchmarks"] = Json::array([
    metric_json("headers_get_set_64", hdr_us, 64),
    metric_json("cookie_get_multi_64", ck_us, 64),
    metric_json("router_mw_put_16", rt_us, 16),
    metric_json("h1_pipe_get_20", h1_get_us, 20),
    metric_json("h1_pipe_put_10", h1_put_us, 10),
  ])
  println(Json::object(root).stringify())
}
