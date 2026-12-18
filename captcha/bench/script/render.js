#!/usr/bin/env bun
import { renderSingleSvg } from '../../../tool/svg/publish.js'
import { CAP_HOST_LI } from './data.js'
import svgCaptcha from './svgCaptcha.js'

await renderSingleSvg(
  process.argv.slice(2),
  'captcha-speed.svg',
  svgCaptcha(CAP_HOST_LI),
  'captcha_svg'
)
