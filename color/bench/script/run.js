#!/usr/bin/env bun
import { mkdirSync } from 'node:fs'
import { join } from 'node:path'
import {
  buildAndRunMoonBench,
  cmdRun,
  detectLibwebpFlags
} from '../../../tool/lib/benchRun.js'
import { ROOT } from '../../../tool/lib/moonRun.js'

const c_src = join(ROOT, 'color/bench/script/libwebp_color_bench.c'),
  out_dir = join(ROOT, '_build/color_bench'),
  c_bin = join(out_dir, 'libwebp_color_bench')

mkdirSync(out_dir, { recursive: true })
cmdRun(['cc', '-O3', c_src, '-o', c_bin, ...detectLibwebpFlags()])
console.log('C-Ref:', cmdRun([c_bin]).trim())
buildAndRunMoonBench('color')
