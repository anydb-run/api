///|
async fn serve_official_conn(tcp : @socket.Tcp) -> Unit {
  let conn = @core_http.ServerConnection::ServerConnection(tcp)
  defer conn.close()
  for ;; {
    let req = conn.read_request() catch { _ => break }
    match (req.meth, req.path) {
      (Get, "/health") => {
        let extra : Map[@core_http.CaseInsensitiveString, String] = Map([])
        extra[CaseInsensitiveString("Content-Type")] = "text/plain; charset=utf-8"
        extra[CaseInsensitiveString("Content-Length")] = "2"
        conn.send_response(200, "OK", extra_headers=extra) catch {
          _ => break
        }
        conn.write(b"ok") catch {
          _ => break
        }
        conn.end_response() catch {
          _ => break
        }
      }
      (Put, "/echo") => {
        let body = conn.read_all() catch { _ => break }
        let extra : Map[@core_http.CaseInsensitiveString, String] = Map([])
        extra[CaseInsensitiveString("Content-Type")] = "application/octet-stream"
        extra[CaseInsensitiveString("Content-Length")] = body
          .length()
          .to_string()
        conn.send_response(200, "OK", extra_headers=extra) catch {
          _ => break
        }
        conn.write(body) catch {
          _ => break
        }
        conn.end_response() catch {
          _ => break
        }
      }
      _ => {
        conn.skip_request_body() catch {
          _ => break
        }
        conn.send_response(404, "Not Found") catch {
          _ => break
        }
        conn.end_response() catch {
          _ => break
        }
      }
    }
  }
}

///|
fn find_content_length(rb : @buf.ReadBuf, head_end : Int32) -> Int32 {
  let mut pos = 0
  while pos < head_end {
    let line_end = match rb.find_crlf(pos) {
      Some(idx) if idx < head_end => idx
      _ => head_end
    }
    let len = line_end - pos
    // "Content-Length:" = 15 bytes
    if len > 15 && rb.equals_ascii_ignore_case(pos, 15, b"content-length:") {
      let mut s = pos + 15
      while s < line_end && (rb.at(s) == b' ' || rb.at(s) == b'\t') {
        s += 1
      }
      let mut e = line_end
      while e > s && (rb.at(e - 1) == b' ' || rb.at(e - 1) == b'\t') {
        e -= 1
      }
      return match rb.parse_ascii_int64(s, e - s) {
        Some(n) if n > 0L => n.to_int()
        _ => 0
      }
    }
    pos = line_end + 2
  }
  0
}

///|
async fn read_one_http_response(tcp : @socket.Tcp, rb : @buf.ReadBuf) -> Int32 {
  let mut head_end = -1
  let mut scan = 0
  for ;; {
    match rb.find_crlf2(scan) {
      Some(idx) => {
        head_end = idx
        break
      }
      None => {
        let len = rb.length()
        scan = if len >= 3 { len - 3 } else { 0 }
      }
    }
    match tcp.read() {
      Some(chunk) => rb.push(chunk)
      None => return -1
    }
  }
  let body_start = head_end + 4
  let cl = find_content_length(rb, head_end)
  let total_needed = body_start + cl
  while rb.length() < total_needed {
    match tcp.read() {
      Some(chunk) => rb.push(chunk)
      None => return -1
    }
  }
  rb.consume(total_needed)
  cl
}

///|
async fn drive_loopback_clients(
  port : Int32,
  req_bytes : Bytes,
  conns : Int32,
  reqs_per_conn : Int32,
) -> Int32 {
  let addr = @socket.Addr::parse("127.0.0.1:\{port}")
  let mut total_body = 0
  @async.with_task_group(tg => {
    for _ in 0..<conns {
      tg.spawn_bg(() => {
        let tcp = @socket.Tcp::connect(addr)
        defer tcp.close()
        let rb = @buf.ReadBuf()
        for _ in 0..<reqs_per_conn {
          tcp.write(req_bytes)
          let n = read_one_http_response(tcp, rb)
          if n < 0 {
            fail("unexpected eof from server")
          }
          total_body += n
        }
      })
    }
  })
  total_body
}

///|
async fn read_one_hio_response(
  tr : &@trait.Transport,
  rb : @buf.ReadBuf,
) -> Int32 {
  let mut head_end = -1
  let mut scan = 0
  for ;; {
    match rb.find_crlf2(scan) {
      Some(idx) => {
        head_end = idx
        break
      }
      None => {
        let len = rb.length()
        scan = if len >= 3 { len - 3 } else { 0 }
      }
    }
    match tr.read() {
      Some(chunk) => rb.push(chunk)
      None => return -1
    }
  }
  let body_start = head_end + 4
  let cl = find_content_length(rb, head_end)
  let total_needed = body_start + cl
  while rb.length() < total_needed {
    match tr.read() {
      Some(chunk) => rb.push(chunk)
      None => return -1
    }
  }
  rb.consume(total_needed)
  cl
}

///|
async fn drive_hio_loopback_clients(
  port : Int32,
  req_bytes : Bytes,
  conns : Int32,
  reqs_per_conn : Int32,
) -> Int32 {
  let mut total_body = 0
  @exec.with_task_group(tg => {
    for _ in 0..<conns {
      tg.spawn_bg(() => {
        let tr = @net.dial("127.0.0.1", port, timeout_ms=5000)
        defer tr.close()
        let rb = @buf.ReadBuf()
        for _ in 0..<reqs_per_conn {
          tr.write(req_bytes)
          let n = read_one_hio_response(tr, rb)
          if n < 0 {
            fail("unexpected eof from server")
          }
          total_body += n
        }
      })
    }
  })
  total_body
}

///|
fn bench_ours(
  req_bytes : Bytes,
  conns : Int32,
  reqs_per_conn : Int32,
) -> (Double, Int32) raise {
  let rt = @sys.RuntimeBuilder::new().build()
  defer rt.close()
  let listener = rt.listen_tcp("127.0.0.1", 0)
  defer listener.close()
  let port = listener.local_port()
  let router = @srv.Router()
    .get("/health", (_req, sink) => {
      @srv.send_bytes(sink, @base.STATUS_OK, "text/plain; charset=utf-8", b"ok")
    })
    .put("/echo", (req, sink) => {
      let body = req.body.read_all(max_len=4096)
      @srv.send_bytes(sink, @base.STATUS_OK, "application/octet-stream", body)
    })

  let samples : Array[Double] = []
  let mut sink = 0
  rt.run(() => {
    @exec.with_task_group(tg => {
      tg.spawn_bg(
        () => {
          for ;; {
            match listener.accept() {
              Some((tr, peer_ip)) =>
                tg.spawn_bg(
                  () => @h1.serve_conn(tr, peer_ip, router),
                  allow_failure=true,
                )
              None => break
            }
          }
        },
        allow_failure=true,
      )
      // Warmup
      sink = sink ^ drive_hio_loopback_clients(port, req_bytes, conns, 100)
      // Timed median of 9 runs
      for _ in 0..<9 {
        let t0 = @mbench.monotonic_clock_start()
        sink = sink ^
          drive_hio_loopback_clients(port, req_bytes, conns, reqs_per_conn)
        samples.push(@mbench.monotonic_clock_end(t0))
      }
      tg.return_immediately()
    })
  })
  samples.sort()
  (samples[4], sink)
}

///|
async fn bench_official(
  req_bytes : Bytes,
  conns : Int32,
  reqs_per_conn : Int32,
) -> (Double, Int32) {
  let tcp_srv = @socket.TcpServer(
    @socket.Addr::resolve("127.0.0.1", port=0),
    reuse_addr=true,
  )
  defer tcp_srv.close()
  let port = tcp_srv.local_addr().port.to_int()
  let samples : Array[Double] = []
  let mut sink = 0
  @async.with_task_group(tg => {
    tg.spawn_bg(
      () => {
        for ;; {
          let tcp = tcp_srv.accept() catch { _ => break }
          tg.spawn_bg(() => serve_official_conn(tcp), allow_failure=true)
        }
      },
      allow_failure=true,
    )
    // Warmup
    sink = sink ^ drive_loopback_clients(port, req_bytes, conns, 100)
    // Timed median of 9 runs
    for _ in 0..<9 {
      let t0 = @mbench.monotonic_clock_start()
      sink = sink ^
        drive_loopback_clients(port, req_bytes, conns, reqs_per_conn)
      samples.push(@mbench.monotonic_clock_end(t0))
    }
    tg.return_immediately()
  })
  samples.sort()
  (samples[4], sink)
}

///|
fn metric_cmp_json(
  id : String,
  ours_us : Double,
  official_us : Double,
  reqs : Int32,
) -> Json {
  let obj : Map[String, Json] = Map([], capacity=4)
  obj["id"] = Json::string(id)
  obj["ours_us"] = Json::number(ours_us)
  obj["official_us"] = Json::number(official_us)
  obj["reqs"] = Json::number(reqs.to_double())
  Json::object(obj)
}

///|
async fn main {
  let get_req = b"GET /health HTTP/1.1\r\nHost: 127.0.0.1\r\n\r\n"
  let put_body = Bytes::make(128, b'\x42')
  let put_head = b"PUT /echo HTTP/1.1\r\nHost: 127.0.0.1\r\nContent-Type: application/octet-stream\r\nContent-Length: 128\r\n\r\n"
  let pb = @buf.ByteBuf(capacity=put_head.length() + 128)
  pb.write_bytesview(put_head)
  pb.write_bytesview(put_body)
  let put_req = pb.to_bytes()

  let (g1_o, s0) = bench_ours(get_req, 1, 300)
  let (g1_r, s1) = bench_official(get_req, 1, 300)
  let (g16_o, s2) = bench_ours(get_req, 16, 100)
  let (g16_r, s3) = bench_official(get_req, 16, 100)
  let (p16_o, s4) = bench_ours(put_req, 16, 100)
  let (p16_r, s5) = bench_official(put_req, 16, 100)

  let root : Map[String, Json] = Map([], capacity=2)
  root["sink"] = Json::number((s0 ^ s1 ^ s2 ^ s3 ^ s4 ^ s5).to_double())
  root["benchmarks"] = Json::array([
    metric_cmp_json("tcp_get_c1_300", g1_o, g1_r, 300),
    metric_cmp_json("tcp_get_c16_1600", g16_o, g16_r, 1600),
    metric_cmp_json("tcp_put128_c16_1600", p16_o, p16_r, 1600),
  ])
  println(Json::object(root).stringify())
}
