import { basename } from 'node:path'
import { ART_ABS, ART_AFTER, ART_BEFORE, ART_BR, wasmBuild } from '../build.js'
import sizeFmt from '../sizeFmt.js'
import { optFind, wasmAssertSimd } from '../wasmOpt.js'
import { minifyFile } from '../jsMin.js'
import {
  CF_SUBDOMAIN_ENABLE,
  CF_UPLOAD,
  CF_WORKERS_DEV_BASE,
  cfClient
} from './api.js'
import { envBindings } from './conf.js'
import { INSPECT_JS_STRING, wasmAssertClean } from './wasmInspect.js'

export const DEPLOY_LEVEL = 1,
  DEPLOY_MAX_BYTES = 2,
  DEPLOY_MAIN = 3,
  DEPLOY_WASM_NAME = 4,
  DEPLOY_TOKEN_PATH = 5,
  DEPLOY_READY_PATH = 6,
  DEPLOY_ASSERT_SIMD = 7

const READY_ATTEMPTS = 30,
  READY_DELAY_MS = 1000,
  RETRY_ATTEMPTS = 6,
  RETRY_DELAY_MS = 1000,
  sleepMs = (ms) => new Promise((resolve) => setTimeout(resolve, ms)),
  waitReady = async (url, attempts, delay_ms) => {
    for (let i = 0; i < attempts; ++i) {
      try {
        const resp = await fetch(url)
        if (resp.status === 200) return true
      } catch {}
      await sleepMs(delay_ms)
    }
    return false
  },
  runRetry = async (fn, attempts, delay_ms) => {
    let last_err = null
    for (let i = 0; i < attempts; ++i) {
      try {
        return await fn()
      } catch (err) {
        last_err = err
        if (i + 1 < attempts) await sleepMs(delay_ms)
      }
    }
    throw last_err
  },
  buildWorker = async (pkg_rel, worker_file_li, opt_li = []) => {
    const level = optFind(opt_li, DEPLOY_LEVEL, '-Oz'),
      max_bytes = optFind(opt_li, DEPLOY_MAX_BYTES, 0),
      wasm_name_opt = optFind(opt_li, DEPLOY_WASM_NAME, ''),
      assert_simd = Boolean(optFind(opt_li, DEPLOY_ASSERT_SIMD, false)),
      wasm_art = await wasmBuild(pkg_rel, level),
      wasm_abs = wasm_art[ART_ABS],
      before = wasm_art[ART_BEFORE],
      after = wasm_art[ART_AFTER],
      br = wasm_art[ART_BR],
      saved =
        before > 0 ? (((before - after) / before) * 100).toFixed(1) : '0.0',
      inspect_res = await wasmAssertClean(wasm_abs, max_bytes),
      wasm_bytes = await Bun.file(wasm_abs).arrayBuffer(),
      wasm_name = wasm_name_opt || basename(wasm_abs)
    if (assert_simd) await wasmAssertSimd(wasm_abs)

    console.log(
      'optimized wasm: ' +
        sizeFmt(before) +
        ' -> ' +
        sizeFmt(after) +
        ' (-' +
        saved +
        '%), br=' +
        sizeFmt(br) +
        ', js-string=' +
        inspect_res[INSPECT_JS_STRING].length
    )

    // workerd uses the first module as its JavaScript entry point.
    const module_li = []
    for (const [mod_name, abs_or_content, mime] of worker_file_li) {
      const content =
        abs_or_content instanceof ArrayBuffer ||
        ArrayBuffer.isView(abs_or_content)
          ? abs_or_content
          : mime?.includes('javascript')
            ? await minifyFile(abs_or_content)
            : await Bun.file(abs_or_content).text()
      module_li.push([mod_name, content, mime || ''])
    }

    module_li.push([wasm_name, wasm_bytes, 'application/wasm'])
    return module_li
  },
  cfDeploy = async (
    pkg_rel,
    worker_name,
    worker_file_li,
    env_entry_li,
    check_case_li,
    opt_li = []
  ) => {
    const main_module = optFind(opt_li, DEPLOY_MAIN, 'index.js'),
      token_path = optFind(opt_li, DEPLOY_TOKEN_PATH, undefined),
      module_li = await buildWorker(pkg_rel, worker_file_li, opt_li),
      client = await cfClient(token_path),
      upload = client[CF_UPLOAD],
      subdomainEnable = client[CF_SUBDOMAIN_ENABLE],
      workersDevBase = client[CF_WORKERS_DEV_BASE],
      binding_li = envBindings(env_entry_li),
      app = await upload(worker_name, main_module, module_li, binding_li)

    console.log('uploaded worker ' + worker_name + ' (etag ' + app.etag + ')')
    await subdomainEnable(worker_name)
    const base = await workersDevBase(worker_name)
    console.log('deployed URL = ' + base)

    const ready = await waitReady(
      base + optFind(opt_li, DEPLOY_READY_PATH, '/health'),
      READY_ATTEMPTS,
      READY_DELAY_MS
    )
    if (!ready) {
      throw new Error('deployed worker did not become ready at ' + base)
    }

    let failed = 0
    for (const [case_name, case_fn] of check_case_li) {
      try {
        const res = await runRetry(
          () => case_fn(base),
          RETRY_ATTEMPTS,
          RETRY_DELAY_MS
        )
        console.log('PASS ' + case_name + ' ' + JSON.stringify(res))
      } catch (err) {
        console.log('FAIL ' + case_name + ' ' + (err?.message || String(err)))
        ++failed
      }
    }
    if (failed > 0) {
      throw new Error('deploy smoke checks failed: ' + failed)
    }
    return base
  }

export { buildWorker }
export default cfDeploy
