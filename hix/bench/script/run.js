#!/usr/bin/env bun
import { join } from 'node:path'
import {
  buildAndRunRustBench,
  cmdRun,
  rustMeasureFn
} from '../../../tool/lib/benchRun.js'
import { ROOT } from '../../../tool/lib/moonRun.js'

const NATIVE_BENCH = join(
    ROOT,
    '_build/native/release/build/anydb/api/hix/bench/bench.exe'
  ),
  WASM_GC_BENCH = join(
    ROOT,
    '_build/wasm-gc/release/build/anydb/api/hix/bench/bench.wasm'
  ),
  RS_HIX_DIR = process.env.RS_HIX_DIR || '/Users/z/rs/io/hix',
  RS_BENCH_DIR = join(ROOT, '_build/hix_rs_bench'),
  cargo_toml = `[package]
name = "hix_rs_bench"
version = "0.1.0"
edition = "2024"

[dependencies]
hix = { path = "${join(RS_HIX_DIR, 'core')}" }
icode = "0.3.0"
`,
  main_rs = `use std::hint::black_box;
use std::time::Instant;
use hix::{CallLi, Frame, FrameReader, RpcCfg, State};
${rustMeasureFn('usize', 4096)}

fn bench_frame_encode_16(frames: &[Frame]) -> usize {
  let mut total = 0usize;
  let mut out = Vec::with_capacity(128);
  for f in frames {
    out.clear();
    f.encode_into(&mut out);
    total += out.len();
  }
  total
}

fn bench_frame_decode_16(blob: &[u8]) -> usize {
  let mut acc = 0usize;
  for r in FrameReader::new(blob) {
    let f = r.unwrap();
    acc += f.call_id as usize;
  }
  acc
}

fn bench_call_li_roundtrip_8(call_li: &CallLi) -> usize {
  let raw = icode::encode(call_li);
  let dec: CallLi = icode::decode(&raw).unwrap();
  let _ = dec.check(&RpcCfg::default());
  dec.id_li.len() + raw.len()
}

fn main() {
  let payload = vec![0x41u8; 64];
  let frames: Vec<Frame> = (1..=16u32).map(|i| Frame::new(i, State::Ok, payload.clone())).collect();
  let mut blob = Vec::new();
  for f in &frames { f.encode_into(&mut blob); }

  let call_li_8 = CallLi {
    id_li: (1..=8u32).collect(),
    func_li: vec![1u32; 8],
    arg_li: vec![payload.clone(); 8],
    extra_li: vec![],
  };

  let (fenc_us, s0) = measure_median_us(|| bench_frame_encode_16(black_box(&frames)));
  let (fdec_us, s1) = measure_median_us(|| bench_frame_decode_16(black_box(&blob)));
  let (call_us, s2) = measure_median_us(|| bench_call_li_roundtrip_8(black_box(&call_li_8)));

  println!("{{\\"sink\\":{},\\"benchmarks\\":[{{\\"id\\":\\"frame_encode_16\\",\\"us\\":{:.4}}},{{\\"id\\":\\"frame_decode_16\\",\\"us\\":{:.4}}},{{\\"id\\":\\"call_li_roundtrip_8\\",\\"us\\":{:.4}}}]}}",
    s0 ^ s1 ^ s2, fenc_us, fdec_us, call_us);
}
`

cmdRun(['moon', 'build', '--release', '--target', 'native', 'hix/bench'])
cmdRun(['moon', 'build', '--release', '--target', 'wasm-gc', 'hix/bench'])

const native_res = JSON.parse(cmdRun([NATIVE_BENCH]).trim()),
  wasm_res = JSON.parse(cmdRun(['moonrun', WASM_GC_BENCH]).trim())

let rust_res = null
try {
  rust_res = JSON.parse(
    buildAndRunRustBench('hix_rs_bench', RS_BENCH_DIR, cargo_toml, main_rs)
  )
} catch (err) {
  console.error('Rust ref bench skipped:', err?.message || err)
}

const wasm_map = new Map(wasm_res.benchmarks.map((b) => [b.id, b])),
  rust_map = new Map((rust_res?.benchmarks || []).map((b) => [b.id, b.us]))

console.log(
  '=== Hix RPC Benchmarks (MoonBit Native vs Wasm-GC vs Official Rust hix) ==='
)
for (const n of native_res.benchmarks) {
  const w = wasm_map.get(n.id),
    w_str = w ? w.us.toFixed(2).padStart(9) + ' us' : '      N/A   ',
    r_us = rust_map.get(n.id)
  let line =
    n.id.padEnd(24) +
    ' native=' +
    n.us.toFixed(2).padStart(9) +
    ' us  wasm-gc=' +
    w_str
  if (r_us !== undefined) {
    line +=
      '  rust=' +
      r_us.toFixed(2).padStart(9) +
      ' us  (ratio=' +
      (n.us / r_us).toFixed(2) +
      'x)'
  }
  console.log(line)
}

console.log(
  '\nJSON_SUMMARY ' +
    JSON.stringify({
      hix_native: native_res.benchmarks,
      hix_wasm_gc: wasm_res.benchmarks,
      hix_rust: rust_res?.benchmarks || []
    })
)
