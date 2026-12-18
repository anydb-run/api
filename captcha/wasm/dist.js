import { mkdirSync } from 'node:fs'
import { readFile } from 'node:fs/promises'
import { join, resolve } from 'node:path'
import { WASM_COMPILE_OPTS } from '../../hio/cf/worker/bytes.js'
import { ART_ABS, pkgBuild } from '../../tool/lib/build.js'
import { ROOT } from '../../tool/lib/moonRun.js'
import sizeFmt, {
  STAT_BR,
  STAT_GZIP,
  STAT_RAW,
  sizeStat
} from '../../tool/lib/sizeFmt.js'
import wasmOpt, {
  CLOSED_WORLD_FLAG_LI,
  OPT_EXTRA,
  OPT_LEVEL,
  OPT_OUT
} from '../../tool/lib/wasmOpt.js'

const PKG_REL = 'captcha/wasm',
  WASM_NAME = 'captcha_verify_bg.wasm',
  JS_NAME = 'captcha_verify.js',
  JS_SRC = join(import.meta.dirname, JS_NAME),
  DEFAULT_OUT_DIR = resolve(ROOT, '../../rs/any/webc/public/captcha'),
  statLog = (label, stat) => {
    console.log(
      label +
        ': raw=' +
        sizeFmt(stat[STAT_RAW]) +
        ', gzip9=' +
        sizeFmt(stat[STAT_GZIP]) +
        ', br11=' +
        sizeFmt(stat[STAT_BR])
    )
  }

const captchaWasmDist = async (out_dir = DEFAULT_OUT_DIR) => {
  const art_li = await pkgBuild([PKG_REL], 'wasm-gc', true, false),
    wasm_art = art_li.find((item) => item[ART_ABS].endsWith('.wasm'))
  if (!wasm_art) {
    throw new Error('no .wasm artifact built for ' + PKG_REL)
  }

  const wasm_out = join(out_dir, WASM_NAME),
    js_out = join(out_dir, JS_NAME)

  mkdirSync(out_dir, { recursive: true })

  const [before, after] = await wasmOpt(wasm_art[ART_ABS], [
      [OPT_LEVEL, '-Oz'],
      [OPT_EXTRA, CLOSED_WORLD_FLAG_LI],
      [OPT_OUT, wasm_out]
    ]),
    saved = (((before - after) / before) * 100).toFixed(1),
    build_res = await Bun.build({
      entrypoints: [JS_SRC],
      outdir: out_dir,
      naming: JS_NAME,
      target: 'browser',
      format: 'esm',
      minify: true
    })
  if (!build_res.success) {
    throw new Error(build_res.logs.map((item) => item.message).join('\n'))
  }

  const [wasm_bytes, js_bytes] = await Promise.all([
      readFile(wasm_out),
      readFile(js_out)
    ]),
    import_li = WebAssembly.Module.imports(
      new WebAssembly.Module(wasm_bytes, WASM_COMPILE_OPTS)
    )
  if (import_li.length > 0) {
    throw new Error(
      'unexpected wasm imports: ' +
        import_li.map((item) => item.module + '.' + item.name).join(', ')
    )
  }

  const wasm_stat = sizeStat(wasm_bytes),
    js_stat = sizeStat(js_bytes),
    total_stat = [
      wasm_stat[STAT_RAW] + js_stat[STAT_RAW],
      wasm_stat[STAT_GZIP] + js_stat[STAT_GZIP],
      wasm_stat[STAT_BR] + js_stat[STAT_BR]
    ]

  console.log(
    'wasm-opt: ' +
      sizeFmt(before) +
      ' -> ' +
      sizeFmt(after) +
      ' (-' +
      saved +
      '%)'
  )
  statLog(WASM_NAME, wasm_stat)
  statLog(JS_NAME, js_stat)
  statLog('total (' + out_dir + ')', total_stat)
  return [wasm_out, js_out, wasm_stat, js_stat, total_stat]
}

export default captchaWasmDist
