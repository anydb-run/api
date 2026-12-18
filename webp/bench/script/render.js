#!/usr/bin/env bun
import { svgPublish } from '../../../tool/svg/publish.js'
import { HOST_LI } from './data.js'
import svgSize from './svgSize.js'
import svgSpeed from './svgSpeed.js'

const speed_svg = svgSpeed(HOST_LI),
  size_svg = svgSize(HOST_LI),
  [url_li, preview_dir] = await svgPublish(process.argv.slice(2), [
    ['webp-speed.svg', speed_svg],
    ['webp-size.svg', size_svg]
  ]),
  [speed_url, size_url] = url_li

if (preview_dir) {
  console.log('preview_dir=' + preview_dir)
} else {
  console.log('speed_svg=' + speed_url)
  console.log('size_svg=' + size_url)
}
