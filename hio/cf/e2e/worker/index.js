import WASM_MODULE from './e2e.wasm'
import { createSocketBridge } from './socket_bridge.js'

let bridgeCache = null

const getBridge = () => {
  if (!bridgeCache) bridgeCache = createSocketBridge(WASM_MODULE)
  return bridgeCache
}

const envProbeConfig = (env) => {
  const cfg = {}
  if (env.PG_HOST) {
    cfg.pg_peers = [{ host: env.PG_HOST, port: Number(env.PG_PORT || '5432') }]
    cfg.pg_db = env.PG_DB || 'demo'
    cfg.pg_user = env.PG_USER || ''
    cfg.pg_pass = env.PG_PASS || ''
    cfg.pg_tls = env.PG_TLS || 'off'
  }
  if (env.VALKEY_HOST) {
    cfg.vk_peers = [
      { host: env.VALKEY_HOST, port: Number(env.VALKEY_PORT || '6379') }
    ]
    cfg.vk_user = env.VALKEY_USER || ''
    cfg.vk_pass = env.VALKEY_PASS || ''
    cfg.vk_tls = env.VALKEY_TLS || 'off'
  }
  return cfg
}

export default {
  async fetch(request, env) {
    const url = new URL(request.url)
    if (
      request.method === 'GET' &&
      (url.pathname === '/' || url.pathname === '/health')
    ) {
      return Response.json({ ok: true, runtime: 'workerd-non-jspi' })
    }
    const isProbeGet = request.method === 'GET' && url.pathname === '/probe'
    const isProbePost =
      request.method === 'POST' &&
      (url.pathname === '/' || url.pathname === '/probe')
    if (!isProbeGet && !isProbePost) {
      return Response.json({ error: 'not_found' }, { status: 404 })
    }
    const rawBody = isProbePost ? await request.text() : ''
    const body = rawBody.trim()
      ? rawBody
      : env.PROBE_CONFIG || JSON.stringify(envProbeConfig(env))
    const bridge = getBridge()
    try {
      const jsonText = await bridge.runTask(bridge.exports.start_probe, body)
      return new Response(jsonText, {
        status: 200,
        headers: { 'content-type': 'application/json' }
      })
    } catch (err) {
      return Response.json(
        { ok: false, error: err.stack || String(err) },
        { status: 500 }
      )
    }
  }
}
