import { readdirSync, realpathSync } from 'node:fs'
import { basename, join } from 'node:path'

const MDT_NAME = 'README.mdt',
  SKIP_DIRS = new Set([
    '.agents',
    '.codegraph',
    '.git',
    '.mooncakes',
    '_build',
    'doc',
    'node_modules',
    'sh',
    'target'
  ]),
  dirWalk = (dir, out) => {
    for (const entry of readdirSync(dir, { withFileTypes: true })) {
      if (SKIP_DIRS.has(entry.name)) continue
      if (!entry.isDirectory() && !entry.isFile()) continue
      const full = join(dir, entry.name)
      if (entry.isDirectory()) dirWalk(full, out)
      else if (basename(full) === MDT_NAME) out.push(full)
    }
    return out
  },
  mdtFind = (dir) => dirWalk(realpathSync(dir), []).sort()

export default mdtFind
