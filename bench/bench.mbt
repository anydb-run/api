///|
/// Benchmarking utilities: adaptive median timing (`measure_us`, `measure_async_us`),
/// deterministic byte/array input builders, and JSON metric formatters.

///|
fn pick_samples(
  first_us : Double,
  slow_us : Double,
  slow_iters : Int32,
  med_us : Double,
  med_iters : Int32,
) -> (Int32, Int32)? {
  if first_us >= slow_us {
    Some((slow_iters, 5))
  } else if first_us >= med_us {
    Some((med_iters, 5))
  } else {
    None
  }
}

///|
/// Measure median per-iteration duration in microseconds of `f` over calibrated samples,
/// returning `(median_us, xor_sink)` to keep side-effect-free benchmarks live.
///
/// When `slow_us > 0.0`, performs a single warmup probe and falls back to `slow_iters`/`med_iters`
/// or adaptive time-budget calibration up to `max_iters`. When `slow_us <= 0.0`, calibrates
/// directly inside `cal_us` with at least `min_iters` iterations.
pub fn measure_us(
  f : () -> Int32,
  max_iters~ : Int32 = 4096,
  cal_us~ : Double = 20000.0,
  samples~ : Int32 = 7,
  slow_us~ : Double = 60000.0,
  slow_iters~ : Int32 = 1,
  med_us~ : Double = 15000.0,
  med_iters~ : Int32 = 3,
  min_iters~ : Int32 = 1,
) -> (Double, Int32) {
  let mut sink = 0
  let (iters, sample_n) = if slow_us > 0.0 {
    let t0 = @mbench.monotonic_clock_start()
    sink = sink ^ f()
    let first_us = @mbench.monotonic_clock_end(t0)
    match pick_samples(first_us, slow_us, slow_iters, med_us, med_iters) {
      Some(pair) => pair
      None => {
        let mut batch = 1
        let mut total = 0
        let cal_start = @mbench.monotonic_clock_start()
        while @mbench.monotonic_clock_end(cal_start) < cal_us &&
              total < max_iters {
          let rem = max_iters - total
          let step = if batch < rem { batch } else { rem }
          for _ in 0..<step {
            sink = sink ^ f()
          }
          total += step
          if batch < 1024 {
            batch = batch * 2
          }
        }
        (if total > 0 { total } else { 1 }, samples)
      }
    }
  } else {
    let t0 = @mbench.monotonic_clock_start()
    let mut n = 0
    while @mbench.monotonic_clock_end(t0) < cal_us || n < min_iters {
      let step = if n < min_iters { 1 } else { 8 }
      for _ in 0..<step {
        sink = sink ^ f()
      }
      n += step
      if n >= max_iters {
        break
      }
    }
    (n, samples)
  }
  let buf : Array[Double] = Array::make(sample_n, 0.0)
  for s in 0..<sample_n {
    let ts = @mbench.monotonic_clock_start()
    for _ in 0..<iters {
      sink = sink ^ f()
    }
    buf[s] = @mbench.monotonic_clock_end(ts) / iters.to_double()
  }
  buf.sort()
  (buf[sample_n / 2], sink)
}

///|
/// Measure median per-iteration duration in microseconds of an async function `f`.
pub async fn measure_async_us(
  f : async () -> Int32,
  max_iters~ : Int32 = 2048,
  cal_us~ : Double = 20000.0,
  samples~ : Int32 = 7,
  slow_us~ : Double = 40000.0,
  slow_iters~ : Int32 = 2,
  med_us~ : Double = 10000.0,
  med_iters~ : Int32 = 4,
) -> (Double, Int32) {
  let t0 = @mbench.monotonic_clock_start()
  let mut sink = f()
  let first_us = @mbench.monotonic_clock_end(t0)
  let (iters, sample_n) = match
    pick_samples(first_us, slow_us, slow_iters, med_us, med_iters) {
    Some(pair) => pair
    None => {
      let mut batch = 1
      let mut total = 0
      let cal_start = @mbench.monotonic_clock_start()
      while @mbench.monotonic_clock_end(cal_start) < cal_us && total < max_iters {
        let rem = max_iters - total
        let step = if batch < rem { batch } else { rem }
        for _ in 0..<step {
          sink = sink ^ f()
        }
        total += step
        if batch < 512 {
          batch = batch * 2
        }
      }
      (if total > 0 { total } else { 1 }, samples)
    }
  }
  let buf : Array[Double] = Array::make(sample_n, 0.0)
  for s in 0..<sample_n {
    let ts = @mbench.monotonic_clock_start()
    for _ in 0..<iters {
      sink = sink ^ f()
    }
    buf[s] = @mbench.monotonic_clock_end(ts) / iters.to_double()
  }
  buf.sort()
  (buf[sample_n / 2], sink)
}

///|
/// Build a deterministic `Bytes` buffer of `length` bytes (`((i * mul + add) & 255).to_byte()`).
pub fn make_bytes(
  length : Int32,
  mul~ : Int32 = 73,
  add~ : Int32 = 19,
) -> Bytes {
  Bytes::makei(length, i => ((i * mul + add) & 255).to_byte())
}

///|
/// Build a deterministic `FixedArray[Byte]` buffer of `length` bytes (`((i * mul + add) & 255).to_byte()`).
pub fn make_fixedarray(
  length : Int32,
  mul~ : Int32 = 73,
  add~ : Int32 = 19,
) -> FixedArray[Byte] {
  FixedArray::makei(length, i => ((i * mul + add) & 255).to_byte())
}

///|
/// Format a single-value timing benchmark metric `{ id, us }`.
pub fn metric_us(id : String, us : Double) -> Json {
  let obj : Map[String, Json] = Map([], capacity=2)
  obj["id"] = Json::string(id)
  obj["us"] = Json::number(us)
  Json::object(obj)
}

///|
/// Format a byte-throughput benchmark metric `{ id, us, bytes }`.
pub fn metric_bytes(id : String, us : Double, bytes : Int32) -> Json {
  let obj : Map[String, Json] = Map([], capacity=3)
  obj["id"] = Json::string(id)
  obj["us"] = Json::number(us)
  obj["bytes"] = Json::number(bytes.to_double())
  Json::object(obj)
}

///|
/// Format a paired comparison benchmark metric `{ id, ours_us, ref_us, bytes }`.
pub fn metric_pair(
  id : String,
  ours_us : Double,
  ref_us : Double,
  bytes : Int32,
) -> Json {
  let obj : Map[String, Json] = Map([], capacity=4)
  obj["id"] = Json::string(id)
  obj["ours_us"] = Json::number(ours_us)
  obj["ref_us"] = Json::number(ref_us)
  obj["bytes"] = Json::number(bytes.to_double())
  Json::object(obj)
}
