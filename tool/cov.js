#!/usr/bin/env bun
import { dirname } from 'node:path'
import yargs from 'yargs'
import { hideBin } from 'yargs/helpers'
import { cmdRun, pkgRel, targetGroups, targetsRun } from './lib/moonRun.js'

const argv = yargs(hideBin(process.argv))
    .usage('Usage: ./tool/cov.js <package_or_file>')
    .demandCommand(1, 'Please provide a package directory or .mbt file')
    .strictOptions()
    .help()
    .parseSync(),
  target = pkgRel(String(argv._[0])),
  is_file = target.endsWith('.mbt'),
  pkg = is_file ? dirname(target) || '.' : target,
  groups = await targetGroups([pkg])

if (groups[0].length > 0 || groups[1].length > 0) {
  targetsRun(groups, (t, li) =>
    cmdRun(['moon', 'test', '--enable-coverage', '--target', t, ...li])
  )
} else {
  cmdRun(['moon', 'test', '--enable-coverage', pkg])
}

if (is_file) {
  cmdRun(['moon', 'coverage', 'analyze', '--', '-f', 'caret', '-F', target])
} else {
  cmdRun(['moon', 'coverage', 'analyze', '--', '-f', 'summary'])
}
