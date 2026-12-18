import { existsSync } from 'node:fs'
import { homedir } from 'node:os'
import { join } from 'node:path'
import { pathToFileURL } from 'node:url'

const API_BASE = 'https://api.cloudflare.com/client/v4'

export const COMPAT_DATE = '2026-12-01',
  COMPAT_FLAGS = ['wasm_esm_integration_builtins'],
  CF_UPLOAD = 0,
  CF_SUBDOMAIN_ENABLE = 1,
  CF_WORKERS_DEV_BASE = 2,
  cfClient = async (
    token_path = process.env.CF_CONFIG ||
      join(homedir(), '.config', 'token', 'cf.js')
  ) => {
    if (!existsSync(token_path)) {
      throw new Error('missing Cloudflare token config: ' + token_path)
    }
    const { CF_TOKEN, CF_ID } = await import(pathToFileURL(token_path).href),
      call = async (
        path,
        headers_extra = [],
        method = 'GET',
        body = undefined
      ) => {
        const headers = { Authorization: 'Bearer ' + CF_TOKEN }
        for (const [k, v] of headers_extra) {
          headers[k] = v
        }
        const response = await fetch(API_BASE + path, {
            method,
            headers,
            body
          }),
          data = await response.json()
        if (!data.success) {
          throw new Error(
            'Cloudflare API failed: ' + JSON.stringify(data.errors)
          )
        }
        return data.result
      },
      scriptPath = (name) => '/accounts/' + CF_ID + '/workers/scripts/' + name,
      upload = async (name, main_module, module_li, binding_li = []) => {
        const metadata = {
            main_module,
            compatibility_date: COMPAT_DATE,
            compatibility_flags: COMPAT_FLAGS,
            bindings: binding_li
          },
          form = new FormData()
        form.set('metadata', JSON.stringify(metadata))
        for (const [filename, content, mime] of module_li) {
          const type =
            mime ||
            (filename.endsWith('.wasm')
              ? 'application/wasm'
              : 'application/javascript+module')
          form.set(filename, new Blob([content], { type }), filename)
        }
        return await call(scriptPath(name), [], 'PUT', form)
      },
      subdomainEnable = async (name) => {
        await call(
          scriptPath(name) + '/subdomain',
          [['content-type', 'application/json']],
          'POST',
          JSON.stringify({ enabled: true })
        )
      },
      workersDevBase = async (name) => {
        const subdomain = await call(
          '/accounts/' + CF_ID + '/workers/subdomain'
        )
        return 'https://' + name + '.' + subdomain.subdomain + '.workers.dev'
      }
    return [upload, subdomainEnable, workersDevBase]
  }
