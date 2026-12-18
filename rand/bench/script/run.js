#!/usr/bin/env bun
import { join } from 'node:path'
import {
  buildAndRunMoonBench,
  buildAndRunRustBench,
  rustMeasureFn
} from '../../../tool/lib/benchRun.js'
import { ROOT } from '../../../tool/lib/moonRun.js'

const rs_dir = join(ROOT, '_build/rand_bench'),
  cargo_toml = `[package]
name = "rand_bench"
version = "0.1.0"
edition = "2024"

[dependencies]
fastrand = "2.5.0"
`,
  main_rs = `use std::hint::black_box;
use std::time::Instant;
use fastrand::Rng;
${rustMeasureFn('i32', 2048)}

fn main() {
  let mut r = Rng::with_seed(42);
  let mut fill_buf = vec![0u8; 65536];
  let mut shuf_arr: Vec<i32> = (0..10000).collect();

  let (u64_us, s0) = measure_median_us(|| {
    let mut acc = 0u64;
    for _ in 0..1_000_000 { acc ^= r.u64(..); }
    black_box(acc as i32)
  });
  let (rng_us, s1) = measure_median_us(|| {
    let mut acc = 0u32;
    for _ in 0..1_000_000 { acc = acc.wrapping_add(r.u32(..100000)); }
    black_box(acc as i32)
  });
  let (f64_us, s2) = measure_median_us(|| {
    let mut acc = 0.0f64;
    for _ in 0..1_000_000 { acc += r.f64(); }
    black_box(acc as i32)
  });
  let (fil_us, s3) = measure_median_us(|| {
    r.fill(&mut fill_buf);
    black_box((fill_buf[0] ^ fill_buf[65535]) as i32)
  });
  let (shf_us, s4) = measure_median_us(|| {
    r.shuffle(&mut shuf_arr);
    black_box(shuf_arr[0] ^ shuf_arr[9999])
  });

  println!("Rust-fastrand: {{\\"sink\\":{},\\"benchmarks\\":[{{\\"id\\":\\"u64_1m\\",\\"us\\":{:.4}}},{{\\"id\\":\\"u32_range_1m\\",\\"us\\":{:.4}}},{{\\"id\\":\\"f64_1m\\",\\"us\\":{:.4}}},{{\\"id\\":\\"fill_64k\\",\\"us\\":{:.4}}},{{\\"id\\":\\"shuffle_10k\\",\\"us\\":{:.4}}}]}}",
    s0 ^ s1 ^ s2 ^ s3 ^ s4, u64_us, rng_us, f64_us, fil_us, shf_us);
}
`

console.log(buildAndRunRustBench('rand_bench', rs_dir, cargo_toml, main_rs))
buildAndRunMoonBench('rand')
