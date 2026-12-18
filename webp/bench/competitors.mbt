// Pure MoonBit competitor WebP benchmark harness (`moonbitstack/moonimage`, `mizchi/image`, `WENwenZU/moon-webp`)

///|
fn fixed_rgb_to_rgba_bytes(
  src : FixedArray[Byte],
  w : Int32,
  h : Int32,
) -> Bytes {
  let total = w * h
  let out = FixedArray::make(total * 4, b'\xff')
  for i = 0; i < total; i = i + 1 {
    out.unsafe_set(i * 4, src.unsafe_get(i * 3))
    out.unsafe_set(i * 4 + 1, src.unsafe_get(i * 3 + 1))
    out.unsafe_set(i * 4 + 2, src.unsafe_get(i * 3 + 2))
  }
  Bytes::from_array(out)
}

///|
fn psnr_any_bytes(
  ref_rgb_or_rgba : FixedArray[Byte],
  ref_bpp : Int32,
  dec : Bytes,
  dec_bpp : Int32,
  pix_cnt : Int32,
) -> Double {
  let mut sse = 0.0
  let mut cnt = 0
  for i = 0; i < pix_cnt; i = i + 1 {
    let ro = i * ref_bpp
    let do_ = i * dec_bpp
    for c = 0; c < 3; c = c + 1 {
      let d = ref_rgb_or_rgba.unsafe_get(ro + c).to_int() -
        dec.unsafe_get(do_ + c).to_int()
      sse += (d * d).to_double()
      cnt += 1
    }
  }
  if sse == 0.0 {
    return 99.0
  }
  10.0 * @math.log10(255.0 * 255.0 / (sse / cnt.to_double()))
}

///|
fn comp_json(
  lib : String,
  id : String,
  enc_us : Double,
  dec_us : Double,
  size : Int32,
  psnr : Double,
  note : String,
) -> Json {
  let obj : Map[String, Json] = Map([], capacity=7)
  obj["lib"] = Json::string(lib)
  obj["id"] = Json::string(id)
  obj["enc_us"] = Json::number(enc_us)
  obj["dec_us"] = Json::number(dec_us)
  obj["size"] = Json::number(size.to_double())
  obj["psnr"] = Json::number(psnr)
  obj["note"] = Json::string(note)
  Json::object(obj)
}

///|
fn mi_bench_static(
  lib : String,
  id : String,
  img : @miraster.Image,
  lossy_q : Int32,
  ref_fa : FixedArray[Byte],
  ref_bpp : Int32,
  w : Int32,
  h : Int32,
  results : Array[Json],
) -> Int32 {
  let mut sink = 0
  let b = if lossy_q >= 0 {
    @miwebp.encode_lossy(img, quality=lossy_q)
  } else {
    @miwebp.encode_lossless(img)
  }
  let (enc_us, se) = @bench_util.measure_us(
    () => {
      if lossy_q >= 0 {
        @miwebp.encode_lossy(img, quality=lossy_q).length()
      } else {
        @miwebp.encode_lossless(img).length()
      }
    },
    cal_us=25000.0,
    max_iters=256,
    med_iters=2,
  )
  sink = sink ^ se
  let mut dec_us = -1.0
  let mut psnr = if lossy_q >= 0 { 0.0 } else { 99.0 }
  try {
    let dimg = @miwebp.decode(b)
    if lossy_q >= 0 {
      let dec_bpp : Int32 = if dimg.format.has_alpha() { 4 } else { 3 }
      psnr = psnr_any_bytes(ref_fa, ref_bpp, dimg.pixels, dec_bpp, w * h)
    }
    let (dt, sd) = @bench_util.measure_us(
      () => (try! @miwebp.decode(b)).pixels.length(),
      cal_us=25000.0,
      max_iters=256,
      med_iters=2,
    )
    dec_us = dt
    sink = sink ^ sd
  } catch {
    _ => ()
  }
  results.push(comp_json(lib, id, enc_us, dec_us, b.length(), psnr, "ok"))
  sink
}

///|
fn mi_bench_anim(
  id : String,
  anim : @miraster.Animation,
  note : String,
  results : Array[Json],
) -> Int32 {
  let mut sink = 0
  try {
    let b = @miwebp.encode_animation(anim)
    let (enc_us, se) = @bench_util.measure_us(
      () => (try! @miwebp.encode_animation(anim)).length(),
      cal_us=25000.0,
      max_iters=256,
      med_iters=2,
    )
    sink = sink ^ se
    let mut dec_us = -1.0
    try {
      let _ = @miwebp.decode_animation(b)
      let (dt, sd) = @bench_util.measure_us(
        () => (try! @miwebp.decode_animation(b)).frames.length(),
        cal_us=25000.0,
        max_iters=256,
        med_iters=2,
      )
      dec_us = dt
      sink = sink ^ sd
    } catch {
      _ => ()
    }
    results.push(
      comp_json("moonimage", id, enc_us, dec_us, b.length(), 99.0, note),
    )
  } catch {
    _ => results.push(comp_json("moonimage", id, -1.0, -1.0, 0, 0.0, "err"))
  }
  sink
}

///|
fn mz_bench_static(
  id : String,
  img : @mimg.ImageData,
  lossy_q : Int32,
  ref_fa : FixedArray[Byte],
  ref_bpp : Int32,
  w : Int32,
  h : Int32,
  results : Array[Json],
) -> Int32 {
  let mut sink = 0
  try {
    let b = if lossy_q >= 0 {
      @mimg.encode_webp_lossy(img, quality=lossy_q)
    } else {
      @mimg.encode_webp(img)
    }
    let (enc_us, se) = @bench_util.measure_us(
      () => {
        if lossy_q >= 0 {
          (try! @mimg.encode_webp_lossy(img, quality=lossy_q)).length()
        } else {
          (try! @mimg.encode_webp(img)).length()
        }
      },
      cal_us=25000.0,
      max_iters=256,
      med_iters=2,
    )
    sink = sink ^ se
    let mut dec_us = -1.0
    let mut psnr = if lossy_q >= 0 { 0.0 } else { 99.0 }
    try {
      let dimg = @mimg.decode_webp(b)
      if lossy_q >= 0 {
        psnr = psnr_any_bytes(ref_fa, ref_bpp, dimg.data, 4, w * h)
      }
      let (dt, sd) = @bench_util.measure_us(
        () => (try! @mimg.decode_webp(b)).data.length(),
        cal_us=25000.0,
        max_iters=256,
        med_iters=2,
      )
      dec_us = dt
      sink = sink ^ sd
    } catch {
      _ => ()
    }
    results.push(
      comp_json("mizchi/image", id, enc_us, dec_us, b.length(), psnr, "ok"),
    )
  } catch {
    _ => results.push(comp_json("mizchi/image", id, -1.0, -1.0, 0, 0.0, "err"))
  }
  sink
}

///|
fn mz_bench_anim(
  id : String,
  anim : @mimg.Animation,
  note : String,
  results : Array[Json],
) -> Int32 {
  let mut sink = 0
  try {
    let b = @mimg.encode_webp_animation(anim)
    let (enc_us, se) = @bench_util.measure_us(
      () => (try! @mimg.encode_webp_animation(anim)).length(),
      cal_us=25000.0,
      max_iters=256,
      med_iters=2,
    )
    sink = sink ^ se
    let mut dec_us = -1.0
    try {
      let _ = @mimg.decode_webp_frames(b)
      let (dt, sd) = @bench_util.measure_us(
        () => (try! @mimg.decode_webp_frames(b)).frames.length(),
        cal_us=25000.0,
        max_iters=256,
        med_iters=2,
      )
      dec_us = dt
      sink = sink ^ sd
    } catch {
      _ => ()
    }
    results.push(
      comp_json("mizchi/image", id, enc_us, dec_us, b.length(), 99.0, note),
    )
  } catch {
    _ => results.push(comp_json("mizchi/image", id, -1.0, -1.0, 0, 0.0, "err"))
  }
  sink
}

///|
fn ww_bench_static(id : String, b : Bytes, results : Array[Json]) -> Int32 {
  let mut sink = 0
  let mut dec_us = -1.0
  try {
    let _ = @wwebp.decode_webp(b)
    let (dt, sd) = @bench_util.measure_us(
      () => (try! @wwebp.decode_webp(b)).pixels.length(),
      cal_us=25000.0,
      max_iters=256,
      med_iters=2,
    )
    dec_us = dt
    sink = sink ^ sd
  } catch {
    _ => ()
  }
  results.push(
    comp_json("moon-webp", id, -1.0, dec_us, b.length(), 99.0, "decode_only"),
  )
  sink
}

///|
fn run_competitors() -> Unit {
  let w = 512
  let h = 384
  let photo_fa = gen_photo_rgb(w, h)
  let photo_rgb_b = Bytes::from_array(photo_fa)
  let photo_rgba_b = fixed_rgb_to_rgba_bytes(photo_fa, w, h)
  let ui_fa = gen_ui_rgba(w, h)
  let ui_rgba_b = Bytes::from_array(ui_fa)
  let anim_lossy_frames = gen_anim_lossy_frames(318, 318, 12)
  let anim_ll_frames = gen_anim_lossless_frames(128, 128, 8)

  let b_webp_vp8l = try! @webp.encode_rgb_fixedarray(
    photo_fa,
    w,
    h,
    config=@webp.EncodeConfig::lossless(effort=1),
  )
  let b_webp_ui_ll = try! @webp.encode_rgba_fixedarray(
    ui_fa,
    w,
    h,
    config=@webp.EncodeConfig::lossless(effort=1),
  )
  let b_webp_anim_ll = try! encode_anim_sample(
    anim_ll_frames,
    128,
    128,
    Rgba8,
    60,
    true,
    @webp.EncodeConfig::lossless(effort=1),
  )

  let results : Array[Json] = []
  let mut sink = 0

  // 1. moonbitstack/moonimage@0.3.1
  let mi_photo_rgb = try! @miraster.Image::of(w, h, Rgb8, photo_rgb_b)
  let mi_ui_rgba = try! @miraster.Image::of(w, h, Rgba8, ui_rgba_b)
  sink = sink ^
    mi_bench_static(
      "moonimage", "photo_512x384_lossy", mi_photo_rgb, 75, photo_fa, 3, w, h, results,
    )
  sink = sink ^
    mi_bench_static(
      "moonimage", "photo_512x384_lossless", mi_photo_rgb, -1, photo_fa, 3, w, h,
      results,
    )
  sink = sink ^
    mi_bench_static(
      "moonimage", "ui_512x384_rgba_lossy", mi_ui_rgba, 80, ui_fa, 4, w, h, results,
    )
  sink = sink ^
    mi_bench_static(
      "moonimage", "ui_512x384_rgba_lossless", mi_ui_rgba, -1, ui_fa, 4, w, h, results,
    )
  let mi_ll_frames : Array[@miraster.Frame] = anim_ll_frames.map(f => {
    let img = try! @miraster.Image::of(128, 128, Rgba8, Bytes::from_array(f))
    @miraster.Frame::new(img, delay=60)
  })
  sink = sink ^
    mi_bench_anim(
      "anim_128x128x8_lossless",
      @miraster.Animation::new(128, 128, mi_ll_frames),
      "ok",
      results,
    )
  let mi_l_frames : Array[@miraster.Frame] = anim_lossy_frames.map(f => {
    let img = try! @miraster.Image::of(318, 318, Rgb8, Bytes::from_array(f))
    @miraster.Frame::new(img, delay=80)
  })
  sink = sink ^
    mi_bench_anim(
      "anim_318x318x12_lossy",
      @miraster.Animation::new(318, 318, mi_l_frames),
      "lossless_only",
      results,
    )

  // 2. mizchi/image@0.5.0
  let mz_photo : @mimg.ImageData = { width: w, height: h, data: photo_rgba_b, }
  let mz_ui : @mimg.ImageData = { width: w, height: h, data: ui_rgba_b, }
  sink = sink ^
    mz_bench_static(
      "photo_512x384_lossy", mz_photo, 75, photo_fa, 3, w, h, results,
    )
  sink = sink ^
    mz_bench_static(
      "photo_512x384_lossless", mz_photo, -1, photo_fa, 3, w, h, results,
    )
  sink = sink ^
    mz_bench_static("ui_512x384_rgba_lossy", mz_ui, 80, ui_fa, 4, w, h, results)
  sink = sink ^
    mz_bench_static(
      "ui_512x384_rgba_lossless", mz_ui, -1, ui_fa, 4, w, h, results,
    )
  let mz_ll_frames : Array[@mimg.AnimationFrame] = anim_ll_frames.map(f => {
    image: { width: 128, height: 128, data: Bytes::from_array(f), },
    delay_ms: 60,
  })
  sink = sink ^
    mz_bench_anim(
      "anim_128x128x8_lossless",
      { width: 128, height: 128, frames: mz_ll_frames, plays: 0, },
      "ok",
      results,
    )
  let mz_l_frames : Array[@mimg.AnimationFrame] = anim_lossy_frames.map(f => {
    image: {
      width: 318,
      height: 318,
      data: fixed_rgb_to_rgba_bytes(f, 318, 318),
    },
    delay_ms: 80,
  })
  sink = sink ^
    mz_bench_anim(
      "anim_318x318x12_lossy",
      { width: 318, height: 318, frames: mz_l_frames, plays: 0, },
      "lossless_only",
      results,
    )

  // 3. WENwenZU/moon-webp@0.1.2 (lossless VP8L decoder)
  sink = sink ^ ww_bench_static("photo_512x384_lossless", b_webp_vp8l, results)
  sink = sink ^
    ww_bench_static("ui_512x384_rgba_lossless", b_webp_ui_ll, results)
  let mut ww_d_anim = -1.0
  try {
    let _ = @wwebp.decode_animation(b_webp_anim_ll)
    let (dt, sd) = @bench_util.measure_us(
      () => (try! @wwebp.decode_animation(b_webp_anim_ll)).frames.length(),
      cal_us=25000.0,
      max_iters=256,
      med_iters=2,
    )
    ww_d_anim = dt
    sink = sink ^ sd
  } catch {
    _ => ()
  }
  results.push(
    comp_json(
      "moon-webp",
      "anim_128x128x8_lossless",
      -1.0,
      ww_d_anim,
      b_webp_anim_ll.length(),
      99.0,
      "decode_only",
    ),
  )

  let root : Map[String, Json] = Map([], capacity=2)
  root["sink"] = Json::number(sink.to_double())
  root["competitors"] = Json::array(results)
  println(Json::object(root).stringify())
}
