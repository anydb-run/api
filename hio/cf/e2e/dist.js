#!/usr/bin/env -S bun
import { join } from 'node:path'
import {
  cfWorkerModules,
  confDir,
  stageEnvLoad,
  workerNameLoad
} from '../../../tool/lib/cf/conf.js'
import cfDeploy, { DEPLOY_WASM_NAME } from '../../../tool/lib/cf/deploy.js'
import { ROOT } from '../../../tool/lib/moonRun.js'

const assert = (cond, msg) => {
  if (!cond) throw new Error(msg)
}

const conf_dir = confDir(ROOT)
const worker_name =
  process.env.CF_WORKER_NAME || (await workerNameLoad(conf_dir, 'cf'))
const env_entry_li = await stageEnvLoad(conf_dir, 'cf', ['PG', 'VALKEY'], true)
const env_map = Object.fromEntries(env_entry_li)

const worker_file_li = cfWorkerModules(
  [
    [
      'index.js',
      join(ROOT, 'hio/cf/e2e/worker/index.js'),
      'application/javascript+module'
    ]
  ],
  true
)

const check_case_li = [
  [
    'health',
    async (base) => {
      const resp = await fetch(base + '/')
      assert(resp.status === 200, 'status ' + resp.status)
      const data = await resp.json()
      assert(data.ok === true, 'health ok !== true')
      return data
    }
  ]
]

if (
  process.env.CF_TEST_DATA !== '0' &&
  (env_map.PG_HOST || env_map.VALKEY_HOST)
) {
  check_case_li.push([
    'probe',
    async (base) => {
      const resp = await fetch(base + '/probe')
      const data = await resp.json()
      assert(resp.status === 200 && data.ok === true, JSON.stringify(data))
      if (env_map.PG_HOST) {
        assert(
          String(data.postgres?.version || '').startsWith('PostgreSQL '),
          'unexpected postgres payload: ' + JSON.stringify(data.postgres)
        )
      }
      if (env_map.VALKEY_HOST) {
        assert(
          data.valkey?.ping === 'PONG' && data.valkey?.bin_ok === true,
          'unexpected valkey payload: ' + JSON.stringify(data.valkey)
        )
      }
      return data
    }
  ])
}

console.log(
  'worker = ' +
    worker_name +
    ', env vars = ' +
    (env_entry_li.map(([k]) => k).join(',') || '(none)')
)

await cfDeploy(
  'hio/cf/e2e',
  worker_name,
  worker_file_li,
  env_entry_li,
  check_case_li,
  [[DEPLOY_WASM_NAME, 'e2e.wasm']]
)
