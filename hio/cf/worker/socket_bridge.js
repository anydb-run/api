// Socket-enabled Cloudflare Workers bridge importing `cloudflare:sockets`.
// Pure HTTP/RPC Workers should use `./bridge.js` directly to avoid unused socket imports.

import { connect } from 'cloudflare:sockets'
import { createBridge } from './bridge.js'

export const createSocketBridge = (wasmModule) =>
  createBridge(wasmModule, connect)
