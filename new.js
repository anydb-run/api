#!/usr/bin/env -S bun
import yargs from 'yargs'
import { hideBin } from 'yargs/helpers'
import libCreate from './tool/lib/libCreate.js'

const argv = yargs(hideBin(process.argv))
  .scriptName('new.js')
  .usage('Usage: ./new.js [options] <paths..>')
  .option('bin', {
    alias: 'b',
    type: 'boolean',
    default: false,
    describe: 'Create executable package (pkgtype executable)'
  })
  .option('name', {
    alias: 'n',
    type: 'string',
    describe: 'Explicit package name (only when creating a single package)'
  })
  .demandCommand(1, 'Please provide at least one relative package path')
  .strict()
  .help()
  .parseSync()

const paths = argv._.map(String)

if (argv.name && paths.length > 1) {
  console.error('--name can only be used with a single package path')
  process.exit(1)
}

try {
  for (const raw_path of paths) {
    const [rel_path, name, link_target] = await libCreate(raw_path, argv.name, {
      bin: argv.bin
    })
    console.log(
      'created ' +
        rel_path +
        ' (' +
        name +
        (argv.bin ? ', bin' : '') +
        ') -> i18n -> ' +
        link_target
    )
  }
} catch (err) {
  console.error(err.message)
  process.exit(1)
}
