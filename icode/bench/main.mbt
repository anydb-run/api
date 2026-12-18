///|
priv struct BenchMetric {
  ser_us : Double
  de_us : Double
  size : Int32
}

///|
priv struct DatasetReport {
  id : String
  note : String
  count : Int32
  fnv64 : String
  icode : BenchMetric
  protobuf : BenchMetric
  json : BenchMetric
}

///|
fn measure_median_us(f : () -> Int32) -> (Double, Int32) {
  let mut sink = 0
  let t0 = @mbench.monotonic_clock_start()
  let mut iters = 0
  while @mbench.monotonic_clock_end(t0) < 30000.0 || iters < 2 {
    sink = sink ^ f()
    iters += 1
    if iters >= 2048 {
      break
    }
  }
  let sample_n = 15
  let samples : Array[Double] = Array::make(sample_n, 0.0)
  for s in 0..<sample_n {
    let ts = @mbench.monotonic_clock_start()
    for _ in 0..<iters {
      sink = sink ^ f()
    }
    let dt = @mbench.monotonic_clock_end(ts)
    samples[s] = dt / iters.to_double()
  }
  samples.sort()
  (samples[sample_n / 2], sink)
}

///|
fn[
  T : Eq + @icode.Encode + @icode.Decode + @protobuf.Write + @protobuf.Sized + @protobuf.Read + @json.ToJson + @json.FromJson,
] bench_dataset(
  id : String,
  note : String,
  count : Int32,
  data : T,
  tag_len : (T) -> Int32,
) -> (DatasetReport, Int32) {
  let out = @icode.Out::new()
  let b_ico = ico_encode(data, out)
  let d_ico : T = ico_decode(b_ico)
  guard d_ico == data else { abort("icode roundtrip mismatch: " + id) }
  let b_pb = pb_encode(data)
  let d_pb : T = pb_decode(b_pb)
  guard d_pb == data else { abort("protobuf roundtrip mismatch: " + id) }
  let b_js = json_encode(data)
  let d_js : T = json_decode(b_js)
  guard d_js == data else { abort("json roundtrip mismatch: " + id) }
  let (ico_ser_us, s1) = measure_median_us(fn() {
    ico_encode(data, out).length()
  })
  let (ico_de_us, s2) = measure_median_us(fn() {
    let d : T = ico_decode(b_ico)
    tag_len(d)
  })
  let (pb_ser_us, s3) = measure_median_us(fn() { pb_encode(data).length() })
  let (pb_de_us, s4) = measure_median_us(fn() {
    let d : T = pb_decode(b_pb)
    tag_len(d)
  })
  let (js_ser_us, s5) = measure_median_us(fn() { json_encode(data).length() })
  let (js_de_us, s6) = measure_median_us(fn() {
    let d : T = json_decode(b_js)
    tag_len(d)
  })
  let report : DatasetReport = {
    id,
    note,
    count,
    fnv64: fnv64_hex(b_ico),
    icode: { ser_us: ico_ser_us, de_us: ico_de_us, size: b_ico.length(), },
    protobuf: { ser_us: pb_ser_us, de_us: pb_de_us, size: b_pb.length(), },
    json: { ser_us: js_ser_us, de_us: js_de_us, size: b_js.length(), },
  }
  (report, s1 ^ s2 ^ s3 ^ s4 ^ s5 ^ s6)
}

///|
fn metric_to_json(m : BenchMetric) -> Json {
  let obj : Map[String, Json] = Map([], capacity=3)
  obj["ser_us"] = Json::number(m.ser_us)
  obj["de_us"] = Json::number(m.de_us)
  obj["size"] = Json::number(m.size.to_double())
  Json::object(obj)
}

///|
fn report_to_json(r : DatasetReport) -> Json {
  let obj : Map[String, Json] = Map([], capacity=7)
  obj["id"] = Json::string(r.id)
  obj["note"] = Json::string(r.note)
  obj["count"] = Json::number(r.count.to_double())
  obj["fnv64"] = Json::string(r.fnv64)
  obj["icode"] = metric_to_json(r.icode)
  obj["protobuf"] = metric_to_json(r.protobuf)
  obj["json"] = metric_to_json(r.json)
  Json::object(obj)
}

///|
fn main {
  let mut sink = 0
  let reports : Array[Json] = []
  let (r_log, s_log) = bench_dataset(
    "log",
    "10k structured log records",
    10_000,
    gen_logs(10_000),
    v => v.logs.length(),
  )
  reports.push(report_to_json(r_log))
  sink = sink ^ s_log
  let (r_mesh, s_mesh) = bench_dataset(
    "mesh",
    "25k 3D triangles (12x f32)",
    25_000,
    gen_mesh(25_000),
    v => v.triangles.length(),
  )
  reports.push(report_to_json(r_mesh))
  sink = sink ^ s_mesh
  let (r_mc, s_mc) = bench_dataset(
    "minecraft_savedata",
    "500 nested player structs",
    500,
    gen_players(500),
    v => v.players.length(),
  )
  reports.push(report_to_json(r_mc))
  sink = sink ^ s_mc
  let (r_mk, s_mk) = bench_dataset(
    "mk48",
    "1k updates & entity contacts",
    1_000,
    gen_mk48(1_000),
    v => v.updates.length(),
  )
  reports.push(report_to_json(r_mk))
  sink = sink ^ s_mk
  let root : Map[String, Json] = Map([], capacity=2)
  root["datasets"] = Json::array(reports)
  root["sink"] = Json::number(sink.to_double())
  println(Json::object(root).stringify())
}
