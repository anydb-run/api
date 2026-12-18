#!/usr/bin/env bun
import { join } from 'node:path'
import {
  RS_REF_DIR,
  buildAndRunMoonBench,
  buildAndRunRustBench,
  rustMeasureFn
} from '../../../tool/lib/benchRun.js'
import { ROOT } from '../../../tool/lib/moonRun.js'

const rs_dir = join(ROOT, '_build/ihash_bench'),
  cargo_toml = `[package]
name = "ihash_bench"
version = "0.1.0"
edition = "2024"

[dependencies]
ihash = { path = "${join(RS_REF_DIR, 'ihash')}" }
`,
  main_rs = `use std::hint::black_box;
use std::time::Instant;
use ihash::{hash64, Stream};
${rustMeasureFn('u64', 65536)}

fn make_input(n: usize) -> Vec<u8> {
  (0..n).map(|i| ((i * 73 + 19) & 255) as u8).collect()
}

fn main() {
  let b16 = make_input(16);
  let b64 = make_input(64);
  let b256 = make_input(256);
  let b1k = make_input(1024);
  let b16k = make_input(16384);
  let b1m = make_input(1048576);
  let mut st = Stream::new(b"bench-stream-key");
  let mut st_out = vec![0u8; 1048576];

  let (u16, s0) = measure_median_us(|| hash64(black_box(&b16)));
  let (u64, s1) = measure_median_us(|| hash64(black_box(&b64)));
  let (u256, s2) = measure_median_us(|| hash64(black_box(&b256)));
  let (u1k, s3) = measure_median_us(|| hash64(black_box(&b1k)));
  let (u16k, s4) = measure_median_us(|| hash64(black_box(&b16k)));
  let (u1m, s5) = measure_median_us(|| hash64(black_box(&b1m)));
  let (ust, s6) = measure_median_us(|| {
    st.seek(0).fill(black_box(&mut st_out));
    (st_out[0] ^ st_out[st_out.len() - 1]) as u64
  });

  println!(
    "{{\\"sink\\":{},\\"benchmarks\\":[{{\\"id\\":\\"hash_16b\\",\\"us\\":{:.4},\\"bytes\\":16}},{{\\"id\\":\\"hash_64b\\",\\"us\\":{:.4},\\"bytes\\":64}},{{\\"id\\":\\"hash_256b\\",\\"us\\":{:.4},\\"bytes\\":256}},{{\\"id\\":\\"hash_1k\\",\\"us\\":{:.4},\\"bytes\\":1024}},{{\\"id\\":\\"hash_16k\\",\\"us\\":{:.4},\\"bytes\\":16384}},{{\\"id\\":\\"hash_1m\\",\\"us\\":{:.4},\\"bytes\\":1048576}},{{\\"id\\":\\"stream_1m\\",\\"us\\":{:.4},\\"bytes\\":1048576}}]}}",
    s0 ^ s1 ^ s2 ^ s3 ^ s4 ^ s5 ^ s6,
    u16, u64, u256, u1k, u16k, u1m, ust
  );
}
`

console.log(
  'Rust-Ref:',
  buildAndRunRustBench('ihash_bench', rs_dir, cargo_toml, main_rs)
)
buildAndRunMoonBench('ihash')
