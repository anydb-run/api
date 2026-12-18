///|
priv struct BenchApi {}

///|
impl @core.RpcHandler for BenchApi with fn func_meta(self, uri) {
  ignore(self)
  match uri {
    "bench/stream16" =>
      { is_stream: true, writes_head: false, needs_captcha: false, }
    _ => { is_stream: false, writes_head: false, needs_captcha: false, }
  }
}

///|
impl @core.RpcHandler for BenchApi with fn call(
  self,
  ctx,
  uri,
  _call_id,
  raw_arg,
  tx,
) {
  ignore((self, ctx))
  match uri {
    "bench/echo" => tx.send_raw_frame(Ok, raw_arg) |> ignore
    "bench/stream16" => {
      let st : @core.StreamTx[UInt32] = StreamTx(tx)
      for i in 0U..<16U {
        if !st.send(i) {
          break
        }
      }
    }
    "bench/cookie" => {
      let dev = @cookie.extract_device(ctx)
      tx.send_raw_frame(Ok, dev.to_bytes()) |> ignore
    }
    _ => tx.send_status(MissFunc)
  }
}

///|
fn bench_frame_encode_16(frames : Array[@wire.Frame]) -> Int32 {
  let mut total = 0
  for f in frames {
    total += f.encode().length()
  }
  total
}

///|
fn bench_frame_encode_into_16(
  frames : Array[@wire.Frame],
  out : @buf.ByteBuf,
) -> Int32 {
  out.clear()
  for f in frames {
    f.encode_into(out)
  }
  out.length()
}

///|
fn bench_frame_decode_16(blob : Bytes) -> Int32 {
  let dec = @wire.decode_frames(blob) catch { _ => return -1 }
  let mut acc = 0
  for f in dec {
    acc += f.call_id.reinterpret_as_int()
  }
  acc
}

///|
fn bench_frame_decode_view_16(blob : Bytes) -> Int32 {
  let mut acc = 0
  @wire.iter_frames_view(blob, (cid, _, _) => {
    acc += cid.reinterpret_as_int()
    true
  }) catch {
    _ => return -1
  }
  acc
}

///|
fn bench_call_li_roundtrip_8(call_li : @wire.CallLi) -> Int32 {
  let raw = call_li.icode_encode()
  let dec = @wire.CallLi::icode_decode(raw) catch { _ => return -1 }
  match dec.check() {
    Some(_) => -1
    None => dec.id_li.length() + raw.length()
  }
}

///|
fn bench_b64url_roundtrip_64(raw16 : Bytes) -> Int32 {
  let mut acc = 0
  for _ in 0..<64 {
    let s = @cookie.b64url_encode(raw16)
    if @cookie.b64url_decode(s) is Some(dec) {
      acc += dec.length()
    }
  }
  acc
}

///|
async fn verify_rpc_call(
  svc : &@srv.Service,
  batch_bytes : Bytes,
  headers : @base.Headers,
) -> Unit {
  let sink = @srv.MemSink()
  let req = @srv.Request(
    Put,
    "/rpc",
    host="bench.example.com",
    headers~,
    peer_ip="127.0.0.1",
    body=@srv.BytesBody(batch_bytes),
  )
  svc.handle(req, sink)
  let out = @wire.decode_frames(sink.body_bytes()) catch {
    _ => abort("decode_frames failed")
  }
  if out.length() == 0 {
    abort("expected non-empty rpc frames")
  }
}

///|
async fn bench_rpc_call(
  svc : &@srv.Service,
  batch_bytes : Bytes,
  headers : @base.Headers,
) -> Int32 {
  let sink = @srv.MemSink()
  let req = @srv.Request(
    Put,
    "/rpc",
    host="bench.example.com",
    headers~,
    peer_ip="127.0.0.1",
    body=@srv.BytesBody(batch_bytes),
  )
  svc.handle(req, sink)
  let mut n = 0
  for c in sink.chunks() {
    n += c.length()
  }
  n
}

///|
async fn run_benchmarks() -> Unit {
  let payload64 = Bytes::make(64, b'\x41')
  let frames : Array[@wire.Frame] = []
  let conc_buf : Array[Byte] = []
  for i in 1U..<=16U {
    let f = @wire.Frame(i, Ok, payload64)
    frames.push(f)
    for b in f.encode() {
      conc_buf.push(b)
    }
  }
  let frames_blob = Bytes::from_array(conc_buf)

  let ids : Array[UInt32] = []
  let uris : Array[String] = []
  let args : Array[Bytes] = []
  for i in 1U..<=8U {
    ids.push(i)
    uris.push("bench/echo")
    args.push(payload64)
  }
  let call_li_8 = @wire.CallLi(ids, uris, args)
  let call_li_1 = @wire.CallLi([1U], ["bench/echo"], [payload64])
  let call_li_stream = @wire.CallLi([1U], ["bench/stream16"], [b""])
  let call_li_cookie = @wire.CallLi([1U], ["bench/cookie"], [b""])

  let b_1 = call_li_1.icode_encode()
  let b_8 = call_li_8.icode_encode()
  let b_stream = call_li_stream.icode_encode()
  let b_cookie = call_li_cookie.icode_encode()
  let empty_hdr = @base.Headers()

  let raw16 = Bytes::make(16, b'\x5a')
  let valid_cookie = @cookie.b64url_encode(raw16) +
    @cookie.b64url_encode(b"\x00\x4e\x20")
  let cookie_hdr = @base.Headers::from_array([("Cookie", "i=" + valid_cookie)])

  let svc_core : &@srv.Service = @core.RpcService(BenchApi::{ })
  let svc_cookie : &@srv.Service = @srv.Router()
    .route(Put, "/rpc", svc_core)
    .layer(@cookie.CookieI().with_clock(() => 20_005L * 86_400_000L))

  let enc_buf = @buf.ByteBuf(capacity=16 * 72)
  verify_rpc_call(svc_core, b_1, empty_hdr)
  verify_rpc_call(svc_core, b_8, empty_hdr)
  verify_rpc_call(svc_core, b_stream, empty_hdr)
  verify_rpc_call(svc_cookie, b_cookie, cookie_hdr)

  let (fenc_us, s0) = @bench_util.measure_us(() => bench_frame_encode_16(frames))
  let (fenc_into_us, s0b) = @bench_util.measure_us(() => {
    bench_frame_encode_into_16(frames, enc_buf)
  })
  let (fdec_us, s1) = @bench_util.measure_us(() => {
    bench_frame_decode_16(frames_blob)
  })
  let (fdec_view_us, s1b) = @bench_util.measure_us(() => {
    bench_frame_decode_view_16(frames_blob)
  })
  let (call_us, s2) = @bench_util.measure_us(() => {
    bench_call_li_roundtrip_8(call_li_8)
  })
  let (b64_us, s3) = @bench_util.measure_us(() => {
    bench_b64url_roundtrip_64(raw16)
  })
  let (u1_us, s4) = @bench_util.measure_async_us(() => {
    bench_rpc_call(svc_core, b_1, empty_hdr)
  })
  let (u8_us, s5) = @bench_util.measure_async_us(() => {
    bench_rpc_call(svc_core, b_8, empty_hdr)
  })
  let (st_us, s6) = @bench_util.measure_async_us(() => {
    bench_rpc_call(svc_core, b_stream, empty_hdr)
  })
  let (ck_us, s7) = @bench_util.measure_async_us(() => {
    bench_rpc_call(svc_cookie, b_cookie, cookie_hdr)
  })

  // Keep @icode reference alive in case unused-import lint fires on transitive impls
  ignore(@icode.DEFAULT_LIMIT)

  let root : Map[String, Json] = Map([], capacity=2)
  root["sink"] = Json::number(
    (s0 ^ s0b ^ s1 ^ s1b ^ s2 ^ s3 ^ s4 ^ s5 ^ s6 ^ s7).to_double(),
  )
  root["benchmarks"] = Json::array([
    @bench_util.metric_us("frame_encode_16", fenc_us),
    @bench_util.metric_us("frame_encode_into_16", fenc_into_us),
    @bench_util.metric_us("frame_decode_16", fdec_us),
    @bench_util.metric_us("frame_decode_view_16", fdec_view_us),
    @bench_util.metric_us("call_li_roundtrip_8", call_us),
    @bench_util.metric_us("b64url_roundtrip_64", b64_us),
    @bench_util.metric_us("rpc_unary_1", u1_us),
    @bench_util.metric_us("rpc_batch_8", u8_us),
    @bench_util.metric_us("rpc_stream_16", st_us),
    @bench_util.metric_us("cookie_i_existing", ck_us),
  ])
  println(Json::object(root).stringify())
}
