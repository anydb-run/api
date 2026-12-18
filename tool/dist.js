#!/usr/bin/env -S bun
import distRun from './lib/dist/run.js'

if (import.meta.main) await distRun()
