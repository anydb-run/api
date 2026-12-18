#!/usr/bin/env bun
import { $ } from 'bun'

process.chdir(import.meta.dirname)
await $`moon run --target native ../hix/gen -- --app . --pkg-prefix anydb/api/demo --hix-js ../hix/wire`
await $`moon fmt gen mw`
