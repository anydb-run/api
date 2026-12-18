///|
/// Opaque native handle to a Zstandard compression context (`ZstdCctxNative`).
pub type CctxHandle

///|
/// Opaque native handle to a Zstandard decompression context (`ZstdDctxNative`).
pub type DctxHandle

///|
/// Returns the runtime-detected SIMD feature bitmask for the native Zstandard backend.
pub extern "c" fn cpu_features() -> Int32 = "zstd_cpu_features_c"

///|
/// Allocates a new native compression context with initial parameters.
pub extern "c" fn cctx_new(
  level : Int32,
  window_log : Int32,
  checksum : Int32,
  csf : Int32,
) -> CctxHandle = "zstd_cctx_new_c"

///|
/// Updates compression parameters on an existing native compression context.
#borrow(ctx)
pub extern "c" fn cctx_set_params(
  ctx : CctxHandle,
  level : Int32,
  window_log : Int32,
  checksum : Int32,
  csf : Int32,
) -> Unit = "zstd_cctx_set_params_c"

///|
/// Compresses `src[src_off..src_off+src_len]` into `dst[dst_off..dst_off+dst_cap]`.
#borrow(ctx, src, dst)
pub extern "c" fn compress_into(
  ctx : CctxHandle,
  src : Bytes,
  src_off : Int32,
  src_len : Int32,
  dst : FixedArray[Byte],
  dst_off : Int32,
  dst_cap : Int32,
) -> Int32 = "zstd_compress_into_c"

///|
/// Resets streaming compression state on `ctx` with the given frame parameters.
#borrow(ctx)
pub extern "c" fn stream_reset(
  ctx : CctxHandle,
  level : Int32,
  window_log : Int32,
  checksum : Int32,
) -> Unit = "zstd_stream_reset_c"

///|
/// Pushes an input slice into the streaming compressor, returning buffered output bytes ready.
#borrow(ctx, src)
pub extern "c" fn stream_push(
  ctx : CctxHandle,
  src : Bytes,
  src_off : Int32,
  src_len : Int32,
) -> Int32 = "zstd_stream_push_c"

///|
/// Flushes pending buffered input as a non-last Zstandard block, returning bytes ready.
#borrow(ctx)
pub extern "c" fn stream_flush(ctx : CctxHandle) -> Int32 = "zstd_stream_flush_c"

///|
/// Finishes the active streaming Zstandard frame, returning bytes ready.
#borrow(ctx)
pub extern "c" fn stream_finish(ctx : CctxHandle) -> Int32 = "zstd_stream_finish_c"

///|
/// Copies `dst_cap` ready output bytes out of the streaming compressor staging buffer.
#borrow(ctx, dst)
pub extern "c" fn stream_take_out(
  ctx : CctxHandle,
  dst : FixedArray[Byte],
  dst_off : Int32,
  dst_cap : Int32,
) -> Int32 = "zstd_stream_take_out_c"

///|
/// Allocates a new native decompression context with window and output limits.
pub extern "c" fn dctx_new(
  max_window_log : Int32,
  max_output_bytes : Int32,
) -> DctxHandle = "zstd_dctx_new_c"

///|
/// Updates window and output byte limits on an existing decompression context.
#borrow(ctx)
pub extern "c" fn dctx_set_limits(
  ctx : DctxHandle,
  max_window_log : Int32,
  max_output_bytes : Int32,
) -> Unit = "zstd_dctx_set_limits_c"

///|
/// Probes frame header limits and pledged content size (`-1000` when content size is absent).
#borrow(ctx, src)
pub extern "c" fn decompress_probe(
  ctx : DctxHandle,
  src : Bytes,
  src_off : Int32,
  src_len : Int32,
) -> Int32 = "zstd_decompress_probe_c"

///|
/// Decompresses `src[src_off..src_off+src_len]` into `dst[dst_off..dst_off+dst_cap]`.
#borrow(ctx, src, dst)
pub extern "c" fn decompress_into(
  ctx : DctxHandle,
  src : Bytes,
  src_off : Int32,
  src_len : Int32,
  dst : FixedArray[Byte],
  dst_off : Int32,
  dst_cap : Int32,
) -> Int32 = "zstd_decompress_into_c"

///|
/// Resets streaming decompression state and limits on `ctx`.
#borrow(ctx)
pub extern "c" fn dstream_reset(
  ctx : DctxHandle,
  max_window_log : Int32,
  max_output_bytes : Int32,
) -> Unit = "zstd_dstream_reset_c"

///|
/// Pushes a compressed input slice into the streaming decompressor, returning decoded bytes ready.
#borrow(ctx, src)
pub extern "c" fn dstream_push(
  ctx : DctxHandle,
  src : Bytes,
  src_off : Int32,
  src_len : Int32,
) -> Int32 = "zstd_dstream_push_c"

///|
/// Copies `ready_len` decoded bytes out of the streaming decompressor history buffer.
#borrow(ctx, dst)
pub extern "c" fn dstream_take_out(
  ctx : DctxHandle,
  ready_len : Int32,
  dst : FixedArray[Byte],
  dst_off : Int32,
  dst_cap : Int32,
) -> Int32 = "zstd_dstream_take_out_c"

///|
/// Finalizes streaming decompression, verifying end-of-frame completeness and XXH64 checksum.
#borrow(ctx)
pub extern "c" fn dstream_finish(ctx : DctxHandle) -> Int32 = "zstd_dstream_finish_c"
