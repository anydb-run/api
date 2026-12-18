import { inflateRawSync } from 'node:zlib'

const EOCD_SIG = 0x06054b50,
  CD_SIG = 0x02014b50,
  LFH_SIG = 0x04034b50,
  TEXT_DECODER = new TextDecoder(),
  eocdFind = (view, len) => {
    const min_off = Math.max(0, len - 65_557)
    for (let i = len - 22; i >= min_off; --i) {
      if (view.getUint32(i, true) === EOCD_SIG) return i
    }
    throw new Error('ZIP End of Central Directory not found')
  },
  zipRead = (buf) => {
    const bytes = buf instanceof Uint8Array ? buf : new Uint8Array(buf),
      view = new DataView(bytes.buffer, bytes.byteOffset, bytes.byteLength),
      eocd = eocdFind(view, bytes.byteLength),
      entry_count = view.getUint16(eocd + 10, true),
      cd_offset = view.getUint32(eocd + 16, true),
      file_map = new Map()

    let ptr = cd_offset
    for (let idx = 0; idx < entry_count; ++idx) {
      if (view.getUint32(ptr, true) !== CD_SIG) {
        throw new Error('Invalid ZIP Central Directory header')
      }
      const method = view.getUint16(ptr + 10, true),
        comp_size = view.getUint32(ptr + 20, true),
        name_len = view.getUint16(ptr + 28, true),
        extra_len = view.getUint16(ptr + 30, true),
        comment_len = view.getUint16(ptr + 32, true),
        lfh_offset = view.getUint32(ptr + 42, true),
        raw_name = TEXT_DECODER.decode(
          bytes.subarray(ptr + 46, ptr + 46 + name_len)
        ),
        clean_name = raw_name.replace(/^\.\//, '')

      ptr += 46 + name_len + extra_len + comment_len

      if (!clean_name || clean_name.endsWith('/')) continue
      if (view.getUint32(lfh_offset, true) !== LFH_SIG) {
        throw new Error('Invalid ZIP Local File Header for ' + clean_name)
      }

      const lfh_name_len = view.getUint16(lfh_offset + 26, true),
        lfh_extra_len = view.getUint16(lfh_offset + 28, true),
        data_start = lfh_offset + 30 + lfh_name_len + lfh_extra_len,
        compressed = bytes.subarray(data_start, data_start + comp_size)

      let data
      if (method === 0) {
        data = compressed
      } else if (method === 8) {
        data = new Uint8Array(inflateRawSync(compressed))
      } else {
        throw new Error(
          `Unsupported ZIP compression method ${method} for ${clean_name}`
        )
      }
      file_map.set(clean_name, data)
    }

    return file_map
  }

export default zipRead
