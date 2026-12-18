// Minimal ESM loader and puzzle API for MoonBit wasm-gc captcha_verify.
import {
  WASM_COMPILE_OPTS,
  bytesToChars,
  charsToBytes
} from '../../hio/cf/worker/bytes.js'

const DEFAULT_SIDE = 318,
  DEFAULT_QUALITY = 35,
  DEFAULT_TTL_MS = 600_000,
  KIND_ICON = 1,
  SEED_LEN = 16,
  SALT_LEN = 32,
  inRange = (val, max) => Number.isInteger(val) && val >= 0 && val < max,
  load = async (url) => {
    try {
      const { instance } = await WebAssembly.instantiateStreaming(
        fetch(url),
        {},
        WASM_COMPILE_OPTS
      )
      wasm = instance.exports
      return wasm
    } catch (err) {
      init_promise = void 0
      throw err
    }
  }

let wasm, init_promise

export const CLICK_COUNT = 3,
  initSync = (byte_li) => {
    if (wasm) return wasm
    const mod = new WebAssembly.Module(byte_li, WASM_COMPILE_OPTS)
    wasm = new WebAssembly.Instance(mod, {}).exports
    return wasm
  },
  puzzleNew = (
    width = DEFAULT_SIDE,
    height = DEFAULT_SIDE,
    quality = DEFAULT_QUALITY
  ) => {
    const seed = new Uint8Array(SEED_LEN),
      salt = new Uint8Array(SALT_LEN)
    crypto.getRandomValues(seed)
    crypto.getRandomValues(salt)
    const id = wasm.puzzle_new(
      width,
      height,
      quality,
      bytesToChars(salt),
      bytesToChars(seed)
    )
    if (id <= 0) throw new Error('invalid captcha config')
    const tip_li = Array.from({ length: CLICK_COUNT }, (_, i) =>
        wasm.puzzle_hint(id, i)
      ),
      webp = charsToBytes(wasm.puzzle_take_webp(id))
    let used = false
    const verify = (xy_li) => {
        if (used) return false
        used = true
        if (xy_li.length !== CLICK_COUNT * 2) return false
        for (let i = 0; i < CLICK_COUNT * 2; i += 2) {
          if (!inRange(xy_li[i], width) || !inRange(xy_li[i + 1], height)) {
            return false
          }
        }
        return wasm.puzzle_verify(id, ...xy_li) !== 0
      },
      free = () => {
        used = true
        wasm.puzzle_free(id)
      }
    return [
      seed,
      KIND_ICON,
      DEFAULT_TTL_MS,
      width,
      height,
      tip_li,
      webp,
      verify,
      free
    ]
  }

export default (url = new URL('captcha_verify_bg.wasm', import.meta.url)) => {
  if (wasm) return wasm
  if (!init_promise) init_promise = load(url)
  return init_promise
}
