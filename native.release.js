#!/usr/bin/env -S bun
import runBuild from './tool/lib/build.js'

await runBuild('native', true)
