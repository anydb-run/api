// Performance benchmark & conformance CLI for `anydb/api/webp`

///|
fn psnr_rgb_fixed(
  ref_px : FixedArray[Byte],
  dec_px : Bytes,
  n : Int32,
  bpp : Int32,
) -> Double {
  let mut sse = 0.0
  let mut cnt = 0
  for i = 0; i < n; i = i + 1 {
    if bpp == 4 && (i & 3) == 3 {
      continue
    }
    let d = ref_px.unsafe_get(i).to_int() - dec_px.unsafe_get(i).to_int()
    sse += (d * d).to_double()
    cnt += 1
  }
  if sse == 0.0 {
    return 99.0
  }
  10.0 * @math.log10(255.0 * 255.0 / (sse / cnt.to_double()))
}

///|
fn metric_json(
  id : String,
  enc_us : Double,
  dec_us : Double,
  size : Int32,
  psnr : Double,
) -> Json {
  let obj : Map[String, Json] = Map([], capacity=5)
  obj["id"] = Json::string(id)
  obj["enc_us"] = Json::number(enc_us)
  obj["dec_us"] = Json::number(dec_us)
  obj["size"] = Json::number(size.to_double())
  obj["psnr"] = Json::number(psnr)
  Json::object(obj)
}

///|
fn encode_anim_sample(
  frames : Array[FixedArray[Byte]],
  w : Int32,
  h : Int32,
  layout : @webp.PixelLayout,
  dur_ms : Int32,
  minimize_size : Bool,
  config : @webp.EncodeConfig,
) -> Bytes raise @webp.WebpError {
  let enc = @webp.AnimEncoder(w, h, minimize_size~, config~)
  for f in frames {
    enc.add_frame_fixedarray(f, layout, dur_ms)
  }
  enc.finalize()
}

///|
fn decode_anim_sample(
  data : Bytes,
  layout : @webp.PixelLayout,
) -> Int32 raise @webp.WebpError {
  let dec = @webp.AnimDecoder(data, layout~)
  let mut sum = 0
  while dec.next_frame() is Some(f) {
    sum += f.pixels.length()
  }
  sum
}

///|
fn run_benchmarks() -> Unit raise @webp.WebpError {
  let w = 512
  let h = 384
  let photo = gen_photo_rgb(w, h)
  let ui = gen_ui_rgba(w, h)
  let anim_lossy_frames = gen_anim_lossy_frames(318, 318, 12)
  let anim_ll_frames = gen_anim_lossless_frames(128, 128, 8)

  let results : Array[Json] = []
  let mut sink = 0

  // 1. VP8 lossy RGB 512x384 q=75 e=1
  let cfg_vp8 = @webp.EncodeConfig::lossy(quality=75, effort=1)
  let b_vp8 = @webp.encode_rgb_fixedarray(photo, w, h, config=cfg_vp8)
  let d_vp8 = @webp.decode_rgb(b_vp8)
  let psnr_vp8 = psnr_rgb_fixed(photo, d_vp8.pixels, w * h * 3, 3)
  let (e_vp8, s1) = @bench_util.measure_us(
    () => {
      (try! @webp.encode_rgb_fixedarray(photo, w, h, config=cfg_vp8)).length()
    },
    slow_us=0.0,
    cal_us=40000.0,
    min_iters=2,
    max_iters=512,
    samples=9,
  )
  let (dec_vp8, s2) = @bench_util.measure_us(
    () => (try! @webp.decode_rgb(b_vp8)).pixels.length(),
    slow_us=0.0,
    cal_us=40000.0,
    min_iters=2,
    max_iters=512,
    samples=9,
  )
  results.push(
    metric_json("photo_512x384_lossy", e_vp8, dec_vp8, b_vp8.length(), psnr_vp8),
  )
  sink = sink ^ s1 ^ s2

  // 2. VP8L lossless RGB 512x384 e=1
  let cfg_vp8l = @webp.EncodeConfig::lossless(effort=1)
  let b_vp8l = @webp.encode_rgb_fixedarray(photo, w, h, config=cfg_vp8l)
  let d_vp8l = @webp.decode_rgb(b_vp8l)
  guard d_vp8l.pixels == Bytes::from_array(photo) else {
    abort("photo lossless mismatch")
  }
  let (e_vp8l, s3) = @bench_util.measure_us(
    () => {
      (try! @webp.encode_rgb_fixedarray(photo, w, h, config=cfg_vp8l)).length()
    },
    slow_us=0.0,
    cal_us=40000.0,
    min_iters=2,
    max_iters=512,
    samples=9,
  )
  let (dec_vp8l, s4) = @bench_util.measure_us(
    () => (try! @webp.decode_rgb(b_vp8l)).pixels.length(),
    slow_us=0.0,
    cal_us=40000.0,
    min_iters=2,
    max_iters=512,
    samples=9,
  )
  results.push(
    metric_json(
      "photo_512x384_lossless",
      e_vp8l,
      dec_vp8l,
      b_vp8l.length(),
      99.0,
    ),
  )
  sink = sink ^ s3 ^ s4

  // 3. UI RGBA lossy 512x384 q=80 e=1 (VP8X + ALPH + VP8)
  let cfg_ui_l = @webp.EncodeConfig::lossy(quality=80, effort=1)
  let b_ui_l = @webp.encode_rgba_fixedarray(ui, w, h, config=cfg_ui_l)
  let d_ui_l = @webp.decode_rgba(b_ui_l)
  let psnr_ui_l = psnr_rgb_fixed(ui, d_ui_l.pixels, w * h * 4, 4)
  let (e_ui_l, s5) = @bench_util.measure_us(
    () => {
      (try! @webp.encode_rgba_fixedarray(ui, w, h, config=cfg_ui_l)).length()
    },
    slow_us=0.0,
    cal_us=40000.0,
    min_iters=2,
    max_iters=512,
    samples=9,
  )
  let (dec_ui_l, s6) = @bench_util.measure_us(
    () => (try! @webp.decode_rgba(b_ui_l)).pixels.length(),
    slow_us=0.0,
    cal_us=40000.0,
    min_iters=2,
    max_iters=512,
    samples=9,
  )
  results.push(
    metric_json(
      "ui_512x384_rgba_lossy",
      e_ui_l,
      dec_ui_l,
      b_ui_l.length(),
      psnr_ui_l,
    ),
  )
  sink = sink ^ s5 ^ s6

  // 4. UI RGBA lossless 512x384 e=1
  let b_ui_ll = @webp.encode_rgba_fixedarray(ui, w, h, config=cfg_vp8l)
  let d_ui_ll = @webp.decode_rgba(b_ui_ll)
  guard d_ui_ll.pixels == Bytes::from_array(ui) else {
    abort("ui lossless mismatch")
  }
  let (e_ui_ll, s7) = @bench_util.measure_us(
    () => {
      (try! @webp.encode_rgba_fixedarray(ui, w, h, config=cfg_vp8l)).length()
    },
    slow_us=0.0,
    cal_us=40000.0,
    min_iters=2,
    max_iters=512,
    samples=9,
  )
  let (dec_ui_ll, s8) = @bench_util.measure_us(
    () => (try! @webp.decode_rgba(b_ui_ll)).pixels.length(),
    slow_us=0.0,
    cal_us=40000.0,
    min_iters=2,
    max_iters=512,
    samples=9,
  )
  results.push(
    metric_json(
      "ui_512x384_rgba_lossless",
      e_ui_ll,
      dec_ui_ll,
      b_ui_ll.length(),
      99.0,
    ),
  )
  sink = sink ^ s7 ^ s8

  // 5. Animated lossy 318x318 x 12 q=35 (CAPTCHA workload)
  let cfg_anim_l = @webp.EncodeConfig::lossy(quality=35, effort=1)
  let b_anim_l = encode_anim_sample(
    anim_lossy_frames,
    318,
    318,
    Rgb8,
    80,
    false,
    cfg_anim_l,
  )
  let (e_al, s9) = @bench_util.measure_us(
    () => {
      (try! encode_anim_sample(
        anim_lossy_frames,
        318,
        318,
        Rgb8,
        80,
        false,
        cfg_anim_l,
      )).length()
    },
    slow_us=0.0,
    cal_us=40000.0,
    min_iters=2,
    max_iters=512,
    samples=9,
  )
  let (dec_al, s10) = @bench_util.measure_us(
    () => try! decode_anim_sample(b_anim_l, Rgb8),
    slow_us=0.0,
    cal_us=40000.0,
    min_iters=2,
    max_iters=512,
    samples=9,
  )
  let adec0 = @webp.AnimDecoder(b_anim_l, layout=Rgb8)
  let f0 = adec0.next_frame().unwrap()
  let psnr_al = psnr_rgb_fixed(
    anim_lossy_frames[0],
    f0.pixels,
    318 * 318 * 3,
    3,
  )
  results.push(
    metric_json(
      "anim_318x318x12_lossy",
      e_al,
      dec_al,
      b_anim_l.length(),
      psnr_al,
    ),
  )
  sink = sink ^ s9 ^ s10

  // 6. Animated lossless 128x128 x 8 (minimize_size=true)
  let b_anim_ll = encode_anim_sample(
    anim_ll_frames,
    128,
    128,
    Rgba8,
    60,
    true,
    cfg_vp8l,
  )
  let (e_all, s11) = @bench_util.measure_us(
    () => {
      (try! encode_anim_sample(
        anim_ll_frames,
        128,
        128,
        Rgba8,
        60,
        true,
        cfg_vp8l,
      )).length()
    },
    slow_us=0.0,
    cal_us=40000.0,
    min_iters=2,
    max_iters=512,
    samples=9,
  )
  let (dec_all, s12) = @bench_util.measure_us(
    () => try! decode_anim_sample(b_anim_ll, Rgba8),
    slow_us=0.0,
    cal_us=40000.0,
    min_iters=2,
    max_iters=512,
    samples=9,
  )
  results.push(
    metric_json(
      "anim_128x128x8_lossless",
      e_all,
      dec_all,
      b_anim_ll.length(),
      99.0,
    ),
  )
  sink = sink ^ s11 ^ s12

  let root : Map[String, Json] = Map([], capacity=2)
  root["sink"] = Json::number(sink.to_double())
  root["benchmarks"] = Json::array(results)
  println(Json::object(root).stringify())
}

///|
fn run_dump() -> Unit raise @webp.WebpError {
  let w = 512
  let h = 384
  let photo = gen_photo_rgb(w, h)
  let ui = gen_ui_rgba(w, h)
  let anim_l = gen_anim_lossy_frames(318, 318, 12)
  let anim_ll = gen_anim_lossless_frames(128, 128, 8)
  let b1 = @webp.encode_rgb_fixedarray(
    photo,
    w,
    h,
    config=@webp.EncodeConfig::lossy(quality=75, effort=1),
  )
  let b2 = @webp.encode_rgb_fixedarray(
    photo,
    w,
    h,
    config=@webp.EncodeConfig::lossless(effort=1),
  )
  let b3 = @webp.encode_rgba_fixedarray(
    ui,
    w,
    h,
    config=@webp.EncodeConfig::lossy(quality=80, effort=1),
  )
  let b4 = @webp.encode_rgba_fixedarray(
    ui,
    w,
    h,
    config=@webp.EncodeConfig::lossless(effort=1),
  )
  let b5 = encode_anim_sample(
    anim_l,
    318,
    318,
    Rgb8,
    80,
    false,
    @webp.EncodeConfig::lossy(quality=35, effort=1),
  )
  let b6 = encode_anim_sample(
    anim_ll,
    128,
    128,
    Rgba8,
    60,
    true,
    @webp.EncodeConfig::lossless(effort=1),
  )
  println("photo_512x384_lossy " + @crypto.hex_encode(b1))
  println("photo_512x384_lossless " + @crypto.hex_encode(b2))
  println("ui_512x384_rgba_lossy " + @crypto.hex_encode(b3))
  println("ui_512x384_rgba_lossless " + @crypto.hex_encode(b4))
  println("anim_318x318x12_lossy " + @crypto.hex_encode(b5))
  println("anim_128x128x8_lossless " + @crypto.hex_encode(b6))
}

///|
fn run_verify(id : String, hex : String) -> Unit raise @webp.WebpError {
  let raw = try! @crypto.hex_decode(hex)
  match id {
    "photo_512x384_lossy" => {
      let ref_px = gen_photo_rgb(512, 384)
      let dec = @webp.decode_rgb(raw)
      let psnr = psnr_rgb_fixed(ref_px, dec.pixels, 512 * 384 * 3, 3)
      println("OK photo_512x384_lossy psnr=" + psnr.to_string())
      if psnr < 30.0 {
        abort("low psnr")
      }
    }
    "photo_512x384_lossless" => {
      let ref_px = gen_photo_rgb(512, 384)
      let dec = @webp.decode_rgb(raw)
      guard dec.pixels == Bytes::from_array(ref_px) else {
        abort("lossless mismatch")
      }
      println("OK photo_512x384_lossless exact=1")
    }
    "photo_256x192_lossless" => {
      let ref_px = gen_photo_rgb(256, 192)
      let dec = @webp.decode_rgb(raw)
      guard dec.pixels == Bytes::from_array(ref_px) else {
        abort("lossless 256 mismatch")
      }
      println("OK photo_256x192_lossless exact=1")
    }
    "ui_512x384_rgba_lossy" => {
      let ref_px = gen_ui_rgba(512, 384)
      let dec = @webp.decode_rgba(raw)
      for i = 0; i < 512 * 384; i = i + 1 {
        guard dec.pixels.unsafe_get(i * 4 + 3) == ref_px.unsafe_get(i * 4 + 3) else {
          abort("alpha mismatch")
        }
      }
      let psnr = psnr_rgb_fixed(ref_px, dec.pixels, 512 * 384 * 4, 4)
      println("OK ui_512x384_rgba_lossy psnr=" + psnr.to_string())
      if psnr < 26.0 {
        abort("low ui psnr")
      }
    }
    "ui_512x384_rgba_lossless" => {
      let ref_px = gen_ui_rgba(512, 384)
      let dec = @webp.decode_rgba(raw)
      guard dec.pixels == Bytes::from_array(ref_px) else {
        abort("ui lossless mismatch")
      }
      println("OK ui_512x384_rgba_lossless exact=1")
    }
    "anim_318x318x12_lossy" => {
      let refs = gen_anim_lossy_frames(318, 318, 12)
      let dec = @webp.AnimDecoder(raw, layout=Rgb8)
      guard dec.frame_count() == 12 else { abort("frame_count != 12") }
      let mut min_psnr = 99.0
      for i = 0; i < 12; i = i + 1 {
        let f = dec.next_frame().unwrap()
        let p = psnr_rgb_fixed(refs[i], f.pixels, 318 * 318 * 3, 3)
        if p < min_psnr {
          min_psnr = p
        }
      }
      println("OK anim_318x318x12_lossy min_psnr=" + min_psnr.to_string())
      if min_psnr < 28.0 {
        abort("low anim lossy psnr")
      }
    }
    "anim_128x128x8_lossless" => {
      let refs = gen_anim_lossless_frames(128, 128, 8)
      let dec = @webp.AnimDecoder(raw, layout=Rgba8)
      guard dec.frame_count() == 8 else { abort("frame_count != 8") }
      for i = 0; i < 8; i = i + 1 {
        let f = dec.next_frame().unwrap()
        guard f.pixels == Bytes::from_array(refs[i][:]) else {
          abort("anim lossless frame mismatch")
        }
      }
      println("OK anim_128x128x8_lossless exact=1")
    }
    _ => abort("unknown id: " + id)
  }
}

///|
fn main {
  let args = @env.args()
  if args.length() >= 2 && args[1] == "--dump" {
    try! run_dump()
  } else if args.length() >= 2 && args[1] == "--competitors" {
    run_competitors()
  } else if args.length() >= 4 && args[1] == "--verify" {
    run_verify(args[2], args[3]) catch {
      e => {
        let msg = match e {
          InvalidHeader => "InvalidHeader"
          InvalidBitstream => "InvalidBitstream"
          InvalidDimensions => "InvalidDimensions"
          UnsupportedFeature => "UnsupportedFeature"
          InvalidConfig => "InvalidConfig"
          TruncatedInput => "TruncatedInput"
        }
        println("ERR " + args[2] + " " + msg)
        abort("verify failed")
      }
    }
  } else {
    try! run_benchmarks()
  }
}
