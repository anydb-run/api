import { existsSync } from 'node:fs'
import { join } from 'node:path'
import { hashOf } from '../hashFile.js'
import { WS_MEMBER_SET, WS_ROOT } from '../ws/wsIndex.js'
import manifestNormObj from './manifestNormObj.js'
import modFileIgnored from './modFileIgnored.js'
import modPackedFileList from './modPackedFileList.js'
import moonModParse from './moonModParse.js'
import stableStr from './stableStr.js'

const loadManifestParsed = async (dir) => {
    const mod_path = join(dir, 'moon.mod'),
      json_path = join(dir, 'moon.mod.json'),
      is_json = !existsSync(mod_path) && existsSync(json_path),
      target = is_json ? json_path : mod_path
    return moonModParse(await Bun.file(target).text(), is_json)
  },
  modHash = async (
    dir,
    ws_li,
    nested_mod_dir_set = new Set(),
    preloaded_parsed = null,
    preloaded_readme_map = null,
    preloaded_file_li = null
  ) => {
    const parsed = preloaded_parsed ?? (await loadManifestParsed(dir)),
      norm_str = stableStr(manifestNormObj(parsed, ws_li[WS_MEMBER_SET])),
      entry_li = [['MOD', 'moon.mod', norm_str]],
      file_li =
        preloaded_file_li ??
        (await modPackedFileList(dir, ws_li[WS_ROOT], nested_mod_dir_set)),
      merged_set = new Set(file_li)

    if (preloaded_readme_map) {
      for (const rel of preloaded_readme_map.keys()) {
        if (!modFileIgnored(rel)) merged_set.add(rel)
      }
    }

    for (const rel of [...merged_set].sort()) {
      const bytes =
        preloaded_readme_map?.get(rel) ??
        (await Bun.file(join(dir, rel)).bytes())
      entry_li.push(['FILE', rel, bytes])
    }

    return hashOf(entry_li)
  }

export default modHash
