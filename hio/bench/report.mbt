///|
/// Measurement engine (warmup, calibration, 15-sample median/MAD, noise retry,
/// tail-latency probes) and JSON / summary table reporting.

///|
const SAMPLE_CNT : Int32 = 15

///|
const NOISE_RETRY_CNT : Int32 = 2

///|
const NOISE_RATIO : Double = 0.1

///|
const NOISE_SPREAD : Double = 1.5

///|
const LAT_SAMPLE_CNT : Int32 = 64

///|
const LAT_PROBE_MIN_NS : Double = 25000.0

///|
const LAT_PROBE_MAX_ITER : Int32 = 1024

///|
const NS_PER_SEC : Double = 1_000_000_000.0

///|
let bench_blackbox : Ref[Int64] = Ref(0L)

///|
pub(all) struct BenchRow {
  id : String
  scene : String
  variant : String
  iters : Int32
  cal_iters : Int32
  samples : Int32
  ns_med : Double
  ns_mad : Double
  p50 : Double
  p99 : Double
  p999 : Double
  ops_s : Double
  bytes_s : Double
  backend : String
  simd_level : String
  ktls_status : String
  pinned_cpu : String
  workers : Int32
  skipped : Bool
  skip_reason : String
}

///|
pub fn BenchRow::skipped_row(
  id : String,
  scene : String,
  variant : String,
  backend : String,
  simd_level : String,
  ktls_status : String,
  pinned_cpu : String,
  workers : Int32,
  reason : String,
) -> BenchRow {
  {
    id,
    scene,
    variant,
    iters: 0,
    cal_iters: 0,
    samples: 0,
    ns_med: 0.0,
    ns_mad: 0.0,
    p50: 0.0,
    p99: 0.0,
    p999: 0.0,
    ops_s: 0.0,
    bytes_s: 0.0,
    backend,
    simd_level,
    ktls_status,
    pinned_cpu,
    workers,
    skipped: true,
    skip_reason: reason,
  }
}

///|
pub fn BenchRow::to_json(self : BenchRow) -> Json {
  let obj : Map[String, Json] = Map([], capacity=20)
  obj["id"] = Json::string(self.id)
  obj["scene"] = Json::string(self.scene)
  obj["variant"] = Json::string(self.variant)
  obj["iters"] = Json::number(self.iters.to_double())
  obj["cal_iters"] = Json::number(self.cal_iters.to_double())
  obj["samples"] = Json::number(self.samples.to_double())
  obj["ns_med"] = Json::number(self.ns_med)
  obj["ns_mad"] = Json::number(self.ns_mad)
  obj["p50"] = Json::number(self.p50)
  obj["p99"] = Json::number(self.p99)
  obj["p999"] = Json::number(self.p999)
  obj["ops_s"] = Json::number(self.ops_s)
  obj["bytes_s"] = Json::number(self.bytes_s)
  obj["backend"] = Json::string(self.backend)
  obj["simd_level"] = Json::string(self.simd_level)
  obj["ktls_status"] = Json::string(self.ktls_status)
  obj["pinned_cpu"] = Json::string(self.pinned_cpu)
  obj["workers"] = Json::number(self.workers.to_double())
  obj["skipped"] = Json::boolean(self.skipped)
  obj["skip_reason"] = Json::string(self.skip_reason)
  Json::object(obj)
}

///|
pub fn BenchRow::from_json(j : Json) -> BenchRow? {
  match j {
    Object(m) => {
      let get_str = (k : String, def : String) => {
        match m.get(k) {
          Some(String(s)) => s
          _ => def
        }
      }
      let get_num = (k : String, def : Double) => {
        match m.get(k) {
          Some(Number(n, ..)) => n
          _ => def
        }
      }
      let get_bool = (k : String, def : Bool) => {
        match m.get(k) {
          Some(True) => true
          Some(False) => false
          _ => def
        }
      }
      Some({
        id: get_str("id", ""),
        scene: get_str("scene", ""),
        variant: get_str("variant", ""),
        iters: get_num("iters", 0.0).to_int(),
        cal_iters: get_num("cal_iters", 0.0).to_int(),
        samples: get_num("samples", 0.0).to_int(),
        ns_med: get_num("ns_med", 0.0),
        ns_mad: get_num("ns_mad", 0.0),
        p50: get_num("p50", 0.0),
        p99: get_num("p99", 0.0),
        p999: get_num("p999", 0.0),
        ops_s: get_num("ops_s", 0.0),
        bytes_s: get_num("bytes_s", 0.0),
        backend: get_str("backend", ""),
        simd_level: get_str("simd_level", ""),
        ktls_status: get_str("ktls_status", ""),
        pinned_cpu: get_str("pinned_cpu", ""),
        workers: get_num("workers", 1.0).to_int(),
        skipped: get_bool("skipped", false),
        skip_reason: get_str("skip_reason", ""),
      })
    }
    _ => None
  }
}

///|
pub(all) struct BenchMeta {
  os : String
  arch : String
  cpu_count : Int32
  backend : String
  simd_level : String
  ktls_probe : Bool
  workers : Int32
  pin_cpu : String
}

///|
pub fn BenchMeta::to_json(self : BenchMeta) -> Json {
  let obj : Map[String, Json] = Map([], capacity=8)
  obj["os"] = Json::string(self.os)
  obj["arch"] = Json::string(self.arch)
  obj["cpu_count"] = Json::number(self.cpu_count.to_double())
  obj["backend"] = Json::string(self.backend)
  obj["simd_level"] = Json::string(self.simd_level)
  obj["ktls_probe"] = Json::boolean(self.ktls_probe)
  obj["workers"] = Json::number(self.workers.to_double())
  obj["pin_cpu"] = Json::string(self.pin_cpu)
  Json::object(obj)
}

///|
pub(all) struct BenchReport {
  meta : BenchMeta
  rows : Array[BenchRow]
}

///|
pub fn BenchReport::to_json(self : BenchReport) -> Json {
  let obj : Map[String, Json] = Map([], capacity=2)
  obj["meta"] = self.meta.to_json()
  let arr : Array[Json] = []
  for r in self.rows {
    arr.push(r.to_json())
  }
  obj["rows"] = Json::array(arr)
  Json::object(obj)
}

///|
pub fn simd_level_str(level : @simd.SimdLevel) -> String {
  match level {
    Scalar => "scalar"
    Sse42 => "sse4.2"
    Avx2 => "avx2"
    Avx512 => "avx512"
    Neon => "neon"
    WasmSimd128 => "wasm_simd128"
  }
}

///|
pub fn reactor_str(reactor : @trait.ReactorKind) -> String {
  match reactor {
    IoUring => "io_uring"
    Epoll => "epoll"
    Kqueue => "kqueue"
    Iocp => "iocp"
    WasmCallback => "wasm"
    Mock => "mock"
    Custom(s) => s
  }
}

///|
pub fn ktls_status_str(status : @trait.KtlsStatus) -> String {
  match status {
    Offloaded => "offloaded"
    SoftwareFallback(reason) => "software_fallback(\{reason})"
  }
}

///|
priv struct SampleStats {
  med : Double
  mad : Double
  spread : Double
}

///|
fn compute_sample_stats(vals : Array[Double]) -> SampleStats {
  vals.sort()
  let n = vals.length()
  let mid = n / 2
  let med = vals[mid]
  let p95 = vals[n - 1]
  let devs : Array[Double] = []
  for v in vals {
    let d = v - med
    devs.push(if d < 0.0 { -d } else { d })
  }
  devs.sort()
  let mad = devs[mid]
  let spread = if med > 0.0 { p95 / med } else { 1.0 }
  { med, mad, spread, }
}

///|
fn is_noisy(s : SampleStats) -> Bool {
  s.med > 0.0 && (s.mad > s.med * NOISE_RATIO || s.spread > NOISE_SPREAD)
}

///|
fn compute_tail(lat : Array[Double]) -> (Double, Double, Double) {
  lat.sort()
  let n = lat.length()
  if n == 0 {
    return (0.0, 0.0, 0.0)
  }
  let idx50 = (n - 1) * 50 / 100
  let idx99 = (n - 1) * 99 / 100
  let idx999 = n - 1
  (lat[idx50], lat[idx99], lat[idx999])
}

///|
fn clamp_probe_iter(
  med_ns : Double,
  iter_max : Int32,
  lat_cap : Int32,
) -> Int32 {
  if iter_max <= 1 {
    return 1
  }
  let mut p = if med_ns > 0.0 {
    (LAT_PROBE_MIN_NS / med_ns).ceil().to_int()
  } else {
    1
  }
  let max_p = if iter_max < lat_cap { iter_max } else { lat_cap }
  if p < 1 {
    p = 1
  }
  if p > max_p {
    p = max_p
  }
  p
}

///|
/// Measure a synchronous benchmark kernel.
/// `run_batch(iter)` executes `iter` rounds and returns `(ops_done, bytes_done, sink)`.
pub fn measure_sync(
  id : String,
  scene : String,
  variant : String,
  opt : BenchOpt,
  run_batch : (Int32) -> (Int32, Int64, Int64),
  backend~ : String = "none",
  simd_level~ : String = "scalar",
  ktls_status~ : String = "n/a",
  pinned_cpu~ : String = "none",
  workers~ : Int32 = 1,
  iter_max~ : Int32 = 1_048_576,
  lat_samples~ : Int32 = LAT_SAMPLE_CNT,
) -> BenchRow {
  let mut sink = 0L
  let warm = if opt.warmup > 0 { opt.warmup } else { 1 }
  for _ in 0..<warm {
    let (_, _, s) = run_batch(1)
    sink = sink ^ s
  }

  let target_ns = opt.sec * NS_PER_SEC
  let mut iter = if opt.iters > 0 { opt.iters } else { 1 }
  let mut cal_iters = 0
  let mut ops_per_iter = 1.0
  let mut bytes_per_op = 0.0

  if opt.iters > 0 {
    let (_, _, s) = run_batch(iter)
    sink = sink ^ s
    cal_iters = iter
    let (ops, bytes, s2) = run_batch(1)
    sink = sink ^ s2
    ops_per_iter = if ops > 0 { ops.to_double() } else { 1.0 }
    bytes_per_op = if ops > 0 {
      bytes.to_double() / ops.to_double()
    } else {
      0.0
    }
  } else {
    for ;; {
      let t0 = @mbench.monotonic_clock_start()
      let (ops, bytes, s) = run_batch(iter)
      let spent_ns = @mbench.monotonic_clock_end(t0) * 1000.0
      sink = sink ^ s
      cal_iters += iter
      let eff_ops = if ops > 0 { ops } else { iter }
      ops_per_iter = eff_ops.to_double() / iter.to_double()
      bytes_per_op = if eff_ops > 0 {
        bytes.to_double() / eff_ops.to_double()
      } else {
        0.0
      }
      if spent_ns >= target_ns || iter >= iter_max {
        break
      }
      let safe_ns = if spent_ns < 1.0 { 1.0 } else { spent_ns }
      let scaled = (iter.to_double() * target_ns / safe_ns).to_int()
      let doubled = iter * 2
      let mut next_iter = if scaled > doubled { scaled } else { doubled }
      if next_iter > iter_max {
        next_iter = iter_max
      }
      if next_iter <= iter {
        break
      }
      iter = next_iter
    }
  }

  let run_sample_set = () => {
    let vals : Array[Double] = []
    for _ in 0..<SAMPLE_CNT {
      let t0 = @mbench.monotonic_clock_start()
      let (ops, _, s) = run_batch(iter)
      let spent_ns = @mbench.monotonic_clock_end(t0) * 1000.0
      sink = sink ^ s
      let denom = if ops > 0 { ops.to_double() } else { iter.to_double() }
      vals.push(spent_ns / denom)
    }
    compute_sample_stats(vals)
  }

  let mut best = run_sample_set()
  let mut retry = 0
  while retry < NOISE_RETRY_CNT && is_noisy(best) {
    let cand = run_sample_set()
    if cand.spread < best.spread {
      best = cand
    }
    retry += 1
  }

  let probe_iter = clamp_probe_iter(
    best.med * ops_per_iter,
    iter_max,
    LAT_PROBE_MAX_ITER,
  )
  let lat_vals : Array[Double] = []
  for _ in 0..<lat_samples {
    let t0 = @mbench.monotonic_clock_start()
    let (ops, _, s) = run_batch(probe_iter)
    let spent_ns = @mbench.monotonic_clock_end(t0) * 1000.0
    sink = sink ^ s
    let denom = if ops > 0 { ops.to_double() } else { probe_iter.to_double() }
    lat_vals.push(spent_ns / denom)
  }
  bench_blackbox.val = bench_blackbox.val ^ sink
  let (p50, p99, p999) = compute_tail(lat_vals)
  let ops_s = if best.med > 0.0 { NS_PER_SEC / best.med } else { 0.0 }
  let bytes_s = bytes_per_op * ops_s
  {
    id,
    scene,
    variant,
    iters: iter,
    cal_iters,
    samples: SAMPLE_CNT,
    ns_med: best.med,
    ns_mad: best.mad,
    p50,
    p99,
    p999,
    ops_s,
    bytes_s,
    backend,
    simd_level,
    ktls_status,
    pinned_cpu,
    workers,
    skipped: false,
    skip_reason: "",
  }
}

///|
/// Measure an async benchmark kernel inside an active event loop.
pub async fn measure_async(
  id : String,
  scene : String,
  variant : String,
  opt : BenchOpt,
  run_batch : async (Int32) -> (Int32, Int64, Int64),
  backend~ : String = "none",
  simd_level~ : String = "scalar",
  ktls_status~ : String = "n/a",
  pinned_cpu~ : String = "none",
  workers~ : Int32 = 1,
  iter_max~ : Int32 = 65536,
  lat_samples~ : Int32 = LAT_SAMPLE_CNT,
) -> BenchRow {
  let mut sink = 0L
  let warm = if opt.warmup > 0 { opt.warmup } else { 1 }
  for _ in 0..<warm {
    let (_, _, s) = run_batch(1)
    sink = sink ^ s
  }

  let target_ns = opt.sec * NS_PER_SEC
  let mut iter = if opt.iters > 0 { opt.iters } else { 1 }
  let mut cal_iters = 0
  let mut ops_per_iter = 1.0
  let mut bytes_per_op = 0.0

  if opt.iters > 0 {
    let (_, _, s) = run_batch(iter)
    sink = sink ^ s
    cal_iters = iter
    let (ops, bytes, s2) = run_batch(1)
    sink = sink ^ s2
    ops_per_iter = if ops > 0 { ops.to_double() } else { 1.0 }
    bytes_per_op = if ops > 0 {
      bytes.to_double() / ops.to_double()
    } else {
      0.0
    }
  } else {
    for ;; {
      let t0 = @mbench.monotonic_clock_start()
      let (ops, bytes, s) = run_batch(iter)
      let spent_ns = @mbench.monotonic_clock_end(t0) * 1000.0
      sink = sink ^ s
      cal_iters += iter
      let eff_ops = if ops > 0 { ops } else { iter }
      ops_per_iter = eff_ops.to_double() / iter.to_double()
      bytes_per_op = if eff_ops > 0 {
        bytes.to_double() / eff_ops.to_double()
      } else {
        0.0
      }
      if spent_ns >= target_ns || iter >= iter_max {
        break
      }
      let safe_ns = if spent_ns < 1.0 { 1.0 } else { spent_ns }
      let scaled = (iter.to_double() * target_ns / safe_ns).to_int()
      let doubled = iter * 2
      let mut next_iter = if scaled > doubled { scaled } else { doubled }
      if next_iter > iter_max {
        next_iter = iter_max
      }
      if next_iter <= iter {
        break
      }
      iter = next_iter
    }
  }

  let run_sample_set = async fn() {
    let vals : Array[Double] = []
    for _ in 0..<SAMPLE_CNT {
      let t0 = @mbench.monotonic_clock_start()
      let (ops, _, s) = run_batch(iter)
      let spent_ns = @mbench.monotonic_clock_end(t0) * 1000.0
      sink = sink ^ s
      let denom = if ops > 0 { ops.to_double() } else { iter.to_double() }
      vals.push(spent_ns / denom)
    }
    compute_sample_stats(vals)
  }

  let mut best = run_sample_set()
  let mut retry = 0
  while retry < NOISE_RETRY_CNT && is_noisy(best) {
    let cand = run_sample_set()
    if cand.spread < best.spread {
      best = cand
    }
    retry += 1
  }

  let probe_iter = clamp_probe_iter(best.med * ops_per_iter, iter_max, 64)
  let lat_vals : Array[Double] = []
  for _ in 0..<lat_samples {
    let t0 = @mbench.monotonic_clock_start()
    let (ops, _, s) = run_batch(probe_iter)
    let spent_ns = @mbench.monotonic_clock_end(t0) * 1000.0
    sink = sink ^ s
    let denom = if ops > 0 { ops.to_double() } else { probe_iter.to_double() }
    lat_vals.push(spent_ns / denom)
  }
  bench_blackbox.val = bench_blackbox.val ^ sink
  let (p50, p99, p999) = compute_tail(lat_vals)
  let ops_s = if best.med > 0.0 { NS_PER_SEC / best.med } else { 0.0 }
  let bytes_s = bytes_per_op * ops_s
  {
    id,
    scene,
    variant,
    iters: iter,
    cal_iters,
    samples: SAMPLE_CNT,
    ns_med: best.med,
    ns_mad: best.mad,
    p50,
    p99,
    p999,
    ops_s,
    bytes_s,
    backend,
    simd_level,
    ktls_status,
    pinned_cpu,
    workers,
    skipped: false,
    skip_reason: "",
  }
}

///|
fn pad_right(s : String, width : Int32) -> String {
  if s.length() >= width {
    return s
  }
  let sb = StringBuilder(capacity=width)
  sb.write_string(s)
  for _ in s.length()..<width {
    sb.write_char(' ')
  }
  sb.to_string()
}

///|
fn fmt_num(v : Double) -> String {
  if v == 0.0 {
    return "0"
  }
  if v >= 1_000_000_000.0 {
    let g = (v / 1_000_000_000.0 * 100.0).round() / 100.0
    return "\{g}G"
  }
  if v >= 1_000_000.0 {
    let m = (v / 1_000_000.0 * 100.0).round() / 100.0
    return "\{m}M"
  }
  if v >= 1_000.0 {
    let k = (v / 1_000.0 * 100.0).round() / 100.0
    return "\{k}K"
  }
  let r = (v * 100.0).round() / 100.0
  "\{r}"
}

///|
pub fn format_summary_table(report : BenchReport) -> String {
  let sb = StringBuilder(capacity=2048)
  let m = report.meta
  sb.write_string(
    "hio/bench os=\{m.os} arch=\{m.arch} cpus=\{m.cpu_count} backend=\{m.backend} simd=\{m.simd_level} ktls_probe=\{m.ktls_probe} workers=\{m.workers} pin=\{m.pin_cpu}\n",
  )
  sb.write_string(
    pad_right("id", 36) +
    pad_right("ns_med", 11) +
    pad_right("p50", 11) +
    pad_right("p99", 11) +
    pad_right("p999", 11) +
    pad_right("ops/s", 11) +
    pad_right("B/s", 11) +
    pad_right("backend", 12) +
    pad_right("simd", 12) +
    pad_right("pin", 10) +
    "ktls\n",
  )
  for r in report.rows {
    if r.skipped {
      sb.write_string(pad_right(r.id, 36) + "SKIPPED (\{r.skip_reason})\n")
    } else {
      sb.write_string(
        pad_right(r.id, 36) +
        pad_right(fmt_num(r.ns_med), 11) +
        pad_right(fmt_num(r.p50), 11) +
        pad_right(fmt_num(r.p99), 11) +
        pad_right(fmt_num(r.p999), 11) +
        pad_right(fmt_num(r.ops_s), 11) +
        pad_right(fmt_num(r.bytes_s), 11) +
        pad_right(r.backend, 12) +
        pad_right(r.simd_level, 12) +
        pad_right(r.pinned_cpu, 10) +
        "\{r.ktls_status}\n",
      )
    }
  }
  sb.to_string()
}
