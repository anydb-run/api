#!/usr/bin/env bun
import { copyFileSync, existsSync, rmSync } from 'node:fs'
import { join, resolve } from 'node:path'
import {
  ART_ABS,
  ART_AFTER,
  ART_BEFORE,
  ART_BR,
  wasmBuild
} from '../../../tool/lib/build.js'
import {
  INSPECT_JS_STRING,
  wasmAssertClean
} from '../../../tool/lib/cf/wasmInspect.js'
import {
  closeTcpServer,
  startMockPgServer,
  startMockVkServer,
  startSlowTcpServer
} from '../../../tool/lib/mockDb.js'
import sizeFmt from '../../../tool/lib/sizeFmt.js'
import { wasmAssertSimd } from '../../../tool/lib/wasmOpt.js'
import { workerdStart } from '../../../tool/lib/cf/workerd.js'

const ROOT = resolve(import.meta.dirname, '..', '..', '..')
const WORKER_DIR = join(ROOT, 'hio', 'cf', 'e2e', 'worker')
const WORKER_WASM = join(WORKER_DIR, 'e2e.wasm')

const assert = (cond, msg) => {
  if (!cond) throw new Error('Assertion failed: ' + msg)
}

const checkCfE2e = async () => {
  const proc = Bun.spawn(
    ['moon', 'check', '--target', 'wasm-gc', '--deny-warn', 'hio/cf/e2e'],
    { cwd: ROOT, stdout: 'pipe', stderr: 'pipe' }
  )
  const [code, stdout, stderr] = await Promise.all([
    proc.exited,
    new Response(proc.stdout).text(),
    new Response(proc.stderr).text()
  ])
  if (code !== 0) {
    throw new Error(
      `moon check hio/cf/e2e failed (${code}):\n${stdout}\n${stderr}`
    )
  }
}

const postProbe = async (cfg) => {
  const resp = await fetch('http://127.0.0.1:18787/', {
    method: 'POST',
    headers: { 'content-type': 'application/json' },
    body: JSON.stringify(cfg)
  })
  const text = await resp.text()
  assert(
    resp.status === 200,
    'expected HTTP 200, got ' + resp.status + ': ' + text
  )
  return JSON.parse(text)
}

console.log('1. Building hio/cf/e2e (wasm-gc release)...')
await checkCfE2e()
const wasmArt = await wasmBuild('hio/cf/e2e', '-O3')
copyFileSync(wasmArt[ART_ABS], WORKER_WASM)
await wasmAssertSimd(WORKER_WASM)
const inspectRes = await wasmAssertClean(WORKER_WASM)
console.log(
  `   wasm size: ${sizeFmt(wasmArt[ART_BEFORE])} -> ${sizeFmt(wasmArt[ART_AFTER])} (br ${sizeFmt(wasmArt[ART_BR])})`
)

const jsStringImports = inspectRes[INSPECT_JS_STRING]
for (const reqName of ['length', 'charCodeAt', 'concat', 'fromCharCodeArray']) {
  assert(jsStringImports.includes(reqName), 'missing wasm:js-string.' + reqName)
}
console.log('   wasm:js-string builtins:', JSON.stringify(jsStringImports))

const slowPg = await startSlowTcpServer()
const healthyPg = await startMockPgServer({ version: 'PostgreSQL 17.0 (mock)' })
const slowVk = await startSlowTcpServer()
const healthyVk = await startMockVkServer()

let stopWorkerd = null
try {
  console.log('2. Starting workerd on 127.0.0.1:18787...')
  ;[, stopWorkerd] = await workerdStart(
    join(WORKER_DIR, 'workerd.capnp'),
    'http://127.0.0.1:18787/',
    10000,
    WORKER_DIR
  )

  console.log(
    '3. Running mock non-JSPI failover + binary + race/timeout probe in workerd...'
  )
  const healthRes = await fetch('http://127.0.0.1:18787/')
  assert(healthRes.status === 200, 'GET / status !== 200')
  const healthData = await healthRes.json()
  assert(healthData.ok === true, 'GET / ok !== true')
  assert(healthData.runtime === 'workerd-non-jspi', 'GET / unexpected runtime')

  const rtOnlyRes = await fetch('http://127.0.0.1:18787/probe')
  assert(rtOnlyRes.status === 200, 'GET /probe status !== 200')
  const rtOnlyData = await rtOnlyRes.json()
  assert(rtOnlyData.ok === true, 'GET /probe ok !== true')
  assert(rtOnlyData.postgres === null, 'GET /probe postgres !== null')
  assert(rtOnlyData.valkey === null, 'GET /probe valkey !== null')
  assert(rtOnlyData.rt?.race === 'fast', 'GET /probe rt.race mismatch')
  assert(
    rtOnlyData.rt?.timeout_none === true,
    'GET /probe rt.timeout_none mismatch'
  )

  const mockData = await postProbe({
    hedge_ms: 40,
    pg_db: 'demo',
    pg_user: 'alice',
    pg_peers: [
      { host: '127.0.0.1', port: slowPg.port },
      { host: '127.0.0.1', port: healthyPg.port }
    ],
    vk_peers: [
      { host: '127.0.0.1', port: slowVk.port },
      { host: '127.0.0.1', port: healthyVk.port }
    ]
  })
  console.log('   mock probe:', JSON.stringify(mockData))
  assert(mockData.ok === true, 'mock ok !== true')
  assert(mockData.runtime === 'workerd-non-jspi', 'unexpected runtime')
  assert(
    mockData.postgres?.peer === `127.0.0.1:${healthyPg.port}`,
    'PG failover mismatch'
  )
  assert(
    mockData.postgres?.version === 'PostgreSQL 17.0 (mock)',
    'PG version mismatch'
  )
  assert(mockData.postgres?.param === '42', 'PG param mismatch')
  assert(
    mockData.valkey?.peer === `127.0.0.1:${healthyVk.port}`,
    'VK failover mismatch'
  )
  assert(mockData.valkey?.ping === 'PONG', 'VK ping mismatch')
  assert(mockData.valkey?.val === 'cf_val', 'VK val mismatch')
  assert(mockData.valkey?.bin_ok === true, 'VK binary round-trip failed')
  assert(mockData.valkey?.cnt === 1, 'VK cnt mismatch')
  assert(mockData.rt?.race === 'fast', 'rt.race mismatch')
  assert(mockData.rt?.timeout_none === true, 'rt.timeout_none mismatch')

  if (process.env.ANYDB_LIVE_DOCKER === '1') {
    console.log(
      '4. Running LIVE Docker PG 19 + Valkey 9 failover probe inside workerd...'
    )
    const liveData = await postProbe({
      hedge_ms: 40,
      pg_db: 'demo',
      pg_user: 'postgres',
      pg_pass: 'postgres',
      pg_peers: [
        { host: '127.0.0.1', port: slowPg.port },
        { host: '127.0.0.1', port: 15432 },
        { host: '127.0.0.1', port: 15433 }
      ],
      vk_pass: 'vkpass',
      vk_peers: [
        { host: '127.0.0.1', port: slowVk.port },
        { host: '127.0.0.1', port: 16379 },
        { host: '127.0.0.1', port: 16380 }
      ]
    })
    console.log('   live probe:', JSON.stringify(liveData))
    assert(liveData.ok === true, 'live ok !== true')
    assert(
      liveData.postgres?.peer === '127.0.0.1:15432' ||
        liveData.postgres?.peer === '127.0.0.1:15433',
      'live PG peer unexpected: ' + JSON.stringify(liveData.postgres)
    )
    assert(
      String(liveData.postgres?.version || '').startsWith('PostgreSQL '),
      'unexpected live PG version: ' + JSON.stringify(liveData.postgres)
    )
    assert(liveData.postgres?.param === '42', 'live PG param mismatch')
    assert(
      liveData.valkey?.peer === '127.0.0.1:16379' ||
        liveData.valkey?.peer === '127.0.0.1:16380',
      'live VK peer unexpected: ' + JSON.stringify(liveData.valkey)
    )
    assert(liveData.valkey?.ping === 'PONG', 'live VK ping mismatch')
    assert(liveData.valkey?.val === 'cf_val', 'live VK val mismatch')
    assert(liveData.valkey?.bin_ok === true, 'live VK binary failed')
    assert(liveData.valkey?.cnt >= 1, 'live VK cnt mismatch')
    assert(liveData.rt?.race === 'fast', 'live rt.race mismatch')
    assert(liveData.rt?.timeout_none === true, 'live rt.timeout_none mismatch')
  }

  console.log('CF WORKERD E2E PASSED!')
} finally {
  await closeTcpServer(slowPg)
  await closeTcpServer(healthyPg)
  await closeTcpServer(slowVk)
  await closeTcpServer(healthyVk)
  if (stopWorkerd) {
    await stopWorkerd()
  }
  if (existsSync(WORKER_WASM)) rmSync(WORKER_WASM)
}
