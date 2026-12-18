import render from '@1-/mdt'
import write from '@3-/write'
import { join } from 'node:path'
import { $ } from 'zx'
import { targetGroups } from '../lib/moonRun.js'

$.verbose = 1

const ROOT = join(import.meta.dirname, '../..'),
  MDT_EXT = '.mdt',
  MD_EXT = '.md',
  mdtStaged = async () => {
    const { stdout } = await $({
        cwd: ROOT
      })`git diff --cached --name-only --diff-filter=ACM`,
      name_li = stdout
        .split('\n')
        .map((line) => line.trim())
        .filter((line) => line.endsWith('README' + MDT_EXT))
    return name_li
  },
  mdtRender = async (rel_path) => {
    const mdt_path = join(ROOT, rel_path),
      md_path = mdt_path.slice(0, -MDT_EXT.length) + MD_EXT
    write(md_path, await render(mdt_path))
    await $({ cwd: ROOT })`git add ${md_path}`
  },
  preCommit = async () => {
    const mdt_li = await mdtStaged()
    for (const rel_path of mdt_li) {
      await mdtRender(rel_path)
    }
    await $({ cwd: ROOT })`bun fmt --staged --write`
    for (const [idx, li] of (await targetGroups([])).entries()) {
      const target = idx === 0 ? 'native' : 'wasm-gc'
      if (li.length > 0) {
        await $({ cwd: ROOT })`moon check --target ${target} ${li}`
      }
    }
  }

export default preCommit
