export const INSPECT_SIZE = 0,
  INSPECT_JS_STRING = 1

const ALLOWED_JS_STRING_IMPORTS = new Set([
    'cast',
    'charCodeAt',
    'codePointAt',
    'compare',
    'concat',
    'equals',
    'fromCharCode',
    'fromCharCodeArray',
    'fromCodePoint',
    'intoCharCodeArray',
    'length',
    'substring',
    'test'
  ]),
  UTF8_DEC = new TextDecoder(),
  readUleb = (bytes, state) => {
    let val = 0,
      shift = 0
    while (state[0] < bytes.byteLength) {
      const b = bytes[state[0]++]
      val += (b & 0x7f) * 2 ** shift
      if ((b & 0x80) === 0) return val
      shift += 7
    }
    throw new Error('truncated wasm uleb128')
  },
  skipSleb = (bytes, state) => {
    while (state[0] < bytes.byteLength) {
      const b = bytes[state[0]++]
      if ((b & 0x80) === 0) return
    }
    throw new Error('truncated wasm sleb128')
  },
  readName = (bytes, state) => {
    const len = readUleb(bytes, state),
      start = state[0]
    state[0] = start + len
    return UTF8_DEC.decode(bytes.subarray(start, state[0]))
  },
  skipValType = (bytes, state) => {
    const t = bytes[state[0]++]
    if (t === 0x63 || t === 0x64) {
      skipSleb(bytes, state)
    }
  },
  skipLimits = (bytes, state) => {
    const flags = bytes[state[0]++]
    readUleb(bytes, state)
    if ((flags & 1) !== 0) readUleb(bytes, state)
    if ((flags & 8) !== 0) readUleb(bytes, state)
  },
  parseImports = (bytes) => {
    if (
      bytes.byteLength < 8 ||
      bytes[0] !== 0x00 ||
      bytes[1] !== 0x61 ||
      bytes[2] !== 0x73 ||
      bytes[3] !== 0x6d ||
      bytes[4] !== 0x01 ||
      bytes[5] !== 0x00 ||
      bytes[6] !== 0x00 ||
      bytes[7] !== 0x00
    ) {
      throw new Error('invalid wasm header')
    }
    const state = [8],
      out_li = []
    while (state[0] < bytes.byteLength) {
      const sec_id = bytes[state[0]++],
        sec_len = readUleb(bytes, state),
        sec_end = state[0] + sec_len
      if (sec_id === 2) {
        const count = readUleb(bytes, state)
        for (let i = 0; i < count; ++i) {
          const mod = readName(bytes, state),
            name = readName(bytes, state),
            kind = bytes[state[0]++]
          out_li.push([mod, name, kind])
          if (kind === 0) {
            readUleb(bytes, state)
          } else if (kind === 1) {
            skipValType(bytes, state)
            skipLimits(bytes, state)
          } else if (kind === 2) {
            skipLimits(bytes, state)
          } else if (kind === 3) {
            skipValType(bytes, state)
            state[0] += 1
          } else if (kind === 4) {
            state[0] += 1
            readUleb(bytes, state)
          } else {
            throw new Error('unknown wasm import kind: ' + kind)
          }
        }
        return out_li
      }
      state[0] = sec_end
    }
    return out_li
  }

export const wasmInspect = async (abs_wasm_path) => {
    const bytes = await Bun.file(abs_wasm_path).bytes(),
      import_li = parseImports(bytes),
      js_string_li = []
    let const_cnt = 0
    for (const [mod, name] of import_li) {
      if (mod === 'wasm:js-string') {
        js_string_li.push(name)
      } else if (mod === 'wasm:js/string-constants') {
        ++const_cnt
      }
    }
    return [bytes.byteLength, js_string_li, const_cnt]
  },
  wasmAssertClean = async (abs_wasm_path, max_bytes = 0) => {
    const info = await wasmInspect(abs_wasm_path),
      size = info[INSPECT_SIZE],
      js_string_li = info[INSPECT_JS_STRING]
    if (max_bytes > 0 && size > max_bytes) {
      throw new Error(
        'wasm size ' +
          size +
          ' exceeds budget ' +
          max_bytes +
          ': ' +
          abs_wasm_path
      )
    }
    for (const name of js_string_li) {
      if (!ALLOWED_JS_STRING_IMPORTS.has(name)) {
        throw new Error('unexpected wasm:js-string import: ' + name)
      }
    }
    return info
  }
