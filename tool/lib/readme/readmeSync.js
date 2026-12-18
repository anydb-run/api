import read from '@1-/read'
import write from '@3-/write'
import { realpathSync } from 'node:fs'
import { dirname, relative } from 'node:path'
import badgeLine from './badgeLine.js'
import langBar from './langBar.js'
import mdtFind from './mdtFind.js'
import mdtUpdate from './mdtUpdate.js'

export const SYNC_TOTAL = 0,
  SYNC_UPDATED = 1

const REPO_NAME = 'api',
  readmeSync = async (dir) => {
    const root_dir = realpathSync(dir),
      mdt_li = mdtFind(root_dir)
    let updated_count = 0

    for (const mdt_path of mdt_li) {
      const file_dir = dirname(mdt_path),
        raw_rel = relative(root_dir, file_dir).replaceAll('\\', '/'),
        rel_dir = raw_rel === '.' ? '' : raw_rel,
        old_text = await read(mdt_path),
        first_line = old_text.split(/\r?\n/, 1)[0] ?? '',
        new_text = mdtUpdate(
          old_text,
          badgeLine(REPO_NAME, rel_dir, first_line),
          langBar(rel_dir)
        )
      if (new_text !== old_text) {
        write(mdt_path, new_text)
        ++updated_count
      }
    }

    return [mdt_li.length, updated_count]
  }

export default readmeSync
