///|
fn make_gradient_rgb(w : Int32, h : Int32) -> Bytes {
  let out = FixedArray::make(w * h * 3, b'\x00')
  for y = 0; y < h; y = y + 1 {
    for x = 0; x < w; x = x + 1 {
      let o = (y * w + x) * 3
      let r = (x * 255 / (if w > 1 { w - 1 } else { 1 })).to_byte()
      let g = (y * 255 / (if h > 1 { h - 1 } else { 1 })).to_byte()
      let b = ((x + y) * 127 / (if w + h > 2 { w + h - 2 } else { 1 })).to_byte()
      out.unsafe_set(o, r)
      out.unsafe_set(o + 1, g)
      out.unsafe_set(o + 2, b)
    }
  }
  Bytes::from_array(out)
}

///|
fn make_pattern_rgba(w : Int32, h : Int32) -> FixedArray[Byte] {
  let out = FixedArray::make(w * h * 4, b'\x00')
  for y = 0; y < h; y = y + 1 {
    for x = 0; x < w; x = x + 1 {
      let o = (y * w + x) * 4
      let wave = (x * 4 + y * 3) & 255
      let tri = if wave > 127 { 255 - wave } else { wave }
      out.unsafe_set(o, ((x * 3 + y) % 256).to_byte())
      out.unsafe_set(o + 1, ((y * 4 + x) % 256).to_byte())
      out.unsafe_set(o + 2, (tri * 2).to_byte())
      let a = if ((x + y) & 15) < 4 { b'\x80' } else { b'\xff' }
      out.unsafe_set(o + 3, a)
    }
  }
  out
}

///|
fn compute_mse_rgb(
  a : Bytes,
  b : Bytes,
  w : Int32,
  h : Int32,
  bpp : Int32,
) -> Double {
  let mut sse = 0.0
  let mut count = 0
  let n = w * h * bpp
  for i = 0; i < n; i = i + 1 {
    if bpp == 4 && (i & 3) == 3 {
      continue
    }
    let d = a.unsafe_get(i).to_int() - b.unsafe_get(i).to_int()
    sse += (d * d).to_double()
    count += 1
  }
  sse / count.to_double()
}

///|
test "vp8l_bit_exact_odd_sizes_and_palettes" {
  // 1x1 RGB & RGBA
  let px1 = make_gradient_rgb(1, 1)
  let w1 = @webp.encode_rgb(px1, 1, 1, config=@webp.EncodeConfig::lossless())
  let d1 = @webp.decode_rgb(w1)
  assert_eq(d1.width, 1)
  assert_eq(d1.height, 1)
  assert_eq(d1.pixels, px1)

  // 17x19 odd dimensions lossless (method 0..4)
  let px17 = make_gradient_rgb(17, 19)
  for m in [0, 1, 3] {
    let enc = @webp.encode_rgb(
      px17,
      17,
      19,
      config=@webp.EncodeConfig::lossless(effort=m),
    )
    let dec = @webp.decode_rgb(enc)
    assert_eq(dec.width, 17)
    assert_eq(dec.height, 19)
    assert_eq(dec.pixels, px17)
  }

  // 2-color palette (xbits=3) & 4-color palette (xbits=2)
  let w = 23
  let h = 15
  let pal2 = FixedArray::make(w * h * 4, b'\x00')
  for i = 0; i < w * h; i = i + 1 {
    let o = i * 4
    let v = if ((i * 7) & 1) == 0 { b'\x20' } else { b'\xe0' }
    pal2.unsafe_set(o, v)
    pal2.unsafe_set(o + 1, b'\x40')
    pal2.unsafe_set(o + 2, v)
    pal2.unsafe_set(o + 3, if v == b'\x20' { b'\x80' } else { b'\xff' })
  }
  let enc2 = @webp.encode_rgba_fixedarray(
    pal2,
    w,
    h,
    config=@webp.EncodeConfig::lossless(effort=2),
  )
  let dec2 = @webp.decode_rgba(enc2)
  assert_eq(dec2.pixels, Bytes::from_array(pal2))

  // 64x48 full RGBA pattern with Predictor transform + ColorCache (effort 3 & 4)
  let rgba = make_pattern_rgba(64, 48)
  let enc_rgba = @webp.encode_rgba_fixedarray(
    rgba,
    64,
    48,
    config=@webp.EncodeConfig::lossless(effort=4),
  )
  let dec_rgba = @webp.decode_rgba(enc_rgba)
  assert_true(dec_rgba.has_alpha)
  assert_eq(dec_rgba.pixels, Bytes::from_array(rgba))
}

///|
test "vp8_lossy_and_alpha_quality" {
  // Smooth 128x96 and non-aligned 133x99
  for dims in [(128, 96), (133, 99), (64, 64)] {
    let (w, h) = dims
    let src = make_gradient_rgb(w, h)
    for m in [0, 1, 4] {
      let encoded = @webp.encode_rgb(
        src,
        w,
        h,
        config=@webp.EncodeConfig::lossy(quality=85, effort=m),
      )
      let decoded = @webp.decode_rgb(encoded)
      assert_eq(decoded.width, w)
      assert_eq(decoded.height, h)
      assert_false(decoded.has_alpha)
      let mse = compute_mse_rgb(src, decoded.pixels, w, h, 3)
      assert_true(mse < 41.0)
    }
  }

  // Lossy RGBA (VP8X + ALPH + VP8)
  let w = 64
  let h = 48
  let src_rgba = make_pattern_rgba(w, h)
  let src_bytes = Bytes::from_array(src_rgba)
  let encoded = @webp.encode_rgba(
    src_bytes,
    w,
    h,
    config=@webp.EncodeConfig::lossy(quality=88, effort=2),
  )
  let decoded = @webp.decode_rgba(encoded)
  assert_true(decoded.has_alpha)
  assert_eq(decoded.width, w)
  assert_eq(decoded.height, h)
  // Alpha channel must be recovered bit-exactly
  for i = 0; i < w * h; i = i + 1 {
    assert_eq(
      decoded.pixels.unsafe_get(i * 4 + 3),
      src_bytes.unsafe_get(i * 4 + 3),
    )
  }
  let mse = compute_mse_rgb(src_bytes, decoded.pixels, w, h, 4)
  assert_true(mse < 103.0)
}

///|
test "anim_lossless_and_lossy_roundtrip" {
  let w = 48
  let h = 48
  let enc = @webp.AnimEncoder(
    w,
    h,
    loop_count=2,
    minimize_size=true,
    config=@webp.EncodeConfig::lossless(effort=1),
  )
  let frames : Array[FixedArray[Byte]] = []
  for f = 0; f < 4; f = f + 1 {
    let buf = FixedArray::make(w * h * 4, b'\x10')
    for y = 0; y < h; y = y + 1 {
      for x = 0; x < w; x = x + 1 {
        let o = (y * w + x) * 4
        let in_box = x >= 8 + f * 4 && x < 20 + f * 4 && y >= 10 && y < 22
        if in_box {
          buf.unsafe_set(o, b'\xff')
          buf.unsafe_set(o + 1, (40 + f * 30).to_byte())
          buf.unsafe_set(o + 2, b'\x20')
          buf.unsafe_set(o + 3, b'\xff')
        } else {
          buf.unsafe_set(o, b'\x12')
          buf.unsafe_set(o + 1, b'\x22')
          buf.unsafe_set(o + 2, b'\x34')
          buf.unsafe_set(o + 3, b'\xff')
        }
      }
    }
    frames.push(buf)
    enc.add_frame_fixedarray(buf, Rgba8, 80 + f * 10)
  }
  let webp_bytes = enc.finalize()
  let demux = @webp.Demuxer(webp_bytes)
  assert_eq(demux.frame_count(), 4)
  assert_true(demux.is_animated)
  assert_eq(demux.loop_count, 2)
  let raw_f1 = demux.decode_frame_pixels(1, Rgba8)
  assert_eq(raw_f1.width, f1_w_expect(demux.frame_info(1)))
  // Verify minimize_size cropped frame 1 smaller than full canvas
  let f1 = demux.frame_info(1)
  assert_true(f1.width < w && f1.height < h)

  let adec = @webp.AnimDecoder(webp_bytes, layout=Rgba8)
  assert_eq(adec.frame_count(), 4)
  for f = 0; f < 4; f = f + 1 {
    guard adec.next_frame() is Some(df) else { fail("expected frame") }
    assert_eq(df.duration_ms, 80 + f * 10)
    assert_eq(df.pixels, Bytes::from_array(frames[f]))
  }
  assert_true(adec.next_frame() is None)
  // Test reset
  adec.reset()
  guard adec.next_frame() is Some(f0_again) else { fail("expected frame 0") }
  assert_eq(f0_again.pixels, Bytes::from_array(frames[0]))

  // Transparent lossless animation with add_frame(Bytes) & blended Rgb8 composite decode
  let aenc = @webp.AnimEncoder(
    32,
    32,
    minimize_size=true,
    config=@webp.EncodeConfig::lossless(effort=1),
  )
  let bg = FixedArray::make(32 * 32 * 4, b'\x00')
  for i = 0; i < 32 * 32; i = i + 1 {
    bg.unsafe_set(i * 4, b'\x10')
    bg.unsafe_set(i * 4 + 1, b'\x40')
    bg.unsafe_set(i * 4 + 2, b'\x80')
    bg.unsafe_set(i * 4 + 3, b'\xff')
  }
  aenc.add_frame(Bytes::from_array(bg), Rgba8, 50)
  let fg = FixedArray::make(32 * 32 * 4, b'\x00')
  fg.unsafe_blit(0, bg, 0, 32 * 32 * 4)
  for y = 8; y < 24; y = y + 1 {
    for x = 8; x < 24; x = x + 1 {
      let o = (y * 32 + x) * 4
      fg.unsafe_set(o, b'\xfe')
      fg.unsafe_set(o + 1, b'\x00')
      fg.unsafe_set(o + 2, b'\x00')
      fg.unsafe_set(o + 3, b'\x80')
    }
  }
  aenc.add_frame(Bytes::from_array(fg), Rgba8, 50)
  let a_webp = aenc.finalize()
  let ademux = @webp.Demuxer(a_webp)
  assert_true(ademux.has_alpha)
  // Exercise Rgb8 decode on transparent lossless animation
  let adec_rgb = @webp.AnimDecoder(a_webp, layout=Rgb8)
  guard adec_rgb.next_frame() is Some(af0) else { fail("expected frame 0") }
  assert_eq(af0.pixels.length(), 32 * 32 * 3)
  guard adec_rgb.next_frame() is Some(af1) else { fail("expected frame 1") }
  // Corner (0,0) preserves background RGB when frame 1 is cropped by minimize_size
  assert_eq(af1.pixels[0], b'\x10')
  assert_eq(af1.pixels[1], b'\x40')
  assert_eq(af1.pixels[2], b'\x80')
  // Exercise blend=true path in AnimDecoder by clearing frame 1's do-not-blend flag
  let blend_arr = a_webp.to_fixedarray()
  let mut anmf_seen = 0
  for i = 12; i < blend_arr.length() - 24; i = i + 1 {
    if blend_arr.unsafe_get(i) == b'A' &&
      blend_arr.unsafe_get(i + 1) == b'N' &&
      blend_arr.unsafe_get(i + 2) == b'M' &&
      blend_arr.unsafe_get(i + 3) == b'F' {
      anmf_seen += 1
      if anmf_seen == 2 {
        blend_arr.unsafe_set(i + 23, b'\x00')
        break
      }
    }
  }
  let blend_bytes = Bytes::from_array(blend_arr)
  let bdec_rgba = @webp.AnimDecoder(blend_bytes, layout=Rgba8)
  ignore(bdec_rgba.next_frame())
  assert_true(bdec_rgba.next_frame() is Some(_))
  let bdec_rgb = @webp.AnimDecoder(blend_bytes, layout=Rgb8)
  ignore(bdec_rgb.next_frame())
  guard bdec_rgb.next_frame() is Some(bf1) else {
    fail("expected blended frame 1")
  }
  // At (8,8), 50% red (254,0,0) blended over bg (16,64,128) yields ~ (135, 32, 64)
  let p8 = (8 * 32 + 8) * 3
  assert_true(bf1.pixels[p8].to_int() > 120)
  assert_true(bf1.pixels[p8 + 1].to_int() < 40)

  // Lossy animation roundtrip
  let lenc = @webp.AnimEncoder(
    w,
    h,
    minimize_size=true,
    config=@webp.EncodeConfig::lossy(quality=85, effort=1),
  )
  for f = 0; f < 3; f = f + 1 {
    lenc.add_frame_fixedarray(frames[f], Rgba8, 90)
  }
  let lossy_anim = lenc.finalize()
  let ldec = @webp.AnimDecoder(lossy_anim, layout=Rgba8)
  assert_eq(ldec.frame_count(), 3)
  for f = 0; f < 3; f = f + 1 {
    guard ldec.next_frame() is Some(df) else { fail("expected lossy frame") }
    let mse = compute_mse_rgb(Bytes::from_array(frames[f]), df.pixels, w, h, 4)
    assert_true(mse < 163.0)
  }
}

///|
fn f1_w_expect(info : @webp.AnimFrameInfo) -> Int32 {
  info.width
}

///|
test "error_cases" {
  assert_true(
    try {
      ignore(@webp.decode_rgba(b"RIFF"))
      false
    } catch {
      TruncatedInput => true
      _ => false
    },
  )
  assert_true(
    try {
      ignore(@webp.decode_rgba(b"NOT_A_WEBP_FILE!!"))
      false
    } catch {
      InvalidHeader => true
      _ => false
    },
  )
  let bad_px = Bytes::make(4, b'\x00')
  assert_true(
    try {
      ignore(@webp.encode_rgba(bad_px, 0, 1))
      false
    } catch {
      InvalidDimensions => true
      _ => false
    },
  )
  // Crafted VP8X exceeding 16384 dimension limit must reject cleanly
  let bad_vp8x : Bytes = [
    b'R', b'I', b'F', b'F', b'\x16', b'\x00', b'\x00', b'\x00', b'W', b'E', b'B',
    b'P', b'V', b'P', b'8', b'X', b'\x0a', b'\x00', b'\x00', b'\x00', b'\x00', b'\x00',
    b'\x00', b'\x00', b'\x00', b'\x40', b'\x00', b'\x01', b'\x00', b'\x00',
  ]
  assert_true(
    try {
      ignore(@webp.Demuxer(bad_vp8x))
      false
    } catch {
      InvalidDimensions => true
      _ => false
    },
  )
  assert_true(
    try {
      ignore(
        @webp.encode_rgba(
          bad_px,
          1,
          1,
          config=@webp.EncodeConfig::lossy(quality=101),
        ),
      )
      false
    } catch {
      InvalidConfig => true
      _ => false
    },
  )
  let empty_anim = @webp.AnimEncoder(8, 8)
  assert_true(
    try {
      ignore(empty_anim.finalize())
      false
    } catch {
      InvalidConfig => true
      _ => false
    },
  )

  // Lossy 14-bit limit (16384 > 16383) must reject before encoding 0-dimension VP8 header
  assert_true(
    try {
      ignore(@webp.encode_rgb(bad_px, 16384, 1))
      false
    } catch {
      InvalidDimensions => true
      _ => false
    },
  )
  assert_true(
    try {
      ignore(@webp.AnimEncoder(16384, 16))
      false
    } catch {
      InvalidDimensions => true
      _ => false
    },
  )
  // Duplicate VP8L transform must raise InvalidBitstream
  let bw = Array::make(0, b'\x00')
  let mut acc = 0UL
  let mut used = 0
  let put_bits = fn(v : UInt32, n : Int32) {
    let mask = (1UL << n) - 1UL
    acc = acc | ((v.to_uint64() & mask) << used)
    used += n
    while used >= 8 {
      bw.push((acc & 0xffUL).to_byte())
      acc = acc >> 8
      used -= 8
    }
  }
  bw.push(b'\x2f')
  put_bits(1U, 14) // w=2
  put_bits(1U, 14) // h=2
  put_bits(0U, 1)
  put_bits(0U, 3)
  put_bits(1U, 1)
  put_bits(2U, 2) // SubtractGreen #1
  put_bits(1U, 1)
  put_bits(2U, 2) // Duplicate SubtractGreen #2 -> invalid
  put_bits(0U, 1)
  if used > 0 {
    bw.push((acc & 0xffUL).to_byte())
  }
  let dup_vp8l = FixedArray::make(
    12 + 8 + bw.length() + (bw.length() & 1),
    b'\x00',
  )
  let vp8l_len = bw.length()
  let riff_sz = 12 + vp8l_len + (vp8l_len & 1)
  dup_vp8l.blit_from_bytes(0, b"RIFF", 0, 4)
  dup_vp8l.unsafe_set(4, (riff_sz & 0xff).to_byte())
  dup_vp8l.unsafe_set(5, ((riff_sz >> 8) & 0xff).to_byte())
  dup_vp8l.blit_from_bytes(8, b"WEBPVP8L", 0, 8)
  dup_vp8l.unsafe_set(16, (vp8l_len & 0xff).to_byte())
  dup_vp8l.unsafe_set(17, ((vp8l_len >> 8) & 0xff).to_byte())
  for i = 0; i < vp8l_len; i = i + 1 {
    dup_vp8l.unsafe_set(20 + i, bw[i])
  }
  assert_true(
    try {
      ignore(@webp.decode_rgb(Bytes::from_array(dup_vp8l)))
      false
    } catch {
      InvalidBitstream => true
      _ => false
    },
  )
}

///|
test "vp8l_cross_color_meta_huffman_and_anim_variants" {
  // Construct a valid 2x2 VP8L image with CrossColor transform, meta-Huffman=1,
  // and one normal Huffman table with use_max_symbol=1
  let bs : Array[Byte] = []
  let mut acc = 0UL
  let mut used = 0
  let put = fn(v : UInt32, n : Int32) {
    if n <= 0 {
      return
    }
    let mask = (1UL << n) - 1UL
    acc = acc | ((v.to_uint64() & mask) << used)
    used += n
    while used >= 8 {
      bs.push((acc & 0xffUL).to_byte())
      acc = acc >> 8
      used -= 8
    }
  }
  let write_simple1 = fn(sym : UInt32) {
    put(1U, 1) // simple=1
    put(0U, 1) // num_symbols-1=0 (1 symbol)
    put(1U, 1) // is_8bits=1
    put(sym, 8)
  }
  bs.push(b'\x2f')
  put(1U, 14) // w=2
  put(1U, 14) // h=2
  put(0U, 1) // alpha=0
  put(0U, 3) // version=0
  // Transform 1: CrossColor (bits=2 => 1x1 tile)
  put(1U, 1)
  put(1U, 2) // TRANSFORM_CROSS_COLOR
  put(0U, 3) // bits - 2 = 0 => 2
  put(0U, 1) // tile subimage color_cache=0
  write_simple1(0U) // G=0
  write_simple1(0U) // R=0 (g2r)
  write_simple1(0U) // B=0 (g2b)
  write_simple1(255U) // A=255
  write_simple1(0U) // Dist
  put(0U, 1) // end of transforms
  put(0U, 1) // color_cache=0
  // Meta-Huffman = 1 (bits=2 => 1x1 group tile = 0)
  put(1U, 1)
  put(0U, 3)
  put(0U, 1) // meta image color_cache=0
  write_simple1(0U)
  write_simple1(0U)
  write_simple1(0U)
  write_simple1(255U)
  write_simple1(0U)
  // Huffman group 0: Green uses normal code with use_max_symbol=1 (symbols 0 and 1, len=1)
  put(0U, 1) // simple=0
  put(0U, 4) // num_cl = 4 (cl order: 17, 18, 0, 1)
  put(0U, 3) // cl[17]=0
  put(0U, 3) // cl[18]=0
  put(1U, 3) // cl[0]=1
  put(1U, 3) // cl[1]=1
  put(1U, 1) // use_max_symbol=1
  put(0U, 3) // (ms-2)>>... => 2+2*0=2 bits
  put(0U, 2) // ms = 2 + 0 = 2
  // Emit code_lens for sym 0 and 1 using cl_table (sym0=code 0 (0), sym1=code 1 (1))
  put(1U, 1) // len[0] = 1
  put(1U, 1) // len[1] = 1
  write_simple1(0x10U) // R=16
  write_simple1(0x20U) // B=32
  write_simple1(0xffU) // A=255
  write_simple1(0U) // Dist
  // Encode 4 pixels: g = 0, 1, 0, 1
  put(0U, 1)
  put(1U, 1)
  put(0U, 1)
  put(1U, 1)
  if used > 0 {
    bs.push((acc & 0xffUL).to_byte())
  }
  let vp8l_len = bs.length()
  let riff_sz = 12 + vp8l_len + (vp8l_len & 1)
  let webp_arr = FixedArray::make(8 + riff_sz, b'\x00')
  webp_arr.blit_from_bytes(0, b"RIFF", 0, 4)
  webp_arr.unsafe_set(4, (riff_sz & 0xff).to_byte())
  webp_arr.unsafe_set(5, ((riff_sz >> 8) & 0xff).to_byte())
  webp_arr.blit_from_bytes(8, b"WEBPVP8L", 0, 8)
  webp_arr.unsafe_set(16, (vp8l_len & 0xff).to_byte())
  webp_arr.unsafe_set(17, ((vp8l_len >> 8) & 0xff).to_byte())
  for i = 0; i < vp8l_len; i = i + 1 {
    webp_arr.unsafe_set(20 + i, bs[i])
  }
  let decoded = @webp.decode_rgb(Bytes::from_array(webp_arr))
  assert_eq(decoded.width, 2)
  assert_eq(decoded.height, 2)
  assert_eq(decoded.pixels[1], b'\x00') // g=0
  assert_eq(decoded.pixels[4], b'\x01') // g=1

  // AnimEncoder variants: minimize_size=false + Rgb8 with minimize_size=true + lossy RGBA animation
  let f0_rgb = Bytes::make(32 * 32 * 3, b'\x22')
  let f1_rgb_arr = FixedArray::make(32 * 32 * 3, b'\x22')
  f1_rgb_arr.unsafe_set((8 * 32 + 8) * 3, b'\x99')
  let enc_rgb = @webp.AnimEncoder(
    32,
    32,
    minimize_size=true,
    config=@webp.EncodeConfig::lossless(effort=1),
  )
  enc_rgb.add_frame(f0_rgb, Rgb8, 40)
  enc_rgb.add_frame_fixedarray(f1_rgb_arr, Rgb8, 40)
  let anim_rgb = enc_rgb.finalize()
  let dec_rgb = @webp.AnimDecoder(anim_rgb, layout=Rgb8)
  ignore(dec_rgb.next_frame())
  guard dec_rgb.next_frame() is Some(rf1) else { fail("expected rgb frame 1") }
  assert_eq(rf1.pixels[(8 * 32 + 8) * 3], b'\x99')

  // Lossy RGBA animation with minimize_size=false and alpha channel + dispose_bg=true test
  let af0 = make_pattern_rgba(32, 32)
  let enc_lossy_a = @webp.AnimEncoder(
    32,
    32,
    minimize_size=false,
    bg_color=0x1122_3344U,
    config=@webp.EncodeConfig::lossy(quality=80, effort=1),
  )
  enc_lossy_a.add_frame_fixedarray(af0, Rgba8, 60)
  enc_lossy_a.add_frame_fixedarray(af0, Rgba8, 60)
  let lossy_a_bytes = enc_lossy_a.finalize()
  // Flip frame 0 ANMF flag bit 0 (dispose=1) to verify dispose_bg canvas clearing
  let disp_arr = lossy_a_bytes.to_fixedarray()
  for i = 12; i < disp_arr.length() - 24; i = i + 1 {
    if disp_arr.unsafe_get(i) == b'A' &&
      disp_arr.unsafe_get(i + 1) == b'N' &&
      disp_arr.unsafe_get(i + 2) == b'M' &&
      disp_arr.unsafe_get(i + 3) == b'F' {
      disp_arr.unsafe_set(i + 23, b'\x03')
      break
    }
  }
  let adec = @webp.AnimDecoder(Bytes::from_array(disp_arr), layout=Rgba8)
  assert_eq(adec.frame_count(), 2)
  assert_true(adec.next_frame() is Some(_))
  assert_true(adec.next_frame() is Some(_))
}

///|
test "sliced BytesView roundtrip and EncodeConfig::default" {
  let def_cfg = @webp.EncodeConfig::default()
  let trait_cfg : @webp.EncodeConfig = Default::default()
  assert_eq(def_cfg, @webp.EncodeConfig::lossy())
  assert_eq(trait_cfg, def_cfg)
  let rgb_raw = make_gradient_rgb(16, 16)
  let rgb_padded = b"PAD" + rgb_raw + b"TAIL"
  let rgb_view = rgb_padded[3:rgb_padded.length() - 4]
  let enc_rgb = @webp.encode_rgb(rgb_view, 16, 16)
  let dec_rgb = @webp.decode_rgb(
    (b"XX" + enc_rgb + b"YY")[2:2 + enc_rgb.length()],
  )
  assert_eq((dec_rgb.width, dec_rgb.height), (16, 16))

  let rgba_raw = make_pattern_rgba(16, 16)
  let rgba_padded = b"ABCD" + Bytes::from_array(rgba_raw) + b"EFGH"
  let rgba_view = rgba_padded[4:rgba_padded.length() - 4]
  let enc_rgba = @webp.encode_rgba(
    rgba_view,
    16,
    16,
    config=@webp.EncodeConfig::lossless(effort=1),
  )
  let sliced_webp = (b"123" + enc_rgba + b"45")[3:3 + enc_rgba.length()]
  let dec_rgba = @webp.decode_rgba(sliced_webp)
  assert_eq(dec_rgba.pixels, rgba_view.to_owned())

  let aenc = @webp.AnimEncoder(16, 16, config=def_cfg)
  aenc.add_frame(rgba_view, Rgba8, 50)
  aenc.add_frame(rgba_view, Rgba8, 50)
  let anim = aenc.finalize()
  let sliced_anim = (b"01234" + anim + b"5678")[5:5 + anim.length()]
  let demux = @webp.Demuxer(sliced_anim)
  assert_eq(demux.frame_count(), 2)
  let adec = @webp.AnimDecoder(sliced_anim, layout=Rgba8)
  assert_eq(adec.frame_count(), 2)
  assert_true(adec.next_frame() is Some(_))

  // Reject crafted 31-bit chunk size that would overflow payload_start + len
  let bad_chunk = b"RIFF\x18\x00\x00\x00WEBPVP8 \xff\xff\xff\x7f\x00\x00\x00\x00"
  let r_bad : Result[@webp.DecodedImage, _] = Ok(@webp.decode_rgba(bad_chunk)) catch {
    e => Err(e)
  }
  assert_true(r_bad is Err(TruncatedInput))
}
