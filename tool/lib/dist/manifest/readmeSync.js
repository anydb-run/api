import mdtRender from '@1-/mdt'
import { join } from 'node:path'
import bufEqual from '../bufEqual.js'
import modWalk from './modWalk.js'

const TEXT_ENCODER = new TextEncoder(),
  readmeSync = async (
    mod_dir,
    ws_root = null,
    nested_mod_dir_set = new Set(),
    is_dry_run = false
  ) => {
    const mdt_rel_li = []
    await modWalk(
      mod_dir,
      ws_root,
      nested_mod_dir_set,
      (rel, name) => {
        if (name === 'README.mdt') mdt_rel_li.push(rel)
      },
      true
    )
    mdt_rel_li.sort()

    const expected_map = new Map()
    let any_changed = false

    for (const mdt_rel of mdt_rel_li) {
      const mdt_path = join(mod_dir, mdt_rel),
        md_rel = mdt_rel.slice(0, -4) + '.md',
        md_path = join(mod_dir, md_rel),
        md_file = Bun.file(md_path),
        old_bytes = (await md_file.exists()) ? await md_file.bytes() : null,
        rendered = await mdtRender(mdt_path),
        next_bytes = TEXT_ENCODER.encode(rendered),
        changed = !bufEqual(old_bytes, next_bytes)

      expected_map.set(md_rel, next_bytes)
      if (changed) {
        any_changed = true
        if (!is_dry_run) await Bun.write(md_path, next_bytes)
      }
    }

    return [expected_map, any_changed]
  }

export default readmeSync
