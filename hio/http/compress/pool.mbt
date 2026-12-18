///|
struct CodecPool {
  one_shot : Array[@zstd.Compressor]
  stream : Array[@zstd.StreamCompressor]
  decomp : Array[@zstd.Decompressor]
  stream_decomp : Array[@zstd.StreamDecompressor]
  max_idle : Int32
}

///|
fn CodecPool::new(max_idle~ : Int32 = 8) -> CodecPool {
  { one_shot: [], stream: [], decomp: [], stream_decomp: [], max_idle, }
}

///|
fn CodecPool::take_stream_decomp(
  self : CodecPool,
  max_window_log : Int32,
  max_output_bytes : Int32,
) -> @zstd.StreamDecompressor raise @zstd_core.ZstdError {
  match self.stream_decomp.pop() {
    Some(d) => {
      d.reset(max_window_log~, max_output_bytes~)
      d
    }
    None => @zstd.StreamDecompressor::new(max_window_log~, max_output_bytes~)
  }
}

///|
fn CodecPool::take_one_shot(
  self : CodecPool,
  level : Int32,
  window_log : Int32,
) -> @zstd.Compressor raise @zstd_core.ZstdError {
  let cfg : @zstd_core.ZstdConfig = {
    level,
    window_log,
    checksum: false,
    content_size_flag: true,
  }
  match self.one_shot.pop() {
    Some(c) => {
      c.reset(cfg~)
      c
    }
    None => @zstd.Compressor::new(cfg~)
  }
}

///|
fn CodecPool::put_one_shot(self : CodecPool, c : @zstd.Compressor) -> Unit {
  if self.one_shot.length() < self.max_idle {
    self.one_shot.push(c)
  }
}

///|
fn CodecPool::take_stream(
  self : CodecPool,
  level : Int32,
  window_log : Int32,
) -> @zstd.StreamCompressor raise @zstd_core.ZstdError {
  let cfg : @zstd_core.ZstdConfig = {
    level,
    window_log,
    checksum: false,
    content_size_flag: false,
  }
  match self.stream.pop() {
    Some(s) => {
      s.reset(cfg~)
      s
    }
    None => @zstd.StreamCompressor::new(cfg~)
  }
}

///|
fn CodecPool::put_stream(self : CodecPool, s : @zstd.StreamCompressor) -> Unit {
  if self.stream.length() < self.max_idle {
    self.stream.push(s)
  }
}

///|
fn CodecPool::take_decomp(
  self : CodecPool,
  max_window_log : Int32,
  max_output_bytes : Int32,
) -> @zstd.Decompressor raise @zstd_core.ZstdError {
  match self.decomp.pop() {
    Some(d) => {
      d.reset(max_window_log~, max_output_bytes~)
      d
    }
    None => @zstd.Decompressor::new(max_window_log~, max_output_bytes~)
  }
}

///|
fn CodecPool::put_decomp(self : CodecPool, d : @zstd.Decompressor) -> Unit {
  if self.decomp.length() < self.max_idle {
    self.decomp.push(d)
  }
}
