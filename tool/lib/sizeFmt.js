import { brotliCompressSync, constants as zlib, gzipSync } from 'node:zlib'

export const STAT_RAW = 0,
  STAT_GZIP = 1,
  STAT_BR = 2,
  brSize = (byte_li) =>
    brotliCompressSync(byte_li, {
      params: { [zlib.BROTLI_PARAM_QUALITY]: zlib.BROTLI_MAX_QUALITY }
    }).byteLength,
  sizeStat = (byte_li) => [
    byte_li.byteLength,
    gzipSync(byte_li, { level: 9 }).byteLength,
    brSize(byte_li)
  ]

const UNITS = ['B', 'KB', 'MB', 'GB'],
  sizeFmt = (bytes) => {
    if (bytes < 1024) return bytes + ' B'
    let val = bytes,
      idx = 0
    while (val >= 1024 && idx < UNITS.length - 1) {
      val /= 1024
      ++idx
    }
    return val.toFixed(2) + ' ' + UNITS[idx] + ' (' + bytes + ' B)'
  }

export default sizeFmt
