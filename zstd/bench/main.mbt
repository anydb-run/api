///|
fn make_json_corpus(target_bytes : Int32) -> Bytes {
  let sb = StringBuilder()
  sb.write_string("{\"items\":[")
  let mut i = 0
  let mut cur = 10
  while cur < target_bytes {
    if i > 0 {
      sb.write_string(",")
      cur += 1
    }
    let chunk = "{\"id\":\{i},\"user\":\"alice_\{i % 41}\",\"role\":\"admin\",\"token\":\"tok_\{i * 13 % 997}\",\"tags\":[\"hix\",\"zstd\",\"rpc\",\"native\"],\"ok\":true}"
    sb.write_string(chunk)
    cur += chunk.length()
    i += 1
  }
  sb.write_string("]}")
  let s = sb.to_string()
  let arr = FixedArray::make(s.length(), b'\x00')
  for j = 0; j < s.length(); j = j + 1 {
    arr[j] = s.unsafe_get(j).to_byte()
  }
  arr.unsafe_reinterpret_as_bytes()
}

///|
fn make_html_corpus(target_bytes : Int32) -> Bytes {
  let sb = StringBuilder()
  sb.write_string("<!doctype html><html><body>")
  let mut i = 0
  let mut cur = 28
  while cur < target_bytes {
    let chunk = "<section class=\"card\" data-id=\"\{i}\"><h2>Service #\{i}</h2><p>High-throughput Zstandard compression for HTTP responses.</p><script>window.__state=\{i};</script></section>\n"
    sb.write_string(chunk)
    cur += chunk.length()
    i += 1
  }
  sb.write_string("</body></html>")
  let s = sb.to_string()
  let arr = FixedArray::make(s.length(), b'\x00')
  for j = 0; j < s.length(); j = j + 1 {
    arr[j] = s.unsafe_get(j).to_byte()
  }
  arr.unsafe_reinterpret_as_bytes()
}

///|
fn make_rpc_corpus(target_bytes : Int32) -> Bytes {
  let arr = FixedArray::make(target_bytes, b'\x00')
  let mut s : UInt32 = 0x13579BDFU
  for i = 0; i < target_bytes; i = i + 1 {
    let m = i % 32
    arr[i] = if m < 8 {
      ((i >> 5) & 3).to_byte()
    } else if m < 16 {
      b'h'
    } else if m < 24 {
      (0x30 + i % 10).to_byte()
    } else {
      s = s ^ (s << 13)
      s = s ^ (s >> 17)
      (s & 0x7FU).to_byte()
    }
  }
  arr.unsafe_reinterpret_as_bytes()
}

///|
fn make_random_corpus(len : Int32) -> Bytes {
  let arr = FixedArray::make(len, b'\x00')
  let mut s : UInt32 = 0x9E3779B9U
  for i = 0; i < len; i = i + 1 {
    s = s ^ (s << 13)
    s = s ^ (s >> 17)
    s = s ^ (s << 5)
    arr[i] = (s & 0xFFU).to_byte()
  }
  arr.unsafe_reinterpret_as_bytes()
}

///|
fn bench_case(
  name : String,
  data : Bytes,
  level : Int32,
  comp : @zstd.Compressor,
  decomp : @zstd.Decompressor,
  out_buf : FixedArray[Byte],
  dec_buf : FixedArray[Byte],
) -> Json {
  try {
    comp.reset(cfg=@core.ZstdConfig::http_buffered(level~))
    let cbytes = comp.compress(data)
    let raw_dec = decomp.decompress(cbytes)
    if raw_dec != data {
      abort("roundtrip mismatch on \{name}")
    }
    let (us_comp, s1) = @bench_util.measure_us(() => {
      comp.compress_into(data, out_buf) catch {
        _ => -1
      }
    })
    let (us_dec, s2) = @bench_util.measure_us(() => {
      decomp.decompress_into(cbytes, dec_buf) catch {
        _ => -1
      }
    })
    let ratio = cbytes.length().to_double() / data.length().to_double()
    let mbps_comp = data.length().to_double() / us_comp
    let mbps_dec = data.length().to_double() / us_dec
    let m : Map[String, Json] = Map([], capacity=8)
    m["name"] = Json::string("\{name}_l\{level}")
    m["raw_bytes"] = Json::number(data.length().to_double())
    m["comp_bytes"] = Json::number(cbytes.length().to_double())
    m["ratio"] = Json::number(ratio)
    m["comp_mb_s"] = Json::number(mbps_comp)
    m["dec_mb_s"] = Json::number(mbps_dec)
    m["sink"] = Json::number((s1 ^ s2).to_double())
    Json::object(m)
  } catch {
    e => abort("bench error on \{name}: \{e}")
  }
}

///|
fn bench_flush(data : Bytes) -> Json raise {
  let sc = @zstd.StreamCompressor::new()
  let sd = @zstd.StreamDecompressor::new()
  let chunk = 512
  let mut size = 0
  for off = 0; off < data.length(); off = off + chunk {
    let input = data[off:(off + chunk).min(data.length())]
    let wire = sc.push_flush(input)
    guard sd.push(wire)[:] == input else { fail("stream roundtrip") }
    size += wire.length()
  }
  let tail = sc.finish()
  size += tail.length()
  ignore(sd.push(tail))
  sd.finish()
  let (us, _) = @bench_util.measure_us(() => {
    try! sc.reset()
    let mut total = 0
    for off = 0; off < data.length(); off = off + chunk {
      let wire = try! sc.push_flush(data[off:(off + chunk).min(data.length())])
      total += wire.length()
    }
    let last = try! sc.finish()
    total + last.length()
  })
  let stats : Map[String, Json] = Map([])
  stats["name"] = Json::string("json_1m_flush512_l3")
  stats["comp_mb_s"] = Json::number(data.length().to_double() / us)
  stats["comp_bytes"] = Json::number(size.to_double())
  stats["raw_bytes"] = Json::number(data.length().to_double())
  Json::object(stats)
}

///|
fn main {
  let json_64k = make_json_corpus(65536)
  let json_1m = make_json_corpus(1048576)
  let html_256k = make_html_corpus(262144)
  let rpc_256k = make_rpc_corpus(262144)
  let rand_128k = make_random_corpus(131072)

  let out_buf = FixedArray::make(1200000, b'\x00')
  let dec_buf = FixedArray::make(1200000, b'\x00')
  let comp = @zstd.Compressor::new(cfg=@core.ZstdConfig::http_buffered()) catch {
    e => abort("init comp: \{e}")
  }
  let decomp = @zstd.Decompressor::new() catch {
    e => abort("init decomp: \{e}")
  }

  let results : Array[Json] = []
  for lvl in [1, 3, 6] {
    results.push(
      bench_case("json_64k", json_64k, lvl, comp, decomp, out_buf, dec_buf),
    )
    results.push(
      bench_case("json_1m", json_1m, lvl, comp, decomp, out_buf, dec_buf),
    )
    results.push(
      bench_case("html_256k", html_256k, lvl, comp, decomp, out_buf, dec_buf),
    )
    results.push(
      bench_case("rpc_256k", rpc_256k, lvl, comp, decomp, out_buf, dec_buf),
    )
    results.push(
      bench_case("rand_128k", rand_128k, lvl, comp, decomp, out_buf, dec_buf),
    )
  }
  let root : Map[String, Json] = Map([], capacity=2)
  root["isa"] = Json::string(@zstd.cpu_features())
  root["benchmarks"] = Json::array(results)
  root["stream"] = bench_flush(json_1m)
  println(Json::object(root).stringify())
}
