#!/usr/bin/env bun
import { join } from 'node:path'
import { cmdRun } from '../../../../tool/lib/benchRun.js'
import { ROOT } from '../../../../tool/lib/moonRun.js'

const NATIVE_BENCH = join(
    ROOT,
    '_build/native/release/build/anydb/api/hio/http/bench/bench.exe'
  ),
  WASM_GC_BENCH = join(
    ROOT,
    '_build/wasm-gc/release/build/anydb/api/hio/http/bench/bench.wasm'
  ),
  TCP_BENCH = join(
    ROOT,
    '_build/native/release/build/anydb/api/hio/http/bench/tcp/tcp.exe'
  )

cmdRun(['moon', 'build', '--release', '--target', 'native', 'hio/http/bench'])
cmdRun(['moon', 'build', '--release', '--target', 'wasm-gc', 'hio/http/bench'])
cmdRun(['moon', 'build', '--release', '--target', 'native', 'hio/http/bench/tcp'])

const native_res = JSON.parse(cmdRun([NATIVE_BENCH]).trim()),
  wasm_res = JSON.parse(cmdRun(['moonrun', WASM_GC_BENCH]).trim()),
  tcp_res = JSON.parse(cmdRun([TCP_BENCH]).trim())

const wasm_map = new Map(wasm_res.benchmarks.map((b) => [b.id, b]))

console.log('=== HTTP Microbenchmarks (MoonBit Native vs Wasm-GC) ===')
for (const n of native_res.benchmarks) {
  const w = wasm_map.get(n.id),
    w_str = w ? w.us.toFixed(2).padStart(9) + ' us' : '      N/A   '
  console.log(
    n.id.padEnd(24) +
      ' native=' +
      n.us.toFixed(2).padStart(9) +
      ' us  wasm-gc=' +
      w_str
  )
}

console.log(
  '\n=== HTTP/1.1 Loopback TCP Server (Ours http/h1 vs Official core/async/http) ==='
)
for (const b of tcp_res.benchmarks) {
  const ours_rps = (b.reqs * 1e6) / b.ours_us,
    off_rps = (b.reqs * 1e6) / b.official_us,
    ratio = b.official_us / b.ours_us
  console.log(
    b.id.padEnd(24) +
      ' ours=' +
      b.ours_us.toFixed(0).padStart(7) +
      ' us (' +
      ours_rps.toFixed(0).padStart(6) +
      ' req/s)' +
      '  official=' +
      b.official_us.toFixed(0).padStart(7) +
      ' us (' +
      off_rps.toFixed(0).padStart(6) +
      ' req/s)' +
      '  speedup=' +
      ratio.toFixed(2) +
      'x'
  )
}

console.log(
  '\nJSON_SUMMARY ' +
    JSON.stringify({
      http_native: native_res.benchmarks,
      http_wasm_gc: wasm_res.benchmarks,
      http_tcp: tcp_res.benchmarks
    })
)
