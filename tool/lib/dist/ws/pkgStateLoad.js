import errExit from '../errExit.js'
import { hashRead, hashWrite } from '../hashFile.js'
import mooncakesIndex from '../index/mooncakesIndex.js'
import onlineModSame from '../index/onlineModSame.js'
import modHash from '../manifest/modHash.js'
import modPackedFileList from '../manifest/modPackedFileList.js'
import readmeSync from '../manifest/readmeSync.js'
import { WS_ROOT } from './wsIndex.js'

const FETCH_CONCURRENCY = 8,
  pkgStateLoad = async (pkg_li, ws_li, is_dry_run) => {
    const res_li = Array.from({ length: pkg_li.length }),
      ws_root = ws_li[WS_ROOT]
    let next_idx = 0

    const inspect = async (pkg) => {
        const { name, dir, parsed, nested_mod_dir_set } = pkg,
          [all_ver_set, max_any_ver, max_active_ver, online_dep_li, index_ok] =
            await mooncakesIndex(name, false)

        if (!index_ok) {
          errExit(
            `无法从 mooncakes.io 获取 ${name} 的版本索引，已中止以防误发布！`
          )
        }

        const [expected_readme_map, readme_changed] = await readmeSync(
          dir,
          ws_root,
          nested_mod_dir_set,
          is_dry_run
        )

        let has_src_changes = false
        if (max_active_ver == null) {
          has_src_changes = true
        } else {
          const packed_file_li = await modPackedFileList(
              dir,
              ws_root,
              nested_mod_dir_set
            ),
            cur_hash = await modHash(
              dir,
              ws_li,
              nested_mod_dir_set,
              parsed,
              expected_readme_map,
              packed_file_li
            ),
            recorded_hash = await hashRead(dir)

          if (recorded_hash === cur_hash && !readme_changed) {
            has_src_changes = false
          } else if (
            await onlineModSame(
              name,
              dir,
              max_active_ver,
              parsed,
              expected_readme_map,
              packed_file_li,
              ws_li
            )
          ) {
            has_src_changes = false
            if (!is_dry_run && recorded_hash !== cur_hash) {
              await hashWrite(dir, cur_hash)
            }
          } else {
            has_src_changes = true
          }
        }

        return {
          ...pkg,
          all_ver_set,
          max_any_ver,
          max_active_ver,
          online_dep_li,
          has_src_changes,
          readme_changed
        }
      },
      worker = async () => {
        while (true) {
          const idx = next_idx
          ++next_idx
          if (idx >= pkg_li.length) return
          res_li[idx] = await inspect(pkg_li[idx])
        }
      }

    await Promise.all(
      Array.from({ length: Math.min(FETCH_CONCURRENCY, pkg_li.length) }, worker)
    )
    return res_li
  }

export default pkgStateLoad
