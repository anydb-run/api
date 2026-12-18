#!/usr/bin/env bun
import { renderSingleSvg } from '../../../tool/svg/publish.js'
import { BLAKE3_HOST_LI } from './data.js'
import svgBlake3 from './svgBlake3.js'

await renderSingleSvg(
  process.argv.slice(2),
  'blake3-speed.svg',
  svgBlake3(BLAKE3_HOST_LI),
  'blake3_svg'
)
