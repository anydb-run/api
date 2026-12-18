import { existsSync, readdirSync, realpathSync } from 'node:fs'
import { join, relative, resolve } from 'node:path'
import errExit from './errExit.js'
import { cyanLog, greenLog } from './log.js'

const TARGET_LI = ['native', 'wasm-gc'],
  SUPPORTED_RE = /supported_targets\s*=\s*"([^"]+)"/,
  HARD_SKIP_DIR_SET = new Set([
    '_build',
    '_tmpl',
    '.mooncakes',
    '.git',
    'node_modules',
    'target'
  ]),
  realPath = (p) => (existsSync(p) ? realpathSync(p) : resolve(p)),
  hasNestedManifest = (dir) =>
    existsSync(join(dir, 'moon.mod')) || existsSync(join(dir, 'moon.mod.json')),
  parseTargets = (raw) => {
    if (!raw || raw.trim() === 'all') return TARGET_LI
    return raw
      .split('+')
      .map((s) => s.trim())
      .filter((s) => TARGET_LI.includes(s))
  },
  pkgDirsInMod = (mod) => {
    const abs_mod = realPath(mod.dir),
      nested_set = mod.nested_mod_dir_set ?? new Set(),
      pkg_dirs = [],
      walk = (dir) => {
        if (
          existsSync(join(dir, 'moon.pkg')) ||
          existsSync(join(dir, 'moon.pkg.json'))
        ) {
          pkg_dirs.push(dir)
        }
        for (const entry of readdirSync(dir, { withFileTypes: true })) {
          if (!entry.isDirectory() || entry.isSymbolicLink()) continue
          if (entry.name.startsWith('.') || HARD_SKIP_DIR_SET.has(entry.name)) {
            continue
          }
          const full = join(dir, entry.name),
            real_sub = realPath(full)
          if (
            nested_set.has(real_sub) ||
            nested_set.has(full) ||
            hasNestedManifest(full)
          ) {
            continue
          }
          walk(full)
        }
      }
    walk(abs_mod)
    return pkg_dirs
  },
  pkgTargets = async (pkg_dir, mod_supported) => {
    const mod_allowed = parseTargets(mod_supported),
      pkg_file = join(pkg_dir, 'moon.pkg')
    if (!existsSync(pkg_file)) return mod_allowed
    const text = await Bun.file(pkg_file).text(),
      m = text.match(SUPPORTED_RE)
    if (!m) return mod_allowed
    const pkg_allowed = parseTargets(m[1])
    return pkg_allowed.filter((t) => mod_allowed.includes(t))
  },
  runStep = (ws_root, cmd_li) => {
    console.log('> ' + cmd_li.join(' '))
    const res = Bun.spawnSync(cmd_li, {
      cwd: ws_root,
      stdin: 'inherit',
      stdout: 'inherit',
      stderr: 'inherit'
    })
    if (res.exitCode !== 0) {
      errExit('测试或检查失败，中止发布流程！')
    }
  },
  workspaceTest = async (ws_root, test_mod_li) => {
    if (!test_mod_li || test_mod_li.length === 0) return

    const abs_ws = realPath(ws_root),
      native_set = new Set(),
      wasm_gc_set = new Set()

    for (const mod of test_mod_li) {
      for (const pkg_dir of pkgDirsInMod(mod)) {
        const rel = relative(abs_ws, pkg_dir).replaceAll('\\', '/') || '.',
          targets = await pkgTargets(pkg_dir, mod.supported_targets)
        if (targets.includes('native')) native_set.add(rel)
        if (targets.includes('wasm-gc')) wasm_gc_set.add(rel)
      }
    }

    const groups = [
      ['native', [...native_set].sort()],
      ['wasm-gc', [...wasm_gc_set].sort()]
    ]

    cyanLog(
      `==> 运行自动化检查与测试 (${test_mod_li.map((m) => m.name).join(', ')})...`
    )
    for (const [target, li] of groups) {
      if (li.length === 0) continue
      runStep(abs_ws, [
        'moon',
        'check',
        '--deny-warn',
        '--target',
        target,
        ...li
      ])
      runStep(abs_ws, ['moon', 'test', '--target', target, ...li])
    }
    greenLog('==> 测试通过！\n')
  }

export default workspaceTest
