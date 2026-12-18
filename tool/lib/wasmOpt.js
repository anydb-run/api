import { copyFileSync, existsSync, renameSync, statSync } from 'node:fs'
import { join } from 'node:path'
import { ROOT } from './moonRun.js'
import { brSize } from './sizeFmt.js'

export const OPT_BEFORE = 0,
  OPT_AFTER = 1,
  OPT_BR = 2,
  OPT_LEVEL = 1,
  OPT_OUT = 2,
  OPT_EXTRA = 3,
  OPT_DEBUG = 4,
  CLOSED_WORLD_FLAG_LI = [
    '--closed-world',
    '--type-finalizing',
    '--type-merging',
    '--optimize-casts',
    '--gufa-optimizing',
    '--merge-similar-functions'
  ]

const LOCAL_WASM_OPT = join(ROOT, 'node_modules/.bin/wasm-opt'),
  CF_WASM_FEATURE_LI = [
    '--enable-gc',
    '--enable-reference-types',
    '--enable-exception-handling',
    '--enable-multivalue',
    '--enable-bulk-memory',
    '--enable-bulk-memory-opt',
    '--enable-nontrapping-float-to-int',
    '--enable-sign-ext',
    '--enable-mutable-globals',
    '--enable-simd',
    '--enable-relaxed-simd',
    '--enable-tail-call',
    '--enable-extended-const'
  ],
  RELEASE_STRIP_LI = [
    '--converge',
    '--strip-debug',
    '--strip-producers',
    '--strip-target-features'
  ],
  DEBUG_FLAG_LI = ['-g'],
  SIMD_OP_RE = /\b(?:v128\.|i8x16\.|i32x4\.|i64x2\.)/,
  wasmOptBin = () => {
    const found =
      process.env.WASM_OPT ||
      Bun.which('moon-wasm-opt') ||
      (existsSync(LOCAL_WASM_OPT) ? LOCAL_WASM_OPT : '') ||
      Bun.which('wasm-opt')
    if (!found) {
      throw new Error(
        'wasm-opt not found: install binaryen, moon-wasm-opt, or set WASM_OPT'
      )
    }
    return found
  },
  optFind = (opt_li, key, fallback) => {
    for (const pair of opt_li) {
      if (pair[0] === key) return pair[1]
    }
    return fallback
  },
  dedupFlags = (flag_li) => {
    const seen = new Set(),
      out = []
    for (const flag of flag_li) {
      if (!seen.has(flag)) {
        seen.add(flag)
        out.push(flag)
      }
    }
    return out
  },
  wasmOptPreset = (release = true, level = '') => {
    const preset = [[OPT_DEBUG, !release]]
    if (level) preset.push([OPT_LEVEL, level])
    return preset
  },
  wasmOpt = async (wasm_path, opt_li = []) => {
    const bin = wasmOptBin(),
      debug = Boolean(optFind(opt_li, OPT_DEBUG, false)),
      level = optFind(opt_li, OPT_LEVEL, debug ? '-O1' : '-Oz'),
      out_path = optFind(opt_li, OPT_OUT, ''),
      extra = optFind(opt_li, OPT_EXTRA, []),
      in_place = !out_path,
      target_path = in_place ? wasm_path + '.opt.tmp' : out_path,
      before = statSync(wasm_path).size,
      flag_li = dedupFlags([
        ...CF_WASM_FEATURE_LI,
        ...(debug ? [] : CLOSED_WORLD_FLAG_LI),
        level,
        ...(debug ? DEBUG_FLAG_LI : RELEASE_STRIP_LI),
        ...extra
      ]),
      proc = Bun.spawn([bin, ...flag_li, wasm_path, '-o', target_path], {
        cwd: ROOT,
        stdout: 'pipe',
        stderr: 'pipe'
      }),
      [code, stderr_text] = await Promise.all([
        proc.exited,
        new Response(proc.stderr).text()
      ])

    if (code !== 0) {
      throw new Error(
        'wasm-opt failed (' + code + '): ' + (stderr_text.trim() || wasm_path)
      )
    }

    if (in_place) {
      renameSync(target_path, wasm_path)
    } else if (out_path === wasm_path) {
      copyFileSync(target_path, wasm_path)
    }

    const final_path = in_place ? wasm_path : out_path,
      raw_bytes = await Bun.file(final_path).bytes(),
      after = raw_bytes.byteLength,
      br = brSize(raw_bytes)

    return [before, after, br, bin]
  },
  wasmAssertSimd = async (wasm_path) => {
    const bin = wasmOptBin(),
      proc = Bun.spawn([bin, ...CF_WASM_FEATURE_LI, '--print', wasm_path], {
        cwd: ROOT,
        stdout: 'pipe',
        stderr: 'pipe'
      }),
      [code, wat, stderr_text] = await Promise.all([
        proc.exited,
        new Response(proc.stdout).text(),
        new Response(proc.stderr).text()
      ])

    if (code !== 0) {
      throw new Error(
        'wasm-opt --print failed (' +
          code +
          '): ' +
          (stderr_text.trim() || wasm_path)
      )
    }
    if (!SIMD_OP_RE.test(wat)) {
      throw new Error('expected Wasm SIMD128 instructions in ' + wasm_path)
    }
  }

export { optFind, wasmAssertSimd, wasmOptPreset }
export default wasmOpt
