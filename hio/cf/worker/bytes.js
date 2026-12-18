// Latin-1 binary string <-> Uint8Array helpers and js-string compile options.

const CHUNK_STEP = 16384

export const WASM_COMPILE_OPTS = {
    builtins: ['js-string'],
    importedStringConstants: 'wasm:js/string-constants'
  },
  bytesToChars = (byte_li) => {
    const len = byte_li.byteLength
    if (len === 0) return ''
    if (len <= CHUNK_STEP) return String.fromCharCode.apply(null, byte_li)
    const chunk_li = []
    for (let i = 0; i < len; i += CHUNK_STEP) {
      chunk_li.push(
        String.fromCharCode.apply(
          null,
          byte_li.subarray(i, Math.min(i + CHUNK_STEP, len))
        )
      )
    }
    return chunk_li.join('')
  },
  charsToBytes = (str) => {
    const len = str.length,
      out = new Uint8Array(len)
    for (let i = 0; i < len; ++i) {
      out[i] = str.charCodeAt(i)
    }
    return out
  }
