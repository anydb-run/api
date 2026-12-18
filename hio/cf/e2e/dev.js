#!/usr/bin/env -S bun
import {
  copyFileSync,
  existsSync,
  readFileSync,
  rmSync,
  writeFileSync
} from 'node:fs'
import { join } from 'node:path'
import { ART_ABS, ART_AFTER, wasmBuild } from '../../../tool/lib/build.js'
import { confDir, stageEnvLoad } from '../../../tool/lib/cf/conf.js'
import { capnpRender, workerdServe } from '../../../tool/lib/cf/workerd.js'
import { ROOT } from '../../../tool/lib/moonRun.js'
import sizeFmt from '../../../tool/lib/sizeFmt.js'

const WORKER_DIR = join(ROOT, 'hio', 'cf', 'e2e', 'worker')
const WORKER_WASM = join(WORKER_DIR, 'e2e.wasm')
const BASE_CAPNP = join(WORKER_DIR, 'workerd.capnp')
const DEV_CAPNP = join(WORKER_DIR, 'workerd.dev.capnp')

const cleanup = () => {
  if (existsSync(DEV_CAPNP)) rmSync(DEV_CAPNP)
  if (existsSync(WORKER_WASM)) rmSync(WORKER_WASM)
}

const conf_dir = confDir(ROOT)
let env_entry_li
try {
  env_entry_li = await stageEnvLoad(conf_dir, 'dev', ['PG', 'VALKEY'], false)
} catch (err) {
  throw new Error(
    (err?.message || String(err)) +
      '\nrun ./init.sh or copy conf.example/ to conf/ first'
  )
}

const wasm_art = await wasmBuild('hio/cf/e2e', '-Oz')

copyFileSync(wasm_art[ART_ABS], WORKER_WASM)
const base_capnp = readFileSync(BASE_CAPNP, 'utf8')
writeFileSync(DEV_CAPNP, capnpRender(base_capnp, env_entry_li))

console.log(
  'built e2e.wasm (' +
    sizeFmt(wasm_art[ART_AFTER]) +
    '), dev env = ' +
    env_entry_li.map(([k]) => k).join(',')
)

await workerdServe(DEV_CAPNP, WORKER_DIR, cleanup)
