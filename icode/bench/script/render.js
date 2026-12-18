#!/usr/bin/env bun
import write from '@3-/write'
import { join, resolve } from 'node:path'
import { svgPublish } from '../../../tool/svg/publish.js'
import { HOST_LI, SIZE_LI } from './data.js'
import { benchMd, existingUrlLi } from './mdGen.js'
import svgSize from './svgSize.js'
import svgSpeed from './svgSpeed.js'

const ROOT = resolve(import.meta.dirname, '../../..'),
  BENCH_MD = join(ROOT, 'doc/icode/lib/i18n/zh/bench.md'),
  speed_svg = svgSpeed(HOST_LI),
  size_svg = svgSize(SIZE_LI),
  [url_li, preview_dir] = await svgPublish(
    process.argv.slice(2),
    [
      ['speed.svg', speed_svg],
      ['size.svg', size_svg]
    ],
    BENCH_MD,
    existingUrlLi
  ),
  [speed_url, size_url] = url_li

if (preview_dir) {
  console.log('preview_dir=' + preview_dir)
} else {
  write(BENCH_MD, benchMd(HOST_LI, SIZE_LI, speed_url, size_url))
  console.log('speed_svg=' + speed_url)
  console.log('size_svg=' + size_url)
}
