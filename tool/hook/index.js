#!/usr/bin/env -S bun
import { chmodSync, existsSync } from 'node:fs'
import { join } from 'node:path'
import { $ } from 'zx'

$.verbose = 1

const ROOT = join(import.meta.dirname, '../..'),
  HOOK_PATH = join(ROOT, '.githooks/pre-commit')

if (existsSync(join(ROOT, '.git'))) {
  await $({ cwd: ROOT, preferLocal: true })`git config core.hooksPath .githooks`
  chmodSync(HOOK_PATH, 0o755)
}

await $({ cwd: ROOT, preferLocal: true })`bun fmt --check`
await $({ cwd: ROOT, preferLocal: true })`knip`
await $({ cwd: ROOT, preferLocal: true })`oxlint .`

console.log('hooks installed, checks passed')
