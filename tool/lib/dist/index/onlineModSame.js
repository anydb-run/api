import { join } from 'node:path'
import bufEqual from '../bufEqual.js'
import errMsg from '../errMsg.js'
import { WARN } from '../log.js'
import manifestNormObj from '../manifest/manifestNormObj.js'
import modFileIgnored from '../manifest/modFileIgnored.js'
import moonModParse from '../manifest/moonModParse.js'
import stableStr from '../manifest/stableStr.js'
import { WS_MEMBER_SET } from '../ws/wsIndex.js'
import fetchTimeout from './fetchTimeout.js'
import zipRead from './zipRead.js'

const DOWNLOAD_BASE = (
    process.env.MOONCAKES_DOWNLOAD_URL || 'https://download.mooncakes.io'
  ).replace(/\/+$/, ''),
  TEXT_DECODER = new TextDecoder(),
  onlineModSame = async (
    name,
    dir,
    max_active_ver,
    local_parsed,
    expected_readme_map,
    local_file_li,
    ws_li
  ) => {
    if (!max_active_ver) return false
    const url = `${DOWNLOAD_BASE}/user/${name}/${max_active_ver}.zip`

    let remote_map
    try {
      const res = await fetchTimeout(url, false)
      if (res.status !== 200) return false
      remote_map = zipRead(await res.arrayBuffer())
    } catch (err) {
      WARN(
        `警告: 解析线上 .zip 校验失败 (${name}@${max_active_ver}): ${errMsg(err)}`
      )
      return false
    }

    const remote_mod = remote_map.get('moon.mod'),
      remote_json = remote_map.get('moon.mod.json')
    if (!remote_mod && !remote_json) return false

    let remote_parsed
    try {
      remote_parsed = remote_mod
        ? moonModParse(TEXT_DECODER.decode(remote_mod), false)
        : moonModParse(TEXT_DECODER.decode(remote_json), true)
    } catch {
      return false
    }

    const ws_member_set = ws_li[WS_MEMBER_SET],
      local_norm = stableStr(manifestNormObj(local_parsed, ws_member_set)),
      remote_norm = stableStr(manifestNormObj(remote_parsed, ws_member_set))
    if (local_norm !== remote_norm) return false

    const local_set = new Set(local_file_li)
    if (expected_readme_map) {
      for (const rel of expected_readme_map.keys()) {
        if (!modFileIgnored(rel)) local_set.add(rel)
      }
    }

    const merged_local_li = [...local_set].sort(),
      remote_file_li = [...remote_map.keys()]
        .filter((rel) => !modFileIgnored(rel))
        .sort()

    if (merged_local_li.join('\0') !== remote_file_li.join('\0')) return false

    for (const rel of merged_local_li) {
      const local_bytes =
          expected_readme_map?.get(rel) ??
          (await Bun.file(join(dir, rel)).bytes()),
        remote_bytes = remote_map.get(rel)
      if (!bufEqual(local_bytes, remote_bytes)) return false
    }

    return true
  }

export default onlineModSame
