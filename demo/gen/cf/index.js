import wasmModule from './app.wasm'
import { createSocketBridge } from './socket_bridge.js'

let bridge = null

const bridgeGet = () => {
  if (!bridge) bridge = createSocketBridge(wasmModule)
  return bridge
}

export default {
  fetch: (request, env) => bridgeGet().handleFetch(request, env)
}
