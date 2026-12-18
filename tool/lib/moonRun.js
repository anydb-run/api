import read from '@1-/read'
import { existsSync, readdirSync } from 'node:fs'
import { join, relative, resolve } from 'node:path'
import yargs from 'yargs'
import { hideBin } from 'yargs/helpers'

const SKIP_DIR = new Set([
    '_build',
    '_tmpl',
    '.mooncakes',
    '.git',
    '.agents',
    'doc',
    'node_modules'
  ]),
  TARGET_LI = ['native', 'wasm-gc'],
  SUPPORTED_RE = /supported_targets\s*=\s*"([^"]+)"/,
  EXEC_RE = /pkgtype\s*\(\s*kind\s*:\s*"executable"\s*\)|"is-main"\s*:\s*true/,
  scanDir = (dir, out_li) => {
    if (
      dir !== ROOT &&
      (existsSync(join(dir, 'moon.mod')) ||
        existsSync(join(dir, 'moon.mod.json')))
    ) {
      return
    }
    if (existsSync(join(dir, 'moon.pkg'))) {
      const rel = relative(ROOT, dir).replaceAll('\\', '/')
      out_li.push(rel || '.')
    }
    for (const entry of readdirSync(dir, { withFileTypes: true })) {
      if (!entry.isDirectory() || entry.isSymbolicLink()) continue
      if (SKIP_DIR.has(entry.name) || entry.name.startsWith('.')) continue
      scanDir(join(dir, entry.name), out_li)
    }
  },
  pkgAll = () => {
    const out_li = []
    scanDir(ROOT, out_li)
    return out_li.sort()
  }

export const ROOT = resolve(import.meta.dirname, '../..'),
  STRICT_WARNS =
    '+prefer_readonly_array+prefer_fixed_array+unnecessary_annotation+unnecessary_view_op+ambiguous_range_direction+missing_doc+unsafe_operation',
  META_TARGETS = 0,
  META_EXEC = 1,
  pkgRel = (raw) => {
    const abs = resolve(ROOT, raw),
      rel = relative(ROOT, abs).replaceAll('\\', '/')
    if (rel === '..' || rel.startsWith('../')) {
      throw new Error('target outside workspace: ' + raw)
    }
    return rel || '.'
  },
  pkgMeta = async (rel_path) => {
    const pkg_file =
      rel_path === '.'
        ? join(ROOT, 'moon.pkg')
        : join(ROOT, rel_path, 'moon.pkg')
    if (!existsSync(pkg_file)) {
      throw new Error('moon.pkg not found: ' + rel_path)
    }
    const text = await read(pkg_file),
      m = text.match(SUPPORTED_RE),
      allowed_li = m
        ? m[1]
            .split('+')
            .map((s) => s.trim())
            .filter((s) => TARGET_LI.includes(s))
        : TARGET_LI
    return [allowed_li, EXEC_RE.test(text)]
  },
  targetGroups = async (pkg_li) => {
    const src_li = pkg_li.length > 0 ? pkg_li : pkgAll(),
      meta_li = await Promise.all(src_li.map((p) => pkgMeta(p))),
      native_li = [],
      wasm_gc_li = []
    for (let i = 0; i < src_li.length; ++i) {
      const target_li = meta_li[i][META_TARGETS]
      if (target_li.includes('native')) native_li.push(src_li[i])
      if (target_li.includes('wasm-gc')) wasm_gc_li.push(src_li[i])
    }
    return [native_li, wasm_gc_li]
  },
  targetsRun = (group_li, run_fn) => {
    for (const [idx, target] of TARGET_LI.entries()) {
      if (group_li[idx].length > 0) {
        run_fn(target, group_li[idx])
      }
    }
  },
  cmdRun = (cmd_li) => {
    console.log('> ' + cmd_li.join(' '))
    const res = Bun.spawnSync(cmd_li, {
      cwd: ROOT,
      stdin: 'inherit',
      stdout: 'inherit',
      stderr: 'inherit'
    })
    if (res.exitCode !== 0) {
      process.exit(res.exitCode || 1)
    }
  },
  pkgArgLi = (usage) => {
    const argv = yargs(hideBin(process.argv))
      .usage(usage)
      .strictOptions()
      .help()
      .parseSync()
    return argv._.map((item) => pkgRel(String(item)))
  }
