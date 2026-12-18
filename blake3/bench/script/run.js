#!/usr/bin/env bun
import { join } from 'node:path'
import {
  RS_REF_DIR,
  buildAndRunMoonBench,
  buildAndRunRustBench,
  rustMeasureFn
} from '../../../tool/lib/benchRun.js'
import { ROOT } from '../../../tool/lib/moonRun.js'

const rs_dir = join(ROOT, '_build/blake3_bench'),
  cargo_toml = `[package]
name = "blake3_bench"
version = "0.1.0"
edition = "2024"

[dependencies]
blake3 = "1.8.9"
b3_tree = { path = "${join(RS_REF_DIR, 'b3_tree')}", features = ["merge"] }
`,
  main_rs = `use std::hint::black_box;
use std::time::Instant;
${rustMeasureFn('i32', 8192)}

fn make_input(n: usize) -> Vec<u8> {
  (0..n).map(|i| ((i * 73 + 19) & 255) as u8).collect()
}

fn main() {
  let b64 = make_input(64);
  let b1k = make_input(1024);
  let b16k = make_input(16384);
  let b64k = make_input(65536);
  let b1m = make_input(1048576);
  let b4m = make_input(4194304);
  let merge_blocks: Vec<[u8; 32]> = (0..64usize).map(|i| {
    let m: Vec<u8> = (0..32usize).map(|j| ((i * 13 + j) & 255) as u8).collect();
    *blake3::hash(&m).as_bytes()
  }).collect();

  let (o64, s0) = measure_median_us(|| { let h = blake3::hash(black_box(&b64)); let b = h.as_bytes(); (b[0] as i32) + (b[31] as i32) });
  let (o1k, s1) = measure_median_us(|| { let h = blake3::hash(black_box(&b1k)); let b = h.as_bytes(); (b[0] as i32) + (b[31] as i32) });
  let (o16k, s2) = measure_median_us(|| { let h = blake3::hash(black_box(&b16k)); let b = h.as_bytes(); (b[0] as i32) + (b[31] as i32) });
  let (o64k, s3) = measure_median_us(|| { let h = blake3::hash(black_box(&b64k)); let b = h.as_bytes(); (b[0] as i32) + (b[31] as i32) });
  let (o1m, s4) = measure_median_us(|| { let h = blake3::hash(black_box(&b1m)); let b = h.as_bytes(); (b[0] as i32) + (b[31] as i32) });
  let (o4m, s5) = measure_median_us(|| { let h = blake3::hash(black_box(&b4m)); let b = h.as_bytes(); (b[0] as i32) + (b[31] as i32) });

  let (t64, r0) = measure_median_us(|| { let b = b3_tree::hash(black_box(&b64)); (b[0] as i32) + (b[31] as i32) });
  let (t1k, r1) = measure_median_us(|| { let b = b3_tree::hash(black_box(&b1k)); (b[0] as i32) + (b[31] as i32) });
  let (t16k, r2) = measure_median_us(|| { let b = b3_tree::hash(black_box(&b16k)); (b[0] as i32) + (b[31] as i32) });
  let (t64k, r3) = measure_median_us(|| { let b = b3_tree::hash(black_box(&b64k)); (b[0] as i32) + (b[31] as i32) });
  let (t1m, r4) = measure_median_us(|| { let b = b3_tree::hash(black_box(&b1m)); (b[0] as i32) + (b[31] as i32) });
  let (t4m, r5) = measure_median_us(|| { let b = b3_tree::hash(black_box(&b4m)); (b[0] as i32) + (b[31] as i32) });
  let (tblk, r6) = measure_median_us(|| {
    let mut blocks: Vec<[u8; 32]> = Vec::with_capacity(4);
    let root = b3_tree::hash_with(black_box(&b4m), b3_tree::fn_sink(|_off, _len, h| blocks.push(h)));
    (root[0] as i32) + (blocks.len() as i32)
  });
  let (tmrg, r7) = measure_median_us(|| {
    let root = b3_tree::merge::root(black_box(&merge_blocks));
    (root[0] as i32) + (root[31] as i32)
  });

  println!("Official-blake3: {{\\"sink\\":{},\\"benchmarks\\":[{{\\"id\\":\\"hash_64b\\",\\"us\\":{:.4}}},{{\\"id\\":\\"hash_1k\\",\\"us\\":{:.4}}},{{\\"id\\":\\"hash_16k\\",\\"us\\":{:.4}}},{{\\"id\\":\\"hash_64k\\",\\"us\\":{:.4}}},{{\\"id\\":\\"hash_1m\\",\\"us\\":{:.4}}},{{\\"id\\":\\"hash_4m\\",\\"us\\":{:.4}}}]}}",
    s0^s1^s2^s3^s4^s5, o64, o1k, o16k, o64k, o1m, o4m);
  println!("Rust-b3_tree: {{\\"sink\\":{},\\"benchmarks\\":[{{\\"id\\":\\"hash_64b\\",\\"us\\":{:.4}}},{{\\"id\\":\\"hash_1k\\",\\"us\\":{:.4}}},{{\\"id\\":\\"hash_16k\\",\\"us\\":{:.4}}},{{\\"id\\":\\"hash_64k\\",\\"us\\":{:.4}}},{{\\"id\\":\\"hash_1m\\",\\"us\\":{:.4}}},{{\\"id\\":\\"hash_4m\\",\\"us\\":{:.4}}},{{\\"id\\":\\"hash_blocks_4m\\",\\"us\\":{:.4}}},{{\\"id\\":\\"merge_root\\",\\"us\\":{:.4}}}]}}",
    r0^r1^r2^r3^r4^r5^r6^r7, t64, t1k, t16k, t64k, t1m, t4m, tblk, tmrg);
}
`

console.log(buildAndRunRustBench('blake3_bench', rs_dir, cargo_toml, main_rs))
buildAndRunMoonBench('blake3')
