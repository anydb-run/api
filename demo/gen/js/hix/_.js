import { bytes, str, struct, u8, u32, vec } from '@i18n.site/icode/encode.js'

export const DEFAULT_BATCH_LEN = 64,
  DEFAULT_BATCH_BYTE = 256 * 1024,
  EXTRA_CAPTCHA_ANSWER = 1,
  ERR_STATE = 0,
  ERR_PAYLOAD = 1,
  STATE_OK = 0,
  STATE_STREAM_ITEM = 1,
  STATE_STREAM_END = 2,
  STATE_ERR = 3,
  STATE_CAPTCHA = 10,
  STATE_NEED_SIGNIN = 11,
  STATE_NO_PERMISSION = 12,
  STATE_RATE_LIMIT = 13,
  STATE_TIMEOUT = 14,
  STATE_MISS_FUNC = 100,
  STATE_ARGS_INVALID = 101,
  STATE_BATCH_LIMIT = 102,
  STATE_INTERNAL = 103,
  STATE_MIDDLEWARE_ERR = 104

const STATUS = /* @__PURE__ */ Symbol(),
  EMPTY = /* @__PURE__ */ new Uint8Array(0),
  EMPTY_LIST = [],
  MAX_FRAME_LEN = 64 * 1024 * 1024,
  CALL_LI = /* @__PURE__ */ struct([
    vec(u32),
    vec(str),
    vec(bytes),
    vec(struct([u8, bytes]))
  ]),
  setter = (apply) => (value) => {
    const prev = apply(value)
    return () => apply(prev)
  },
  statusErr = (state, payload) => {
    const err = new Error('RPC ' + state)
    Object.defineProperty(err, STATUS, { value: [state, payload] })
    return err
  },
  abortErr = () => new DOMException('The operation was aborted.', 'AbortError'),
  validState = (state) =>
    state <= STATE_ERR ||
    (state >= STATE_CAPTCHA && state <= STATE_TIMEOUT) ||
    (state >= STATE_MISS_FUNC && state <= STATE_MIDDLEWARE_ERR),
  pendingSignin = /* @__PURE__ */ new WeakSet(),
  runSignin = async (open) => {
    if (pendingSignin.has(open)) return
    pendingSignin.add(open)
    try {
      await open()
    } catch {
    } finally {
      pendingSignin.delete(open)
    }
  }

let base,
  customFetch,
  signinFn,
  solveFn,
  batchLimitVal,
  batchBytesVal

const listener = { __proto__: null },
  nativeFetch = (url, opts) => fetch(url, opts),
  assignBase = (url) => {
    const prev = base
    base = url
    return prev
  },
  assignFetch = (fn) => {
    const prev = customFetch
    customFetch = fn
    return prev
  },
  assignCaptcha = (fn) => {
    const prev = solveFn
    solveFn = fn
    return prev
  },
  assignSignin = (fn) => {
    const prev = signinFn
    signinFn = fn
    return prev
  },
  positive = (assign) => (value) => {
    if (value > 0 || value === null) return assign(value)
  },
  statusSetter = (state) => (fn) => {
    const prev = listener[state]
    listener[state] = fn || undefined
    return () => {
      listener[state] = prev
    }
  }

export const statusOf = (err) => err?.[STATUS],
  init = (url) => {
    const prev = assignBase(url.replace(/\/+$/, ''))
    return () => {
      base = prev
    }
  },
  baseUrl = () => {
    if (base === undefined) {
      throw new Error('Call init(url) before using relative RPC routes')
    }
    return base
  },
  transport = () => customFetch ?? nativeFetch,
  net = (url, opts) => transport()(url, opts),
  setFetch = /* @__PURE__ */ setter(assignFetch),
  setCaptcha = /* @__PURE__ */ setter(assignCaptcha),
  setSignin = /* @__PURE__ */ setter(assignSignin),
  setBatchLimit = /* @__PURE__ */ positive((v) => {
    const prev = batchLimitVal
    batchLimitVal = v === null ? undefined : v
    return () => {
      batchLimitVal = prev
    }
  }),
  setBatchBytes = /* @__PURE__ */ positive((v) => {
    const prev = batchBytesVal
    batchBytesVal = v === null ? undefined : v
    return () => {
      batchBytesVal = prev
    }
  }),
  setOnOk = /* @__PURE__ */ statusSetter(STATE_OK),
  setOnStreamItem = /* @__PURE__ */ statusSetter(STATE_STREAM_ITEM),
  setOnStreamEnd = /* @__PURE__ */ statusSetter(STATE_STREAM_END),
  setOnErr = /* @__PURE__ */ statusSetter(STATE_ERR),
  setOnCaptcha = /* @__PURE__ */ statusSetter(STATE_CAPTCHA),
  setOnNeedSignin = /* @__PURE__ */ statusSetter(STATE_NEED_SIGNIN),
  setOnNoPermission = /* @__PURE__ */ statusSetter(STATE_NO_PERMISSION),
  setOnRateLimit = /* @__PURE__ */ statusSetter(STATE_RATE_LIMIT),
  setOnTimeout = /* @__PURE__ */ statusSetter(STATE_TIMEOUT),
  setOnMissFunc = /* @__PURE__ */ statusSetter(STATE_MISS_FUNC),
  setOnArgsInvalid = /* @__PURE__ */ statusSetter(STATE_ARGS_INVALID),
  setOnBatchLimit = /* @__PURE__ */ statusSetter(STATE_BATCH_LIMIT),
  setOnInternal = /* @__PURE__ */ statusSetter(STATE_INTERNAL),
  setOnMiddlewareErr = /* @__PURE__ */ statusSetter(STATE_MIDDLEWARE_ERR),
  reqOptions = () => {
    const state = {}
    const api = {
      setBase: (url) => {
        state.base = url
        return api
      },
      setSignal: (signal) => {
        state.signal = signal
        return api
      },
      setHeaders: (headers) => {
        state.headers = headers
        return api
      },
      setExtras: (extra_li) => {
        state.extra_li = extra_li
        return api
      },
      get base() {
        return state.base
      },
      get signal() {
        return state.signal
      },
      get headers() {
        return state.headers
      },
      get extra_li() {
        return state.extra_li
      }
    }
    return api
  }

const statusFail = (state, payload) => {
    const err = statusErr(state, payload)
    if (state === STATE_NEED_SIGNIN && signinFn) runSignin(signinFn)
    try {
      listener[state]?.(payload, err)
    } catch {}
    return err
  },
  urlJoin = (baseStr, uri) => {
    if (
      /^[a-zA-Z][a-zA-Z0-9+.-]*:\/\//.test(uri) ||
      uri.startsWith('//')
    ) {
      return uri
    }
    const clean = uri.replace(/^\/+/, '')
    return baseStr + '/' + clean
  },
  varintRead = (buf, pos, end) => {
    let val = 0,
      shift = 0
    for (;;) {
      if (pos >= end) return null
      const byte = buf[pos]
      ++pos
      if (shift > 0 && byte === 0) {
        throw new Error('non-minimal varint in frame header')
      }
      const low = byte & 127
      if (shift === 63 && low > 1) {
        throw new Error('varint overflow in frame header')
      }
      val += low * 2 ** shift
      if ((byte & 128) === 0) {
        if (val > Number.MAX_SAFE_INTEGER) {
          throw new Error('varint overflow in frame header')
        }
        return [val, pos]
      }
      shift += 7
      if (shift >= 64) {
        throw new Error('varint overflow in frame header')
      }
    }
  }

async function* frames({ ok, status, body }, signal) {
  const aborted = signal?.aborted
  if (aborted || !ok) {
    if (body) body.cancel().catch(() => {})
    throw aborted
      ? abortErr()
      : statusErr(STATE_INTERNAL, new TextEncoder().encode('HTTP ' + status))
  }
  if (!body) throw new Error('response has no body')
  const reader = body.getReader(),
    close = () => {
      reader.cancel().catch(() => {})
      reader.releaseLock()
    }
  signal?.addEventListener('abort', close, { once: true })
  let buf = EMPTY,
    off = 0,
    len = 0
  try {
    for (;;) {
      const { value, done } = await reader.read()
      if (signal?.aborted) throw abortErr()
      if (done) {
        if (off !== len) throw new Error('truncated frame in response stream')
        return
      }
      if (off && len + value.length > buf.length) {
        buf.copyWithin(0, off, len)
        len -= off
        off = 0
      }
      const need = len + value.length
      if (need > buf.length) {
        const next = new Uint8Array(Math.max(1024, buf.length * 2, need))
        next.set(buf.subarray(0, len))
        buf = next
      }
      buf.set(value, len)
      len = need
      while (off < len) {
        const id_pair = varintRead(buf, off, len)
        if (!id_pair) break
        const [id, pos] = id_pair
        if (id > 4294967295) throw new Error('frame call id overflows u32')
        if (pos >= len) break
        const state = buf[pos]
        if (!validState(state)) throw new Error('unknown frame state ' + state)
        const len_pair = varintRead(buf, pos + 1, len)
        if (!len_pair) break
        const [size, start] = len_pair
        if (size > MAX_FRAME_LEN) {
          throw new Error('frame payload exceeds the size limit')
        }
        if (start + size > len) break
        off = start + size
        yield [id, state, buf.slice(start, off)]
        if (signal?.aborted) throw abortErr()
      }
      if (off === len) off = len = 0
    }
  } finally {
    signal?.removeEventListener('abort', close)
    if (!signal?.aborted) close()
  }
}

const extraBuild = (extra_li, retry) => {
    if (!extra_li.length) return retry ? [retry] : EMPTY_LIST
    const seen = new Set()
    for (const [kind, data] of extra_li) {
      if (!Number.isInteger(kind) || kind < 1 || kind > 255 || seen.has(kind)) {
        throw new TypeError('Expected unique RPC extension tags from 1 to 255')
      }
      if (kind === EXTRA_CAPTCHA_ANSWER && !data.length) {
        throw new TypeError('Empty CAPTCHA answer')
      }
      seen.add(kind)
    }
    if (!retry) return extra_li
    const next = extra_li.filter(([kind]) => kind !== retry[0])
    next.push(retry)
    return next
  },
  normHeaders = (headers) => {
    if (!headers) return undefined
    const h = new Headers(headers)
    for (const _ of h) return h
    return undefined
  },
  optRead = (options) => {
    if (!options) {
      return {
        base: baseUrl(),
        signal: undefined,
        headers: undefined,
        extra_li: EMPTY_LIST
      }
    }
    const rawBase = options.base
    return {
      base: rawBase !== undefined ? String(rawBase).replace(/\/+$/, '') : baseUrl(),
      signal: options.signal,
      headers: normHeaders(options.headers),
      extra_li: options.extra_li?.length
        ? options.extra_li.map(([kind, data]) => [kind, data])
        : EMPTY_LIST
    }
  },
  bucketKey = (baseStr, opt) => {
    const h = opt.headers
    return h ? baseStr + '\x00' + JSON.stringify([...h]) : baseStr
  },
  captchaExtra = (answer) => {
    if (!answer.length) {
      throw new TypeError('captcha handler returned an empty answer')
    }
    return [EXTRA_CAPTCHA_ANSWER, answer]
  },
  rpcPut = (send, url, id_li, uri_li, arg_li, opt, signal, retry) =>
    send(url, {
      method: 'PUT',
      credentials: 'include',
      headers: opt.headers ? new Headers(opt.headers) : undefined,
      body: CALL_LI([id_li, uri_li, arg_li, extraBuild(opt.extra_li, retry)]),
      signal
    }),
  decApply = (dec, payload) => (dec ? dec(payload) : undefined)

const ENTRY_BASE = 0,
  ENTRY_URI = 1,
  ENTRY_ARG = 2,
  ENTRY_OK_DEC = 3,
  ENTRY_ERR_DEC = 4,
  ENTRY_OPT = 5,
  ENTRY_RESOLVE = 6,
  ENTRY_REJECT = 7,
  ENTRY_SEND = 8,
  ENTRY_SOLVE = 9,
  ENTRY_BUCKET = 10,
  ENTRY_BATCH = 11,
  ENTRY_ON_ABORT = 12,
  ENTRY_DONE = 13,
  BUCKET_KEY = 0,
  BUCKET_ITEM_LI = 1,
  BUCKET_BYTE = 2,
  BATCH_LEFT = 0,
  BATCH_AC = 1

const settle = (entry, action, value) => {
    if (entry[ENTRY_DONE]) return
    entry[ENTRY_DONE] = true
    const signal = entry[ENTRY_OPT].signal
    if (signal) signal.removeEventListener('abort', entry[ENTRY_ON_ABORT])
    entry[action](value)
  },
  signalAttach = (entry, signal) => {
    const abort = () => {
      const bucket = entry[ENTRY_BUCKET],
        batch = entry[ENTRY_BATCH]
      if (bucket) {
        const items = bucket[BUCKET_ITEM_LI]
        const idx = items.indexOf(entry)
        if (idx >= 0) items.splice(idx, 1)
        bucket[BUCKET_BYTE] -= entry[ENTRY_ARG].length
      }
      settle(entry, ENTRY_REJECT, abortErr())
      if (batch) {
        entry[ENTRY_BATCH] = null
        if (!--batch[BATCH_LEFT]) batch[BATCH_AC].abort()
      }
    }
    entry[ENTRY_ON_ABORT] = abort
    signal.addEventListener('abort', abort, { once: true })
  },
  frameSettle = (entry, state, payload) => {
    try {
      if (state === STATE_OK) {
        settle(entry, ENTRY_RESOLVE, decApply(entry[ENTRY_OK_DEC], payload))
      } else {
        const err =
          state === STATE_ERR && entry[ENTRY_ERR_DEC]
            ? decApply(entry[ENTRY_ERR_DEC], payload)
            : statusFail(state, payload)
        settle(entry, ENTRY_REJECT, err)
      }
    } catch (err) {
      settle(entry, ENTRY_REJECT, err)
    }
  },
  captchaDrive = async (entry, challenge) => {
    const opt = entry[ENTRY_OPT],
      signal = opt.signal,
      url = urlJoin(entry[ENTRY_BASE], entry[ENTRY_URI]),
      submit = async (answer) => {
        if (entry[ENTRY_DONE]) return true
        const resp = await rpcPut(
          entry[ENTRY_SEND],
          url,
          [1],
          [entry[ENTRY_URI]],
          [entry[ENTRY_ARG]],
          opt,
          signal,
          captchaExtra(answer)
        )
        for await (const [id, state, payload] of frames(resp, signal)) {
          if (id === 0) {
            settle(entry, ENTRY_REJECT, statusFail(state, payload))
            return true
          }
          if (id !== 1) continue
          if (state === STATE_CAPTCHA) return payload
          frameSettle(entry, state, payload)
          return true
        }
        throw new Error('response ended before captcha retry settled')
      }
    try {
      await entry[ENTRY_SOLVE](challenge, signal, submit)
      if (!entry[ENTRY_DONE]) settle(entry, ENTRY_REJECT, abortErr())
    } catch (err) {
      settle(entry, ENTRY_REJECT, err)
    }
  },
  batchSend = async (items) => {
    if (!items.length) return
    const [first] = items,
      batch = [items.length, new AbortController()],
      ids = [],
      uris = [],
      args = [],
      signal = batch[BATCH_AC].signal,
      url =
        items.length === 1
          ? urlJoin(first[ENTRY_BASE], first[ENTRY_URI])
          : urlJoin(first[ENTRY_BASE], '')
    for (const entry of items) {
      entry[ENTRY_BUCKET] = null
      entry[ENTRY_BATCH] = batch
      ids.push(ids.length + 1)
      uris.push(entry[ENTRY_URI])
      args.push(entry[ENTRY_ARG])
    }
    try {
      const resp = await rpcPut(
        first[ENTRY_SEND],
        url,
        ids,
        uris,
        args,
        first[ENTRY_OPT],
        signal
      )
      for await (const [id, state, payload] of frames(resp, signal)) {
        if (!id) throw statusFail(state, payload)
        const entry = items[id - 1]
        if (!entry || !entry[ENTRY_BATCH]) continue
        entry[ENTRY_BATCH] = null
        --batch[BATCH_LEFT]
        if (state === STATE_CAPTCHA && entry[ENTRY_SOLVE]) {
          captchaDrive(entry, payload)
        } else {
          frameSettle(entry, state, payload)
        }
        if (!batch[BATCH_LEFT]) return
      }
      throw new Error('response stream ended before every call settled')
    } catch (err) {
      for (const entry of items) {
        if (entry[ENTRY_BATCH]) settle(entry, ENTRY_REJECT, err)
      }
    }
  }

let bucket_li
const flushBuckets = () => {
    const queued = bucket_li
    bucket_li = undefined
    for (const bucket of queued) batchSend(bucket[BUCKET_ITEM_LI])
  },
  sendBucket = (bucket) => {
    bucket_li.splice(bucket_li.indexOf(bucket), 1)
    batchSend(bucket[BUCKET_ITEM_LI])
  },
  enqueue = (entry) => {
    const arg = entry[ENTRY_ARG],
      maxBytes = batchBytesVal ?? DEFAULT_BATCH_BYTE,
      maxLen = batchLimitVal ?? DEFAULT_BATCH_LEN
    if (arg.length >= maxBytes || entry[ENTRY_OPT].extra_li.length) {
      batchSend([entry])
      return
    }
    const key = bucketKey(entry[ENTRY_BASE], entry[ENTRY_OPT])
    if (!bucket_li) {
      bucket_li = []
      queueMicrotask(flushBuckets)
    }
    let bucket = bucket_li.find((item) => {
      if (item[BUCKET_KEY] !== key) return false
      const first = item[BUCKET_ITEM_LI][0]
      return (
        !first ||
        (first[ENTRY_SEND] === entry[ENTRY_SEND] &&
          first[ENTRY_SOLVE] === entry[ENTRY_SOLVE])
      )
    })
    if (
      bucket &&
      bucket[BUCKET_ITEM_LI].length &&
      bucket[BUCKET_BYTE] + arg.length > maxBytes
    ) {
      sendBucket(bucket)
      bucket = undefined
    }
    if (!bucket) {
      bucket = [key, [], 0]
      bucket_li.push(bucket)
    }
    entry[ENTRY_BUCKET] = bucket
    const item_li = bucket[BUCKET_ITEM_LI]
    item_li.push(entry)
    bucket[BUCKET_BYTE] += arg.length
    if (item_li.length >= maxLen || bucket[BUCKET_BYTE] >= maxBytes) {
      sendBucket(bucket)
    }
  },
  call = (pre, uri, arg_bin, ok_dec, err_dec, options) =>
    new Promise((resolve, reject) => {
      const opt = optRead(options),
        signal = opt.signal
      if (signal?.aborted) throw abortErr()
      const entry = [
        opt.base,
        uri,
        arg_bin || EMPTY,
        ok_dec,
        err_dec,
        opt,
        resolve,
        reject,
        transport(),
        solveFn,
        null,
        null,
        null,
        false
      ]
      if (signal) signalAttach(entry, signal)
      if (!pre) enqueue(entry)
      else if (entry[ENTRY_SOLVE]) captchaDrive(entry, EMPTY)
      else batchSend([entry])
    })

export const req = /* @__PURE__ */ call.bind(null, false),
  reqCap = /* @__PURE__ */ call.bind(null, true)

const solveUntilAbort = async (solve, challenge, signal, submit) => {
  let reject
  const promise = new Promise((_, r) => {
      reject = r
    }),
    abort = () => reject(abortErr())
  signal.addEventListener('abort', abort, { once: true })
  try {
    await Promise.race([promise, solve(challenge, signal, submit)])
  } finally {
    signal.removeEventListener('abort', abort)
  }
}

async function* streamRun(pre, uri, arg_bin, item_dec, err_dec, options) {
  const opt = optRead(options),
    ac = new AbortController(),
    signal = opt.signal
      ? AbortSignal.any([opt.signal, ac.signal])
      : ac.signal,
    send = transport(),
    solve = solveFn,
    url = urlJoin(opt.base, uri),
    arg = arg_bin || EMPTY
  let iter, frame
  const read = async () => {
      for (;;) {
        const { value, done } = await iter.next()
        if (signal.aborted) throw abortErr()
        if (done) throw new Error('stream ended without StreamEnd')
        const [id] = value
        if (id === 0 || id === 1) return value
      }
    },
    open = async (retry) => {
      if (signal.aborted) throw abortErr()
      const resp = await rpcPut(send, url, [1], [uri], [arg], opt, signal, retry)
      iter = frames(resp, signal)
      const next = await read(),
        [id, state, payload] = next
      if (id === 1 && state === STATE_CAPTCHA && solve) {
        await iter.return()
        return payload
      }
      frame = next
      return true
    },
    submit = (answer) => open(captchaExtra(answer))
  try {
    const challenge = pre && solve ? EMPTY : await open()
    if (challenge !== true) {
      if (signal.aborted) throw abortErr()
      await solveUntilAbort(solve, challenge, signal, submit)
      if (!frame || signal.aborted) throw abortErr()
    }
    for (; ; frame = await read()) {
      const [id, state, payload] = frame
      if (id === 0) throw statusFail(state, payload)
      if (state === STATE_STREAM_END) return
      if (state === STATE_ERR) {
        throw err_dec ? decApply(err_dec, payload) : statusFail(state, payload)
      }
      if (state !== STATE_STREAM_ITEM) throw statusFail(state, payload)
      yield decApply(item_dec, payload)
    }
  } catch (err) {
    if (signal.aborted) throw abortErr()
    throw err
  } finally {
    ac.abort()
    if (iter) await iter.return()
  }
}

export const stream = /* @__PURE__ */ streamRun.bind(null, false),
  streamCap = /* @__PURE__ */ streamRun.bind(null, true)
