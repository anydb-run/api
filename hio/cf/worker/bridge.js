// Non-JSPI callback bridge between MoonBit wasm-gc (hio/exec, crypto, hio/http/cf, optional hio/cf/socket)
// and Cloudflare Workers (timers, WebCrypto, ReadableStream, optional cloudflare:sockets).

import { bytesToChars, charsToBytes } from './bytes.js'

const EV_TIMER = 0,
  EV_HTTP_ABORT = 1,
  EV_SOCK_CONNECT_OK = 2,
  EV_SOCK_CONNECT_ERR = 3,
  EV_SOCK_READ_OK = 4,
  EV_SOCK_READ_ERR = 5,
  EV_SOCK_UNIT_OK = 6,
  EV_SOCK_UNIT_ERR = 7,
  NO_BODY_METHOD = new Set(['GET', 'HEAD']),
  NULL_BODY_STATUS = new Set([101, 204, 205, 304]),
  parseHeadersWire = (wire) => {
    const headers = new Headers()
    let pos = 0
    while (pos < wire.length) {
      const nl = wire.indexOf('\n', pos),
        end = nl < 0 ? wire.length : nl,
        nul = wire.indexOf('\x00', pos)
      if (nul > pos && nul < end) {
        headers.append(wire.slice(pos, nul), wire.slice(nul + 1, end))
      }
      pos = end + 1
    }
    return headers
  },
  sanitizeHeaderField = (s) => s.replace(/[\r\n\0]/g, '')

export const createBridge = (wasmModule, connectFn = null) => {
  const timers = new Map(),
    sockets = new Map(),
    tasks = new Map(),
    httpReqs = new Map()
  let nextSockId = 1,
    nextReqId = 1,
    exports = null

  const emit = (kind, id, iv = 0, sv = '') => exports.cf_on(kind, id, iv, sv),
    errMsg = (err) => err?.message || String(err),
    abortHttpReq = (reqId, st) => {
      st.closed = true
      st.controller = null
      httpReqs.delete(reqId)
      emit(EV_HTTP_ABORT, reqId)
    },
    nextId = (cur) => (cur >= 0x7fffffff ? 1 : cur + 1),
    releaseStream = (stream) => {
      if (!stream) return
      try {
        stream.releaseLock()
      } catch {}
    },
    closeSocketState = (sockId) => {
      const st = sockets.get(sockId)
      if (!st) return
      sockets.delete(sockId)
      st.closed = true
      try {
        st.reader?.cancel().catch(() => {})
      } catch {}
      try {
        st.writer?.abort().catch(() => {})
      } catch {}
      releaseStream(st.reader)
      releaseStream(st.writer)
      st.reader = undefined
      st.writer = undefined
      try {
        st.socket?.close()
      } catch {}
    },
    imports = {
      env: {
        now_ms: () => Date.now(),
        mono_now_ms: () =>
          Math.trunc(
            typeof performance !== 'undefined' ? performance.now() : Date.now()
          ),
        mono_now_us: () =>
          Math.trunc(
            (typeof performance !== 'undefined'
              ? performance.now()
              : Date.now()) * 1000
          ),
        log_write: (level, line) => {
          if (level >= 3) console.error(line)
          else if (level === 2) console.warn(line)
          else if (level === 0) console.debug(line)
          else console.log(line)
        },
        timer_set: (id, ms) => {
          const handle = setTimeout(() => {
            timers.delete(id)
            emit(EV_TIMER, id)
          }, ms)
          timers.set(id, handle)
        },
        timer_cancel: (id) => {
          const handle = timers.get(id)
          if (handle !== undefined) {
            clearTimeout(handle)
            timers.delete(id)
          }
        },
        random_bytes: (len) => {
          if (len <= 0) return ''
          const buf = new Uint8Array(len)
          for (let off = 0; off < len; off += 65536) {
            crypto.getRandomValues(
              buf.subarray(off, Math.min(off + 65536, len))
            )
          }
          return bytesToChars(buf)
        },
        socket_connect: (opId, host, port, mode) => {
          if (!connectFn) {
            queueMicrotask(() =>
              emit(
                EV_SOCK_CONNECT_ERR,
                opId,
                0,
                'cloudflare:sockets not enabled; use socket_bridge.js'
              )
            )
            return
          }
          const sockId = nextSockId
          nextSockId = nextId(nextSockId)
          const secureTransport = ['off', 'on', 'starttls'][mode] || 'off',
            st = {
              socket: null,
              reader: undefined,
              writer: undefined,
              closed: false
            }
          sockets.set(sockId, st)
          ;(async () => {
            try {
              const socket = connectFn(
                { hostname: host, port },
                { secureTransport }
              )
              st.socket = socket
              await socket.opened
              if (st.closed) {
                try {
                  socket.close()
                } catch {}
                emit(EV_SOCK_CONNECT_ERR, opId, 0, 'socket closed')
                return
              }
              emit(EV_SOCK_CONNECT_OK, opId, sockId)
            } catch (err) {
              closeSocketState(sockId)
              emit(EV_SOCK_CONNECT_ERR, opId, 0, errMsg(err))
            }
          })()
        },
        socket_read: (opId, sockId) => {
          const st = sockets.get(sockId)
          if (!st || st.closed) {
            queueMicrotask(() => emit(EV_SOCK_READ_OK, opId))
            return
          }
          ;(async () => {
            try {
              if (!st.reader) st.reader = st.socket.readable.getReader()
              while (true) {
                const { value, done } = await st.reader.read()
                if (done) {
                  emit(EV_SOCK_READ_OK, opId)
                  return
                }
                if (value && value.byteLength > 0) {
                  emit(EV_SOCK_READ_OK, opId, 0, bytesToChars(value))
                  return
                }
              }
            } catch (err) {
              emit(EV_SOCK_READ_ERR, opId, 0, errMsg(err))
            }
          })()
        },
        socket_write: (opId, sockId, data) => {
          const st = sockets.get(sockId)
          if (!st || st.closed) {
            queueMicrotask(() =>
              emit(EV_SOCK_UNIT_ERR, opId, 0, 'socket closed')
            )
            return
          }
          ;(async () => {
            try {
              if (!st.writer) st.writer = st.socket.writable.getWriter()
              await st.writer.write(charsToBytes(data))
              emit(EV_SOCK_UNIT_OK, opId)
            } catch (err) {
              emit(EV_SOCK_UNIT_ERR, opId, 0, errMsg(err))
            }
          })()
        },
        socket_start_tls: (opId, sockId) => {
          const st = sockets.get(sockId)
          if (!st || st.closed) {
            queueMicrotask(() =>
              emit(EV_SOCK_UNIT_ERR, opId, 0, 'socket closed')
            )
            return
          }
          ;(async () => {
            try {
              releaseStream(st.reader)
              releaseStream(st.writer)
              st.reader = undefined
              st.writer = undefined
              st.socket = st.socket.startTls()
              await st.socket.opened
              if (st.closed) {
                try {
                  st.socket.close()
                } catch {}
                emit(EV_SOCK_UNIT_ERR, opId, 0, 'socket closed')
                return
              }
              emit(EV_SOCK_UNIT_OK, opId)
            } catch (err) {
              emit(EV_SOCK_UNIT_ERR, opId, 0, errMsg(err))
            }
          })()
        },
        socket_close: (sockId) => {
          closeSocketState(sockId)
        },
        task_resolve: (reqId, result) => {
          const entry = tasks.get(reqId)
          if (entry) {
            tasks.delete(reqId)
            entry.resolve(result)
          }
        },
        task_reject: (reqId, err) => {
          const entry = tasks.get(reqId)
          if (entry) {
            tasks.delete(reqId)
            entry.reject(new Error(err))
          }
        },
        http_head: (reqId, status, headersWire) => {
          const st = httpReqs.get(reqId)
          if (!st || st.headSent || st.closed) return
          st.headSent = true
          try {
            const headers = parseHeadersWire(headersWire)
            if (NULL_BODY_STATUS.has(status)) {
              st.closed = true
              httpReqs.delete(reqId)
              st.resolveHead(new Response(null, { status, headers }))
              return
            }
            const stream = new ReadableStream({
              start: (controller) => {
                st.controller = controller
                for (const chunk of st.pendingChunks) {
                  controller.enqueue(chunk)
                }
                st.pendingChunks.length = 0
                if (st.ended) {
                  try {
                    controller.close()
                  } catch {}
                  httpReqs.delete(reqId)
                }
              },
              cancel: () => {
                abortHttpReq(reqId, st)
              }
            })
            st.resolveHead(new Response(stream, { status, headers }))
          } catch (err) {
            st.closed = true
            httpReqs.delete(reqId)
            st.rejectHead(err)
          }
        },
        http_full: (reqId, status, headersWire, bodyChars) => {
          const st = httpReqs.get(reqId)
          if (!st || st.headSent || st.closed) return
          st.headSent = true
          st.closed = true
          st.ended = true
          httpReqs.delete(reqId)
          try {
            const headers = parseHeadersWire(headersWire),
              body = NULL_BODY_STATUS.has(status)
                ? null
                : bodyChars.length > 0
                  ? charsToBytes(bodyChars)
                  : new Uint8Array(0)
            st.resolveHead(new Response(body, { status, headers }))
          } catch (err) {
            st.rejectHead(err)
          }
        },
        http_chunk: (reqId, data) => {
          const st = httpReqs.get(reqId)
          if (!st || st.closed) return
          const bytes = charsToBytes(data)
          if (bytes.byteLength === 0) return
          if (st.controller) {
            try {
              st.controller.enqueue(bytes)
            } catch {
              abortHttpReq(reqId, st)
            }
          } else {
            st.pendingChunks.push(bytes)
          }
        },
        http_end: (reqId) => {
          const st = httpReqs.get(reqId)
          if (!st || st.closed) return
          st.ended = true
          if (st.controller) {
            try {
              st.controller.close()
            } catch {}
            httpReqs.delete(reqId)
          } else if (!st.headSent) {
            st.headSent = true
            httpReqs.delete(reqId)
            st.resolveHead(new Response(null, { status: 204 }))
          }
        },
        http_err: (reqId, msg) => {
          const st = httpReqs.get(reqId)
          if (!st) return
          httpReqs.delete(reqId)
          st.closed = true
          if (!st.headSent) {
            st.rejectHead(new Error(msg))
          } else if (st.controller) {
            try {
              st.controller.error(new Error(msg))
            } catch {}
          }
        },
        env_has: (reqId, key) => {
          const st = httpReqs.get(reqId),
            env = st?.env
          return env && env[key] !== undefined && env[key] !== null ? 1 : 0
        },
        env_get: (reqId, key) => {
          const st = httpReqs.get(reqId),
            val = st?.env?.[key]
          return val === undefined || val === null ? '' : String(val)
        }
      }
    },
    instance = new WebAssembly.Instance(wasmModule, imports)

  exports = instance.exports

  return {
    exports,
    runTask: (fn, arg) =>
      new Promise((resolve, reject) => {
        const reqId = nextReqId
        nextReqId = nextId(nextReqId)
        tasks.set(reqId, { resolve, reject })
        try {
          fn(reqId, arg)
        } catch (err) {
          tasks.delete(reqId)
          reject(err)
        }
      }),
    handleFetch: async (request, env = {}) => {
      const reqId = nextReqId
      nextReqId = nextId(nextReqId)
      const url = new URL(request.url),
        method = request.method.toUpperCase(),
        query = url.search.startsWith('?') ? url.search.slice(1) : url.search,
        host = request.headers.get('host') || url.host,
        peerIp = request.headers.get('cf-connecting-ip') || ''
      let headersWire = ''
      for (const [k, v] of request.headers.entries()) {
        headersWire +=
          sanitizeHeaderField(k) + '\x00' + sanitizeHeaderField(v) + '\n'
      }
      const bodyChars =
        NO_BODY_METHOD.has(method) || !request.body
          ? ''
          : bytesToChars(new Uint8Array(await request.arrayBuffer()))

      return await new Promise((resolveHead, rejectHead) => {
        httpReqs.set(reqId, {
          env,
          resolveHead,
          rejectHead,
          headSent: false,
          controller: null,
          closed: false,
          ended: false,
          pendingChunks: []
        })
        try {
          exports.http_start(
            reqId,
            method,
            url.pathname,
            query,
            host,
            peerIp,
            headersWire,
            bodyChars
          )
        } catch (err) {
          httpReqs.delete(reqId)
          rejectHead(err)
        }
      })
    }
  }
}
