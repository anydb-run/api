#!/usr/bin/env bun
import { renderSingleSvg } from '../../../tool/svg/publish.js'
import { BUF_HOST_LI } from './data.js'
import svgBuf from './svgBuf.js'

await renderSingleSvg(
  process.argv.slice(2),
  'buf-speed.svg',
  svgBuf(BUF_HOST_LI),
  'buf_svg'
)
