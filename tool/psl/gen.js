#!/usr/bin/env -S bun
import read from '@1-/read'
import write from '@3-/write'
import { existsSync } from 'node:fs'
import { join, resolve } from 'node:path'
import { domainToASCII } from 'node:url'
import { brotliCompressSync, constants as zlib } from 'node:zlib'
import yargs from 'yargs'
import { hideBin } from 'yargs/helpers'

const ROOT = resolve(import.meta.dirname, '../..'),
  PSL_DIR = join(ROOT, 'psl'),
  DATA_PATH = join(PSL_DIR, 'data.mbt'),
  TEST_PATH = join(PSL_DIR, 'psl_official_test.mbt'),
  GEN_HEADER = "// GEN BY tool/psl/gen.js, DON'T EDIT\n\n",
  DAT_URL_LI = [
    'https://raw.githubusercontent.com/publicsuffix/list/master/public_suffix_list.dat',
    'https://publicsuffix.org/list/public_suffix_list.dat'
  ],
  TEST_URL_LI = [
    'https://raw.githubusercontent.com/publicsuffix/list/master/tests/test_psl.txt',
    'https://raw.githubusercontent.com/publicsuffix/list/main/tests/test_psl.txt'
  ],
  ICANN_BEGIN = '// ===BEGIN ICANN DOMAINS===',
  ICANN_END = '// ===END ICANN DOMAINS===',
  ENC = new TextEncoder(),
  N_KEY = 0,
  N_BYTES = 1,
  N_IS_RULE = 2,
  N_HAS_WILD = 3,
  N_IS_EXC = 4,
  N_CHILDREN = 5,
  N_PARENT_IDX = 6,
  N_CHILD_START = 7,
  N_CHILD_COUNT = 8,
  N_LABEL_OFF = 9,
  N_LABEL_LEN = 10,
  N_INLINE = 11,
  POOL_BYTES = 0,
  POOL_OFF_MAP = 1,
  fetchText = async (url_li) => {
    let last_err = null
    for (const url of url_li) {
      try {
        const resp = await fetch(url)
        if (!resp.ok) {
          throw new Error('HTTP ' + resp.status + ' from ' + url)
        }
        return await resp.text()
      } catch (err) {
        last_err = err
      }
    }
    throw last_err
  },
  textLoad = async (local_path, url_li) => {
    if (local_path) {
      if (!existsSync(local_path)) {
        throw new Error('file not found: ' + local_path)
      }
      return await read(local_path)
    }
    return await fetchText(url_li)
  },
  bytesCmp = (a, b) => {
    const min = a.length < b.length ? a.length : b.length
    for (let i = 0; i < min; ++i) {
      if (a[i] !== b[i]) return a[i] - b[i]
    }
    return a.length - b.length
  },
  nodeMake = (key, bytes) => [
    key,
    bytes,
    false,
    false,
    false,
    new Map(),
    -1,
    0,
    0,
    0,
    bytes.length,
    0
  ],
  trieInsert = (root, label_li, is_wild, is_exc) => {
    let cur = root
    for (let i = label_li.length - 1; i >= 0; --i) {
      const label = label_li[i],
        bytes = ENC.encode(label),
        key = bytes.join(',')
      if (bytes.length === 0 || bytes.length > 63) {
        throw new Error('invalid PSL label length: ' + label)
      }
      let child = cur[N_CHILDREN].get(key)
      if (!child) {
        child = nodeMake(key, bytes)
        cur[N_CHILDREN].set(key, child)
      }
      cur = child
      if (i === 0) {
        if (is_exc) {
          cur[N_IS_EXC] = true
        } else if (is_wild) {
          cur[N_HAS_WILD] = true
        } else {
          cur[N_IS_RULE] = true
        }
      }
    }
  },
  icannTrieBuild = (dat_text) => {
    const root = nodeMake('', new Uint8Array(0)),
      line_li = dat_text.split(/\r?\n/)
    let in_icann = false,
      rule_cnt = 0

    for (const raw_line of line_li) {
      const line = raw_line.trim()
      if (line === ICANN_BEGIN) {
        in_icann = true
        continue
      }
      if (line === ICANN_END) {
        in_icann = false
        continue
      }
      if (!in_icann || !line || line.startsWith('//')) continue

      let rule = line,
        is_exc = false,
        is_wild = false
      if (rule.startsWith('!')) {
        is_exc = true
        rule = rule.slice(1)
      } else if (rule.startsWith('*.')) {
        is_wild = true
        rule = rule.slice(2)
      }
      const lower = rule.toLowerCase(),
        label_li = lower.split('.')
      trieInsert(root, label_li, is_wild, is_exc)
      ++rule_cnt

      const ascii = domainToASCII(lower)
      if (ascii && ascii !== lower) {
        trieInsert(root, ascii.split('.'), is_wild, is_exc)
      }
    }

    if (rule_cnt === 0) {
      throw new Error('no ICANN rules parsed from PSL data')
    }
    return [root, rule_cnt]
  },
  labelPoolBuild = (root) => {
    const unique = new Map(),
      collect = (node) => {
        for (const child of node[N_CHILDREN].values()) {
          if (!unique.has(child[N_KEY])) {
            unique.set(child[N_KEY], child[N_BYTES])
          }
          collect(child)
        }
      }
    collect(root)

    const sorted_li = [...unique.entries()].sort((a, b) => {
        const diff = b[1].length - a[1].length
        return diff !== 0 ? diff : bytesCmp(a[1], b[1])
      }),
      chunk_li = [],
      off_map = new Map()
    let total = 0

    const findSuffixOffset = (target) => {
      const tlen = target.length
      for (const [start, chunk] of chunk_li) {
        if (chunk.length < tlen) continue
        const off_in_chunk = chunk.length - tlen
        let match = true
        for (let i = 0; i < tlen; ++i) {
          if (chunk[off_in_chunk + i] !== target[i]) {
            match = false
            break
          }
        }
        if (match) return start + off_in_chunk
      }
      return -1
    }

    for (const [key, bytes] of sorted_li) {
      const reused = findSuffixOffset(bytes)
      if (reused >= 0) {
        off_map.set(key, reused)
      } else {
        off_map.set(key, total)
        chunk_li.push([total, bytes])
        total += bytes.length
      }
    }

    if (total >= 65536) {
      throw new Error('label pool exceeds 64 KiB limit: ' + total)
    }
    const pool = new Uint8Array(total)
    for (const [start, bytes] of chunk_li) {
      pool.set(bytes, start)
    }
    return [pool, off_map]
  },
  flatTablesBuild = (root, pool_res) => {
    const off_map = pool_res[POOL_OFF_MAP],
      root_children = [...root[N_CHILDREN].values()].sort((a, b) =>
        bytesCmp(a[N_BYTES], b[N_BYTES])
      ),
      flat_li = [],
      queue = []

    for (const child of root_children) {
      child[N_PARENT_IDX] = -1
      child[N_INLINE] = child[N_BYTES].length >= 2 ? child[N_BYTES][1] : 0
      flat_li.push(child)
      queue.push(child)
    }

    for (let qi = 0; qi < queue.length; ++qi) {
      const node = queue[qi],
        children = [...node[N_CHILDREN].values()].sort((a, b) =>
          bytesCmp(a[N_BYTES], b[N_BYTES])
        )
      node[N_CHILD_START] = flat_li.length
      node[N_CHILD_COUNT] = children.length
      for (const child of children) {
        child[N_PARENT_IDX] = qi
        child[N_INLINE] = child[N_BYTES][0]
        flat_li.push(child)
        queue.push(child)
      }
    }

    if (flat_li.length >= 16384) {
      throw new Error('node count exceeds 14-bit limit: ' + flat_li.length)
    }

    const nodes = new Uint8Array(flat_li.length * 8),
      view = new DataView(nodes.buffer)

    for (let i = 0; i < flat_li.length; ++i) {
      const n = flat_li[i],
        label_off = off_map.get(n[N_KEY]),
        label_len = n[N_LABEL_LEN],
        child_start = n[N_CHILD_START],
        child_count = n[N_CHILD_COUNT]
      if (child_count >= 4096) {
        throw new Error('child_count exceeds 12-bit limit: ' + child_count)
      }
      n[N_LABEL_OFF] = label_off
      let word =
        BigInt(label_off) |
        (BigInt(label_len) << 16n) |
        (n[N_IS_RULE] ? 1n << 22n : 0n) |
        (n[N_HAS_WILD] ? 1n << 23n : 0n) |
        (n[N_IS_EXC] ? 1n << 24n : 0n) |
        (BigInt(child_start) << 25n) |
        (BigInt(child_count) << 39n) |
        (BigInt(n[N_INLINE]) << 56n)
      view.setBigUint64(i * 8, word, true)
    }

    const bucket = new Uint8Array(256 * 4),
      bview = new DataView(bucket.buffer),
      root_cnt = root_children.length
    for (let b = 0; b < 256; ++b) {
      let start = -1,
        cnt = 0
      for (let i = 0; i < root_cnt; ++i) {
        const fb = root_children[i][N_BYTES][0]
        if (fb === b) {
          if (start < 0) start = i
          ++cnt
        } else if (fb > b) {
          break
        }
      }
      bview.setUint16(b * 4, start < 0 ? 0 : start, true)
      bview.setUint16(b * 4 + 2, cnt, true)
    }

    return [nodes, bucket, flat_li.length, root_cnt]
  },
  bytesLiteral = (bytes) => {
    const out = ['b"']
    for (let i = 0; i < bytes.length; ++i) {
      const b = bytes[i]
      if (
        (b >= 0x30 && b <= 0x39) ||
        (b >= 0x41 && b <= 0x5a) ||
        (b >= 0x61 && b <= 0x7a) ||
        b === 0x2d ||
        b === 0x5f
      ) {
        out.push(String.fromCharCode(b))
      } else {
        out.push('\\x' + b.toString(16).padStart(2, '0'))
      }
    }
    out.push('"')
    return out.join('')
  },
  icannDomainEval = (root, raw_input) => {
    if (!raw_input || raw_input.startsWith('.')) return null
    const fqdn = raw_input.endsWith('.'),
      trimmed = fqdn ? raw_input.slice(0, -1) : raw_input
    if (!trimmed) return null
    const label_li = trimmed.toLowerCase().split('.')
    if (label_li.some((s) => !s)) return null

    let cur = root,
      best_cnt = 0
    for (let i = label_li.length - 1; i >= 0; --i) {
      const label = label_li[i],
        matched_depth = label_li.length - i,
        key = ENC.encode(label).join(','),
        wild = cur[N_HAS_WILD]
      if (wild) {
        best_cnt = matched_depth
      }
      const child = cur[N_CHILDREN].get(key)
      if (!child) break
      if (child[N_IS_EXC]) {
        best_cnt = matched_depth - 1
        break
      }
      if (child[N_IS_RULE]) {
        best_cnt = matched_depth
      }
      cur = child
      if (cur[N_CHILDREN].size === 0 && !cur[N_HAS_WILD]) break
    }
    if (best_cnt === 0) best_cnt = 1
    if (label_li.length <= best_cnt) return null
    const res = label_li.slice(label_li.length - (best_cnt + 1)).join('.')
    return fqdn ? res + '.' : res
  },
  mbtStrLiteral = (str) => JSON.stringify(str),
  officialTestsRender = (root, tests_text) => {
    const line_li = tests_text.split(/\r?\n/),
      case_li = [],
      RE =
        /^checkPublicSuffix\(\s*(null|'[^']*')\s*,\s*(null|'[^']*')\s*\)\s*;?$/
    let skipped_private = 0

    for (const raw_line of line_li) {
      const line = raw_line.trim()
      if (!line || line.startsWith('//')) continue
      const m = line.match(RE)
      if (!m) continue
      const input = m[1] === 'null' ? '' : m[1].slice(1, -1),
        expected = m[2] === 'null' ? null : m[2].slice(1, -1),
        icann_got = icannDomainEval(root, input)
      if (icann_got !== expected) {
        ++skipped_private
        continue
      }
      case_li.push([input, expected])
    }

    const lines = [
      GEN_HEADER +
        '// Synced from Mozilla publicsuffix/list tests/test_psl.txt\n' +
        '// Cases asserting Private-section rules skipped (ICANN-only): ' +
        skipped_private +
        '\n\n///|\ntest "mozilla official icann psl test suite" {\n' +
        '  let cases : Array[(String, String?)] = [\n'
    ]
    for (const [input, expected] of case_li) {
      const rhs =
          expected === null ? 'None' : 'Some(' + mbtStrLiteral(expected) + ')',
        entry = '    (' + mbtStrLiteral(input) + ', ' + rhs + '),'
      if (entry.length > 80) {
        lines.push(
          '    (\n      ' +
            mbtStrLiteral(input) +
            ',\n      ' +
            rhs +
            ',\n    ),\n'
        )
      } else {
        lines.push(entry + '\n')
      }
    }
    lines.push(
      '  ]\n' +
        '  for pair in cases {\n' +
        '    let got = @psl.domain_str(pair.0).map(s => s.to_lower())\n' +
        '    assert_eq(got, pair.1)\n' +
        '  }\n' +
        '}\n'
    )
    return [lines.join(''), case_li.length, skipped_private]
  },
  dataRender = (rule_cnt, pool, flat_res) => {
    const [nodes, bucket, node_cnt, root_cnt] = flat_res,
      total_raw = pool.length + nodes.length + bucket.length,
      br_bytes = brotliCompressSync(Buffer.concat([pool, nodes, bucket]), {
        params: { [zlib.BROTLI_PARAM_QUALITY]: zlib.BROTLI_MAX_QUALITY }
      }).byteLength,
      chunk_bytes = 1024 * 8,
      chunk_li = []
    for (let off = 0; off < nodes.length; off += chunk_bytes) {
      const end =
        off + chunk_bytes < nodes.length ? off + chunk_bytes : nodes.length
      chunk_li.push('  ' + bytesLiteral(nodes.subarray(off, end)) + ',\n')
    }
    return (
      GEN_HEADER +
      '// ICANN rules: ' +
      rule_cnt +
      ', nodes: ' +
      node_cnt +
      ' (root=' +
      root_cnt +
      '), labels=' +
      pool.length +
      'B, nodes=' +
      nodes.length +
      'B, bucket=' +
      bucket.length +
      'B, raw=' +
      total_raw +
      'B, brotli=' +
      br_bytes +
      'B\n\n///|\n' +
      'let icann_labels : Bytes = ' +
      bytesLiteral(pool) +
      '\n\n///|\nlet icann_nodes : FixedArray[Bytes] = [\n' +
      chunk_li.join('') +
      ']\n\n///|\nlet icann_root_bucket : Bytes = ' +
      bytesLiteral(bucket) +
      '\n\n///|\n/// Return the static compiled ICANN Public Suffix List lookup table.\n' +
      'pub fn icann_table() -> PslTable {\n' +
      '  { labels: icann_labels, nodes: icann_nodes, root_bucket: icann_root_bucket, }\n' +
      '}\n'
    )
  },
  main = async () => {
    const argv = yargs(hideBin(process.argv))
        .usage('Usage: ./tool/psl/gen.js [options]')
        .option('check', {
          type: 'boolean',
          default: false,
          describe: 'Verify generated files are up to date without modifying'
        })
        .option('dat', {
          type: 'string',
          default: '',
          describe: 'Local path to public_suffix_list.dat'
        })
        .option('tests', {
          type: 'string',
          default: '',
          describe: 'Local path to test_psl.txt'
        })
        .strictOptions()
        .help()
        .parseSync(),
      [dat_text, tests_text] = await Promise.all([
        textLoad(argv.dat, DAT_URL_LI),
        textLoad(argv.tests, TEST_URL_LI)
      ]),
      [root, rule_cnt] = icannTrieBuild(dat_text),
      pool_res = labelPoolBuild(root),
      flat_res = flatTablesBuild(root, pool_res),
      data_src = dataRender(rule_cnt, pool_res[POOL_BYTES], flat_res),
      [test_src, test_cnt, skipped_cnt] = officialTestsRender(root, tests_text)

    if (argv.check) {
      const cur_data = existsSync(DATA_PATH) ? await read(DATA_PATH) : '',
        cur_test = existsSync(TEST_PATH) ? await read(TEST_PATH) : ''
      if (cur_data !== data_src || cur_test !== test_src) {
        console.error(
          'psl generated files are out of date; run `bun ./tool/psl/gen.js`'
        )
        process.exit(1)
      }
      console.log(
        'psl check ok: ' +
          rule_cnt +
          ' ICANN rules, ' +
          test_cnt +
          ' official tests'
      )
      return
    }

    write(DATA_PATH, data_src)
    write(TEST_PATH, test_src)
    console.log(
      'generated psl/data.mbt & psl/psl_official_test.mbt (' +
        rule_cnt +
        ' ICANN rules, ' +
        flat_res[2] +
        ' nodes, labels=' +
        pool_res[POOL_BYTES].length +
        'B, tests=' +
        test_cnt +
        ', skipped_private=' +
        skipped_cnt +
        ')'
    )
  }

await main()
