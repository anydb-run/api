// End-to-end performance benchmark for `anydb/api/captcha`

///|
fn run_async(f : async () -> Unit noraise) -> Unit = "%async.run"

///|
fn[T] block_on(
  f : async () -> T raise @captcha.CaptchaError,
) -> T raise @captcha.CaptchaError {
  let mut out : T? = None
  let mut err : @captcha.CaptchaError? = None
  run_async(() => {
    try {
      out = Some(f())
    } catch {
      e => err = Some(e)
    }
  })
  match err {
    Some(e) => raise e
    None =>
      match out {
        Some(v) => v
        None => abort("async call did not resolve")
      }
  }
}

///|
fn run_dump() -> Unit {
  let cfg = @captcha.Config::default()
  let salt = Bytes::make(@captcha.SALT_LEN, b'\x42')
  let seed = Bytes::make(@captcha.SEED_LEN, b'\x15')
  let r = try! @captcha.generate_round(cfg, salt, seed, 0)
  println("captcha_318x318x12 " + @crypto.hex_encode(r.webp))
}

///|
fn run_benchmarks() -> Unit {
  let cfg = @captcha.Config::default()
  let salt = Bytes::make(@captcha.SALT_LEN, b'\x42')
  let seed = Bytes::make(@captcha.SEED_LEN, b'\x15')
  let round0 = try! @captcha.generate_round(cfg, salt, seed, 0)
  let targets = try! @captcha.targets(cfg, salt, seed, 2)
  let clicks : Array[@captcha.Click] = targets.map(t => { x: t.cx, y: t.cy, })

  // Pre-decode frames to isolate pure WebP animation encode time vs total generate time
  let dec = try! @webp.AnimDecoder(round0.webp, layout=Rgb8)
  let frames : Array[FixedArray[Byte]] = []
  while (try! dec.next_frame()) is Some(f) {
    let fa = FixedArray::make(318 * 318 * 3, b'\x00')
    fa.blit_from_bytes(0, f.pixels, 0, 318 * 318 * 3)
    frames.push(fa)
  }
  let enc_cfg = @webp.EncodeConfig::lossy(quality=cfg.quality, effort=1)

  let (gen_us, s1) = @bench_util.measure_us(
    () => (try! @captcha.generate_round(cfg, salt, seed, 0)).webp.length(),
    slow_us=0.0,
    cal_us=40000.0,
    min_iters=2,
    max_iters=512,
    samples=9,
  )
  let (webp_enc_us, s2) = @bench_util.measure_us(
    () => {
      let enc = try! @webp.AnimEncoder(
        318,
        318,
        minimize_size=false,
        config=enc_cfg,
      )
      for fr in frames {
        try! enc.add_frame_fixedarray(fr, Rgb8, 80)
      }
      (try! enc.finalize()).length()
    },
    slow_us=0.0,
    cal_us=40000.0,
    min_iters=2,
    max_iters=512,
    samples=9,
  )
  let (target_us, s3) = @bench_util.measure_us(
    () => (try! @captcha.targets(cfg, salt, seed, 2)).length(),
    slow_us=0.0,
    cal_us=40000.0,
    min_iters=2,
    max_iters=512,
    samples=9,
  )
  let store = @captcha.MemStore()
  let cap = try! @captcha.Captcha(store, salt, config={ ..cfg, round_count: 2, })
  let (verify_us, s4) = @bench_util.measure_us(
    () => {
      try! block_on(() => {
        @captcha.Store::put(store, seed, ttl_s=600)
        cap.verify(seed, clicks)
      })
      1
    },
    slow_us=0.0,
    cal_us=40000.0,
    min_iters=2,
    max_iters=512,
    samples=9,
  )

  let root : Map[String, Json] = Map([], capacity=7)
  root["sink"] = Json::number((s1 ^ s2 ^ s3 ^ s4).to_double())
  root["generate_round_us"] = Json::number(gen_us)
  root["webp_encode_us"] = Json::number(webp_enc_us)
  root["render_only_us"] = Json::number(
    if gen_us > webp_enc_us {
      gen_us - webp_enc_us
    } else {
      0.0
    },
  )
  root["target_li_2r_us"] = Json::number(target_us)
  root["verify_2r_us"] = Json::number(verify_us)
  root["webp_bytes"] = Json::number(round0.webp.length().to_double())
  println(Json::object(root).stringify())
}

///|
fn main {
  let args = @env.args()
  if args.length() >= 2 && args[1] == "--dump" {
    run_dump()
  } else {
    run_benchmarks()
  }
}
