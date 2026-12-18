#!/usr/bin/env bun
import yargs from 'yargs'
import { hideBin } from 'yargs/helpers'
import {
  STRICT_WARNS,
  cmdRun,
  pkgRel,
  targetGroups,
  targetsRun
} from './lib/moonRun.js'

const argv = yargs(hideBin(process.argv))
    .usage('Usage: ./tool/lint.js [options] [packages..]')
    .option('fix', {
      type: 'boolean',
      default: false,
      describe: 'Run moon fix before strict static checks'
    })
    .strictOptions()
    .help()
    .parseSync(),
  pkg_li = argv._.map((item) => pkgRel(String(item)))

if (argv.fix) {
  cmdRun(['moon', 'fix', ...pkg_li])
}

targetsRun(await targetGroups(pkg_li), (target, li) =>
  cmdRun([
    'moon',
    'check',
    '--deny-warn',
    '--warn-list',
    STRICT_WARNS,
    '--target',
    target,
    ...li
  ])
)

cmdRun(['moon', 'ide', 'analyze', ...pkg_li])
