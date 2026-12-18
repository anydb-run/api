#!/usr/bin/env bun
import { join } from 'node:path'
import {
  RS_REF_DIR,
  buildAndRunMoonBench,
  buildAndRunRustBench,
  rustMeasureFn
} from '../../../tool/lib/benchRun.js'
import { ROOT } from '../../../tool/lib/moonRun.js'

const rs_dir = join(ROOT, '_build/captcha_bench'),
  cargo_toml = `[package]
name = "captcha_bench"
version = "0.1.0"
edition = "2024"

[dependencies]
captcha_verify = { path = "${join(RS_REF_DIR, 'captcha_verify')}" }
`,
  main_rs = `use std::cell::RefCell;
use std::collections::HashMap;
use std::convert::Infallible;
use std::future::Future;
use std::hint::black_box;
use std::pin::pin;
use std::task::{Context, Poll, RawWaker, RawWakerVTable, Waker};
use std::time::Instant;
use captcha_verify::{Captcha, Config, Salt, Seed, Store, target_li};
${rustMeasureFn('usize', 256)}

fn noop_waker() -> Waker {
  unsafe fn clone(_: *const ()) -> RawWaker { RawWaker::new(std::ptr::null(), &VT) }
  unsafe fn noop(_: *const ()) {}
  static VT: RawWakerVTable = RawWakerVTable::new(clone, noop, noop, noop);
  unsafe { Waker::from_raw(RawWaker::new(std::ptr::null(), &VT)) }
}

fn block_on<F: Future>(f: F) -> F::Output {
  let w = noop_waker();
  let mut cx = Context::from_waker(&w);
  let mut p = pin!(f);
  match p.as_mut().poll(&mut cx) {
    Poll::Ready(v) => v,
    Poll::Pending => panic!("sync store yielded"),
  }
}

struct BenchStore {
  salt: Salt,
  map: RefCell<HashMap<Seed, u32>>,
}

impl Store for BenchStore {
  type Error = Infallible;
  async fn salt(&self) -> Result<Salt, Self::Error> { Ok(self.salt) }
  async fn put(&self, seed: Seed, ttl_s: u32) -> Result<(), Self::Error> {
    self.map.borrow_mut().insert(seed, ttl_s);
    Ok(())
  }
  async fn del(&self, seed: Seed) -> Result<bool, Self::Error> {
    Ok(self.map.borrow_mut().remove(&seed).is_some())
  }
}

fn main() {
  let salt: Salt = [0x42; 32];
  let seed: Seed = [0x15; 16];
  let cfg1 = Config::default();
  let cfg2 = Config { round_cnt: 2, ..Config::default() };
  let st1 = BenchStore { salt, map: RefCell::new(HashMap::new()) };
  let cap1 = Captcha::with_config(st1, cfg1).unwrap();
  let st2 = BenchStore { salt, map: RefCell::new(HashMap::new()) };
  let cap2 = Captcha::with_config(st2, cfg2).unwrap();
  let ch0 = block_on(cap1.create()).unwrap();
  let t2 = target_li(&cfg2, &salt, &seed, 2).unwrap();
  let clicks: Vec<(u16, u16)> = t2.iter().map(|t| (t.cx, t.cy)).collect();

  let (gen_us, s0) = measure_median_us(|| {
    let c = block_on(cap1.create()).unwrap();
    c.round_li[0].webp.len()
  });
  let (tgt_us, s1) = measure_median_us(|| target_li(black_box(&cfg2), black_box(&salt), black_box(&seed), 2).unwrap().len());
  let (ver_us, s2) = measure_median_us(|| {
    block_on(cap2.store().put(seed, 600)).unwrap();
    block_on(cap2.verify(seed, black_box(&clicks))).unwrap();
    1usize
  });

  println!("Rust-captcha_verify: {{\\"sink\\":{},\\"generate_round_us\\":{:.4},\\"target_li_2r_us\\":{:.4},\\"verify_2r_us\\":{:.4},\\"webp_bytes\\":{}}}",
    s0 ^ s1 ^ s2, gen_us, tgt_us, ver_us, ch0.round_li[0].webp.len());
}
`

console.log(buildAndRunRustBench('captcha_bench', rs_dir, cargo_toml, main_rs))
buildAndRunMoonBench('captcha')
