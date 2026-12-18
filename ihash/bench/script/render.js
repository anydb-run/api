#!/usr/bin/env bun
import { renderSingleSvg } from '../../../tool/svg/publish.js'
import { IHASH_HOST_LI } from './data.js'
import svgIhash from './svgIhash.js'

await renderSingleSvg(
  process.argv.slice(2),
  'ihash-speed.svg',
  svgIhash(IHASH_HOST_LI),
  'ihash_svg'
)
