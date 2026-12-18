import { mkdirSync, writeFileSync } from 'node:fs'
import { join } from 'node:path'
import { ROOT } from './moonRun.js'

export const RS_REF_DIR = process.env.RS_REF_DIR || '/Users/z/i18n/rs',
  cmdRun = (cmd_li, cwd = ROOT) => {
    const res = Bun.spawnSync(cmd_li, { cwd, stdout: 'pipe', stderr: 'pipe' })
    if (res.exitCode !== 0) {
      throw new Error(
        `Command failed (${res.exitCode}): ${cmd_li.join(' ')}\n${res.stderr.toString()}`
      )
    }
    return res.stdout.toString()
  },
  detectLibwebpFlags = () => {
    const res = Bun.spawnSync(['pkg-config', '--cflags', '--libs', 'libwebp'], {
      cwd: ROOT,
      stdout: 'pipe',
      stderr: 'pipe'
    })
    if (res.exitCode === 0) {
      const flag_li = res.stdout.toString().trim().split(/\s+/).filter(Boolean)
      if (flag_li.length > 0) return flag_li
    }
    return [
      '-I/opt/homebrew/opt/webp/include',
      '-L/opt/homebrew/opt/webp/lib',
      '-lwebp'
    ]
  },
  detectLibwebpMuxFlags = () => {
    const res = Bun.spawnSync(
      [
        'pkg-config',
        '--cflags',
        '--libs',
        'libwebpmux',
        'libwebpdemux',
        'libwebp'
      ],
      { cwd: ROOT, stdout: 'pipe', stderr: 'pipe' }
    )
    const raw =
      res.exitCode === 0
        ? res.stdout.toString().trim().split(/\s+/).filter(Boolean)
        : [
            '-I/opt/homebrew/opt/webp/include',
            '-I/opt/homebrew/opt/webp/include/webp',
            '-L/opt/homebrew/opt/webp/lib',
            '-lwebpmux',
            '-lwebpdemux',
            '-lwebp'
          ]
    const cflags = []
    const libs = []
    for (const f of raw) {
      if (f.startsWith('-l') || f.startsWith('-L')) {
        libs.push(f)
      } else {
        cflags.push(f)
      }
    }
    return { cflags, libs }
  },
  buildAndRunMoonBench = (pkg) => {
    const pkg_bench = pkg + '/bench',
      native_bin = join(
        ROOT,
        '_build/native/release/build/anydb/api/' + pkg + '/bench/bench.exe'
      ),
      wasm_gc_bin = join(
        ROOT,
        '_build/wasm-gc/release/build/anydb/api/' + pkg + '/bench/bench.wasm'
      ),
      wasm_bin = join(
        ROOT,
        '_build/wasm/release/build/anydb/api/' + pkg + '/bench/bench.wasm'
      )
    cmdRun(['moon', 'build', '--release', '--target', 'native', pkg_bench])
    cmdRun(['moon', 'build', '--release', '--target', 'wasm-gc', pkg_bench])
    cmdRun(['moon', 'build', '--release', '--target', 'wasm', pkg_bench])
    console.log('Native:', cmdRun([native_bin]).trim())
    console.log('WasmGC:', cmdRun(['moonrun', wasm_gc_bin]).trim())
    console.log('Wasm:', cmdRun(['moonrun', wasm_bin]).trim())
  },
  buildAndRunRustBench = (bin_name, rs_dir, cargo_toml, main_rs) => {
    mkdirSync(join(rs_dir, 'src'), { recursive: true })
    writeFileSync(join(rs_dir, 'Cargo.toml'), cargo_toml)
    writeFileSync(join(rs_dir, 'src/main.rs'), main_rs)
    cmdRun(['cargo', 'build', '--release'], rs_dir)
    return cmdRun([join(rs_dir, 'target/release/' + bin_name)]).trim()
  },
  rustMeasureFn = (ret_ty = 'i32', max_iters = 8192) => `
fn measure_median_us<F: FnMut() -> ${ret_ty}>(mut f: F) -> (f64, ${ret_ty}) {
  let t0 = Instant::now();
  let mut sink = f();
  let first_us = t0.elapsed().as_secs_f64() * 1e6;
  let (iters, sample_n) = if first_us >= 60000.0 {
    (1usize, 5usize)
  } else if first_us >= 15000.0 {
    (3, 5)
  } else {
    let mut n = 1usize;
    let cal = Instant::now();
    while cal.elapsed().as_secs_f64() * 1e6 < 20000.0 && n < ${max_iters} {
      sink ^= f();
      n += 1;
    }
    (n, 7)
  };
  let mut samples = vec![0.0f64; sample_n];
  for s in &mut samples {
    let ts = Instant::now();
    for _ in 0..iters {
      sink ^= f();
    }
    *s = (ts.elapsed().as_secs_f64() * 1e6) / (iters as f64);
  }
  samples.sort_by(|a, b| a.partial_cmp(b).unwrap());
  (samples[sample_n / 2], sink)
}`
