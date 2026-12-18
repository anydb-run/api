import { existsSync, readdirSync, realpathSync } from 'node:fs'
import { join, relative, resolve } from 'node:path'
import { ignoreMatcherLoad } from './ignoreMatcher.js'

const HARD_SKIP_DIR_SET = new Set([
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
  modWalk = async (
    mod_dir,
    ws_root,
    nested_mod_dir_set,
    onFile,
    prune_on_negation = false
  ) => {
    const abs_mod = realPath(mod_dir),
      abs_ws = ws_root ? realPath(ws_root) : null,
      ignore_dirs =
        abs_ws && abs_ws !== abs_mod ? [abs_ws, abs_mod] : [abs_mod],
      { isIgnored, has_negation } = await ignoreMatcherLoad(ignore_dirs),
      walk = (dir) => {
        for (const entry of readdirSync(dir, { withFileTypes: true })) {
          if (entry.isSymbolicLink()) continue
          if (entry.name.startsWith('.')) continue

          const full = join(dir, entry.name),
            rel = relative(abs_mod, full).replaceAll('\\', '/')

          if (entry.isDirectory()) {
            if (HARD_SKIP_DIR_SET.has(entry.name)) continue
            const real_sub = realPath(full)
            if (
              nested_mod_dir_set.has(real_sub) ||
              nested_mod_dir_set.has(full) ||
              hasNestedManifest(full)
            ) {
              continue
            }
            if ((prune_on_negation || !has_negation) && isIgnored(full, true)) {
              continue
            }
            walk(full)
            continue
          }

          if (entry.isFile() && !isIgnored(full, false)) {
            onFile(rel, entry.name, full)
          }
        }
      }

    walk(abs_mod)
  }

export default modWalk
