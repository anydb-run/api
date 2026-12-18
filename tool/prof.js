#!/usr/bin/env bun
import yargs from 'yargs'
import { hideBin } from 'yargs/helpers'
import { cmdRun, pkgRel } from './lib/moonRun.js'

const argv = yargs(hideBin(process.argv))
    .usage('Usage: ./tool/prof.js <executable_package>')
    .demandCommand(1, 'Please provide an executable package path')
    .strictOptions()
    .help()
    .parseSync(),
  pkg = pkgRel(String(argv._[0]))

cmdRun(['moon', 'run', '--release', '--target', 'native', '--profile', pkg])
