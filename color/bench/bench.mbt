///|
fn bench_rgb_to_yuv(
  src : FixedArray[Byte],
  w : Int32,
  h : Int32,
  y_plane : FixedArray[Byte],
  y_stride : Int32,
  u_plane : FixedArray[Byte],
  v_plane : FixedArray[Byte],
  uv_stride : Int32,
) -> Int32 {
  @color.rgb_to_yuv420(
    src,
    w * 3,
    w,
    h,
    y_plane,
    y_stride,
    u_plane,
    v_plane,
    uv_stride,
  )
  y_plane[0].to_int() + u_plane[0].to_int() + v_plane[0].to_int()
}

///|
fn bench_rgba_to_yuv(
  src : FixedArray[Byte],
  w : Int32,
  h : Int32,
  y_plane : FixedArray[Byte],
  y_stride : Int32,
  u_plane : FixedArray[Byte],
  v_plane : FixedArray[Byte],
  uv_stride : Int32,
) -> Int32 {
  @color.rgba_to_yuv420(
    src,
    w * 4,
    w,
    h,
    y_plane,
    y_stride,
    u_plane,
    v_plane,
    uv_stride,
  )
  y_plane[0].to_int() + u_plane[0].to_int() + v_plane[0].to_int()
}

///|
fn bench_yuv_to_rgb(
  y_plane : FixedArray[Byte],
  y_stride : Int32,
  u_plane : FixedArray[Byte],
  v_plane : FixedArray[Byte],
  uv_stride : Int32,
  dst : FixedArray[Byte],
  w : Int32,
  h : Int32,
) -> Int32 {
  @color.yuv420_to_rgb(
    y_plane,
    y_stride,
    u_plane,
    v_plane,
    uv_stride,
    dst,
    w * 3,
    w,
    h,
  )
  dst[0].to_int() + dst[w * 3 - 1].to_int()
}

///|
fn bench_yuv_to_rgba(
  y_plane : FixedArray[Byte],
  y_stride : Int32,
  u_plane : FixedArray[Byte],
  v_plane : FixedArray[Byte],
  uv_stride : Int32,
  dst : FixedArray[Byte],
  w : Int32,
  h : Int32,
) -> Int32 {
  @color.yuv420_to_rgba(
    y_plane,
    y_stride,
    u_plane,
    v_plane,
    uv_stride,
    dst,
    w * 4,
    w,
    h,
  )
  dst[0].to_int() + dst[w * 4 - 2].to_int()
}

///|
fn main {
  let w512 = 512
  let h384 = 384
  let y512_s = 512
  let uv512_s = 256
  let src_512 = @bench_util.make_fixedarray(w512 * h384 * 3)
  let y_512 = FixedArray::make(h384 * y512_s, b'\x00')
  let u_512 = FixedArray::make(h384 / 2 * uv512_s, b'\x00')
  let v_512 = FixedArray::make(h384 / 2 * uv512_s, b'\x00')
  let dst_512 = FixedArray::make(w512 * h384 * 3, b'\x00')

  let w1080 = 1920
  let h1080 = 1080
  let mb_h1080 = (h1080 + 15) >> 4
  let y1080_s = 1920
  let uv1080_s = 960
  let src_1080 = @bench_util.make_fixedarray(w1080 * h1080 * 4)
  let y_1080 = FixedArray::make(mb_h1080 * 16 * y1080_s, b'\x00')
  let u_1080 = FixedArray::make(mb_h1080 * 8 * uv1080_s, b'\x00')
  let v_1080 = FixedArray::make(mb_h1080 * 8 * uv1080_s, b'\x00')
  let dst_1080 = FixedArray::make(w1080 * h1080 * 4, b'\x00')

  let (enc_512, s0) = @bench_util.measure_us(
    () => {
      bench_rgb_to_yuv(
        src_512, w512, h384, y_512, y512_s, u_512, v_512, uv512_s,
      )
    },
    max_iters=2048,
  )
  let (enc_1080, s1) = @bench_util.measure_us(
    () => {
      bench_rgba_to_yuv(
        src_1080, w1080, h1080, y_1080, y1080_s, u_1080, v_1080, uv1080_s,
      )
    },
    max_iters=2048,
  )
  let (dec_512, s2) = @bench_util.measure_us(
    () => {
      bench_yuv_to_rgb(
        y_512, y512_s, u_512, v_512, uv512_s, dst_512, w512, h384,
      )
    },
    max_iters=2048,
  )
  let (dec_1080, s3) = @bench_util.measure_us(
    () => {
      bench_yuv_to_rgba(
        y_1080, y1080_s, u_1080, v_1080, uv1080_s, dst_1080, w1080, h1080,
      )
    },
    max_iters=2048,
  )

  let root : Map[String, Json] = Map([], capacity=2)
  root["sink"] = Json::number((s0 ^ s1 ^ s2 ^ s3).to_double())
  root["benchmarks"] = Json::array([
    @bench_util.metric_bytes("rgb_to_yuv_512", enc_512, w512 * h384 * 3),
    @bench_util.metric_bytes("rgba_to_yuv_1080p", enc_1080, w1080 * h1080 * 4),
    @bench_util.metric_bytes("yuv_to_rgb_512", dec_512, w512 * h384 * 3),
    @bench_util.metric_bytes("yuv_to_rgba_1080p", dec_1080, w1080 * h1080 * 4),
  ])
  println(Json::object(root).stringify())
}
