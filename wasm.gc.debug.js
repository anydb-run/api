#!/usr/bin/env -S bun
import runBuild from './tool/lib/build.js'

await runBuild('wasm-gc', false, true)
