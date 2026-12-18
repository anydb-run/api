#!/usr/bin/env bun
import read from '@1-/read'
import { existsSync, statSync } from 'node:fs'
import { join, posix } from 'node:path'
import yargs from 'yargs'
import { hideBin } from 'yargs/helpers'
import { ROOT, cmdRun, pkgRel } from './lib/moonRun.js'
import sizeFmt from './lib/sizeFmt.js'

const argv = yargs(hideBin(process.argv))
    .usage('Usage: ./tool/wat.js <executable_package> [pattern]')
    .demandCommand(1, 'Please provide an executable package path')
    .strictOptions()
    .help()
    .parseSync(),
  pkg = pkgRel(String(argv._[0])),
  pattern = argv._[1] ? new RegExp(String(argv._[1])) : null,
  base = pkg === '.' ? 'api' : posix.basename(pkg),
  mod_sub = pkg === '.' ? '' : pkg,
  wat_rel = join(
    '_build/wasm-gc/release/build/anydb/api',
    mod_sub,
    base + '.wat'
  ).replaceAll('\\', '/'),
  wat_abs = join(ROOT, wat_rel)

cmdRun([
  'moon',
  'build',
  '--release',
  '--target',
  'wasm-gc',
  '--output-wat',
  pkg
])

if (!existsSync(wat_abs)) {
  console.error('wat output not found: ' + wat_rel)
  process.exit(1)
}

console.log(wat_rel + '  ' + sizeFmt(statSync(wat_abs).size))

if (pattern) {
  const line_li = (await read(wat_abs)).split('\n')
  let count = 0
  for (let i = 0; i < line_li.length; ++i) {
    const line = line_li[i]
    if (line.includes('(func ') && pattern.test(line)) {
      console.log(i + 1 + ': ' + line)
      count += 1
      if (count >= 40) break
    }
  }
}
