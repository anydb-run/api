#!/usr/bin/env bun
import { mkdirSync, writeFileSync } from 'node:fs'
import { join } from 'node:path'
import { cmdRun, detectLibwebpMuxFlags } from '../../../tool/lib/benchRun.js'
import { ROOT } from '../../../tool/lib/moonRun.js'

const c_src = join(ROOT, 'webp/bench/script/libwebp_bench.c'),
  out_dir = join(ROOT, '_build/webp_bench'),
  c_bin = join(out_dir, 'libwebp_bench'),
  native_bin = join(
    ROOT,
    '_build/native/release/build/anydb/api/webp/bench/bench.exe'
  ),
  wasm_bin = join(
    ROOT,
    '_build/wasm-gc/release/build/anydb/api/webp/bench/bench.wasm'
  ),
  cap_native_bin = join(
    ROOT,
    '_build/native/release/build/anydb/api/captcha/bench/bench.exe'
  ),
  cap_wasm_bin = join(
    ROOT,
    '_build/wasm-gc/release/build/anydb/api/captcha/bench/bench.wasm'
  )

mkdirSync(out_dir, { recursive: true })

console.log('> Compiling libwebp 1.6.0 C harness...')
const { cflags, libs } = detectLibwebpMuxFlags()
cmdRun(['cc', '-O3', ...cflags, c_src, ...libs, '-lm', '-o', c_bin])

console.log('> Building MoonBit native & wasm-gc release binaries...')
cmdRun(['moon', 'build', '--release', '--target', 'native', 'webp/bench'])
cmdRun(['moon', 'build', '--release', '--target', 'wasm-gc', 'webp/bench'])
cmdRun(['moon', 'build', '--release', '--target', 'native', 'captcha/bench'])
cmdRun(['moon', 'build', '--release', '--target', 'wasm-gc', 'captcha/bench'])

console.log('> Checking bidirectional conformance: @webp -> libwebp 1.6.0...')
const moon_dump_li = cmdRun([native_bin, '--dump']).trim().split('\n')
for (const line of moon_dump_li) {
  const [id, hex] = line.split(' ')
  const fp = join(out_dir, `${id}.webp`)
  writeFileSync(fp, Buffer.from(hex, 'hex'))
  console.log(
    '  libwebp verifying',
    cmdRun([c_bin, '--verify-file', id, fp]).trim()
  )
}

const cap_dump = cmdRun([cap_native_bin, '--dump']).trim()
const [cap_id, cap_hex] = cap_dump.split(' ')
const cap_fp = join(out_dir, `${cap_id}.webp`)
writeFileSync(cap_fp, Buffer.from(cap_hex, 'hex'))
console.log(
  '  libwebp verifying captcha:',
  cmdRun([c_bin, '--verify-file', cap_id, cap_fp]).trim()
)

console.log(
  '> Checking bidirectional conformance: libwebp 1.6.0 -> @webp (native + wasm-gc)...'
)
const c_dump_li = cmdRun([c_bin, '--dump']).trim().split('\n')
for (const line of c_dump_li) {
  const [id, hex] = line.split(' ')
  const n_out = cmdRun([native_bin, '--verify', id, hex]).trim()
  const w_out = cmdRun(['moonrun', wasm_bin, '--verify', id, hex]).trim()
  console.log('  native:', n_out, '| wasm-gc:', w_out)
}

console.log('> Running benchmarks...')
const c_res = JSON.parse(cmdRun([c_bin])),
  native_res = JSON.parse(cmdRun([native_bin])),
  wasm_res = JSON.parse(cmdRun(['moonrun', wasm_bin])),
  comp_native_res = JSON.parse(cmdRun([native_bin, '--competitors'])),
  comp_wasm_res = JSON.parse(cmdRun(['moonrun', wasm_bin, '--competitors'])),
  cap_native_res = JSON.parse(cmdRun([cap_native_bin])),
  cap_wasm_res = JSON.parse(cmdRun(['moonrun', cap_wasm_bin]))

writeFileSync(
  join(out_dir, 'results.json'),
  JSON.stringify(
    {
      c: c_res,
      native: native_res,
      wasm_gc: wasm_res,
      comp_native: comp_native_res,
      comp_wasm_gc: comp_wasm_res,
      cap_native: cap_native_res,
      cap_wasm_gc: cap_wasm_res
    },
    null,
    2
  )
)

const c_map = new Map()
for (const b of c_res.benchmarks) c_map.set(b.id, b)
const w_map = new Map()
for (const b of wasm_res.benchmarks) w_map.set(b.id, b)

console.log('\n=== WebP Benchmark Summary (us / bytes / PSNR) ===')
for (const nb of native_res.benchmarks) {
  const cb = c_map.get(nb.id)
  const wb = w_map.get(nb.id)
  console.log(
    `${nb.id}: ` +
      `Native enc=${nb.enc_us.toFixed(1)}us dec=${nb.dec_us.toFixed(1)}us sz=${nb.size}B psnr=${nb.psnr.toFixed(2)} | ` +
      `WasmGC enc=${wb.enc_us.toFixed(1)}us dec=${wb.dec_us.toFixed(1)}us | ` +
      `libwebp enc=${cb.enc_us.toFixed(1)}us dec=${cb.dec_us.toFixed(1)}us sz=${cb.size}B psnr=${cb.psnr.toFixed(2)}`
  )
}

console.log('\n=== Pure MoonBit Competitors (Native vs Wasm-GC) ===')
const cw_map = new Map()
for (const r of comp_wasm_res.competitors) cw_map.set(`${r.lib}:${r.id}`, r)
for (const nr of comp_native_res.competitors) {
  const wr = cw_map.get(`${nr.lib}:${nr.id}`)
  console.log(
    `${nr.lib} | ${nr.id}: ` +
      `Native enc=${nr.enc_us.toFixed(1)}us dec=${nr.dec_us.toFixed(1)}us sz=${nr.size}B psnr=${nr.psnr.toFixed(2)} | ` +
      `WasmGC enc=${wr.enc_us.toFixed(1)}us dec=${wr.dec_us.toFixed(1)}us (${nr.note})`
  )
}

console.log('\n=== Captcha Benchmark Summary ===')
console.log(
  `Native: gen=${cap_native_res.generate_round_us.toFixed(1)}us ` +
    `(render=${cap_native_res.render_only_us.toFixed(1)}us, webp=${cap_native_res.webp_encode_us.toFixed(1)}us) ` +
    `target=${cap_native_res.target_li_2r_us.toFixed(2)}us verify=${cap_native_res.verify_2r_us.toFixed(2)}us sz=${cap_native_res.webp_bytes}B`
)
console.log(
  `WasmGC: gen=${cap_wasm_res.generate_round_us.toFixed(1)}us ` +
    `(render=${cap_wasm_res.render_only_us.toFixed(1)}us, webp=${cap_wasm_res.webp_encode_us.toFixed(1)}us) ` +
    `target=${cap_wasm_res.target_li_2r_us.toFixed(2)}us verify=${cap_wasm_res.verify_2r_us.toFixed(2)}us sz=${cap_wasm_res.webp_bytes}B`
)
