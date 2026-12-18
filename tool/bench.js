#!/usr/bin/env bun
import yargs from 'yargs'
import { hideBin } from 'yargs/helpers'
import {
  META_EXEC,
  META_TARGETS,
  cmdRun,
  pkgMeta,
  pkgRel
} from './lib/moonRun.js'

const argv = yargs(hideBin(process.argv))
    .usage('Usage: ./tool/bench.js [options] <package>')
    .option('target', {
      alias: 't',
      type: 'string',
      choices: ['native', 'wasm-gc'],
      describe: 'Run only the specified backend target'
    })
    .demandCommand(1, 'Please provide a package path')
    .strictOptions()
    .help()
    .parseSync(),
  pkg = pkgRel(String(argv._[0])),
  meta = await pkgMeta(pkg),
  allowed_li = meta[META_TARGETS],
  is_exec = meta[META_EXEC],
  run_li = argv.target
    ? allowed_li.includes(argv.target)
      ? [argv.target]
      : []
    : allowed_li,
  verb = is_exec ? 'run' : 'bench'

if (run_li.length === 0) {
  console.error(pkg + ' does not support target: ' + argv.target)
  process.exit(1)
}

for (const target of run_li) {
  cmdRun(['moon', verb, '--release', '--target', target, pkg])
}
