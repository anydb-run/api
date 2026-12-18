#!/usr/bin/env bun
import { renderSingleSvg } from '../../../tool/svg/publish.js'
import { RAND_HOST_LI } from './data.js'
import svgRand from './svgRand.js'

await renderSingleSvg(
  process.argv.slice(2),
  'rand-speed.svg',
  svgRand(RAND_HOST_LI),
  'rand_svg'
)
