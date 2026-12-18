#!/usr/bin/env -S bun
import captchaWasmDist from './captcha/wasm/dist.js'

await captchaWasmDist(process.argv[2])
