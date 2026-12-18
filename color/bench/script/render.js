#!/usr/bin/env bun
import { renderSingleSvg } from '../../../tool/svg/publish.js'
import { COLOR_HOST_LI } from './data.js'
import svgColor from './svgColor.js'

await renderSingleSvg(
  process.argv.slice(2),
  'color-speed.svg',
  svgColor(COLOR_HOST_LI),
  'color_svg'
)
