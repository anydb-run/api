import { existsSync } from 'node:fs'
import { join } from 'node:path'
import { pathToFileURL } from 'node:url'
import { ROOT } from '../moonRun.js'

const ENV_NAME_RE = /^[A-Za-z_][A-Za-z0-9_]*$/,
  SECRET_RE =
    /(?:^|_)(?:PASS|PASSWORD|TOKEN|SECRET|KEY)(?:$|_)|^(?:PG|VK|VALKEY|DATABASE|REDIS)_URL$/i

export const confDir = (app_dir) =>
    process.env.CF_CONF_DIR || join(app_dir, 'conf'),
  confResolve = (app_dir, rel_path) => {
    const user = confDir(app_dir)
    return existsSync(join(user, rel_path)) ? user : join(app_dir, 'conf.example')
  },
  cfWorkerModules = (app_file_li, with_sockets = false) => [
    ...app_file_li,
    ...(with_sockets
      ? [
          [
            'socket_bridge.js',
            join(ROOT, 'hio/cf/worker/socket_bridge.js'),
            'application/javascript+module'
          ]
        ]
      : []),
    [
      'bridge.js',
      join(ROOT, 'hio/cf/worker/bridge.js'),
      'application/javascript+module'
    ],
    [
      'bytes.js',
      join(ROOT, 'hio/cf/worker/bytes.js'),
      'application/javascript+module'
    ]
  ],
  confLoad = async (conf_dir, stage, name) => {
    const file = join(conf_dir, stage, name + '.js')
    if (!existsSync(file)) {
      throw new Error(
        'missing ' + file + '; copy conf.example/ to conf/ before running'
      )
    }
    return await import(pathToFileURL(file).href)
  },
  workerNameLoad = async (conf_dir, stage = 'cf') => {
    const mod = await confLoad(conf_dir, stage, 'CF'),
      name = mod.CF_NAME
    if (name?.constructor !== String || !name.trim()) {
      throw new Error(
        conf_dir + '/' + stage + '/CF.js must export const CF_NAME'
      )
    }
    return name.trim()
  },
  stageEnvLoad = async (conf_dir, stage, name_li = [], optional = true) => {
    const entry_li = []
    for (const name of name_li) {
      const file = join(conf_dir, stage, name + '.js')
      if (!existsSync(file)) {
        if (optional) continue
      }
      const mod = await confLoad(conf_dir, stage, name)
      for (const [key, raw] of Object.entries(mod)) {
        if (!ENV_NAME_RE.test(key)) {
          throw new Error('invalid env variable name: ' + key)
        }
        if (raw?.constructor !== String) {
          throw new Error(name + '.js export ' + key + ' must be a string')
        }
        entry_li.push([key, raw])
      }
    }
    return entry_li
  },
  envBindings = (entry_li) =>
    entry_li.map(([name, val]) => ({
      type: SECRET_RE.test(name) ? 'secret_text' : 'plain_text',
      name,
      text: String(val)
    }))
