import { ACTION_BUMP_AND_PUBLISH } from '../actionConst.js'
import { CTRL_ROLLBACK, CTRL_SIGNAL } from '../ctrlConst.js'
import { hashWrite } from '../hashFile.js'
import indexSyncWait from '../index/indexSyncWait.js'
import { ERR, cyanLog } from '../log.js'
import depVerSync from '../manifest/depVerSync.js'
import manifestVerSet from '../manifest/manifestVerSet.js'
import modHash from '../manifest/modHash.js'
import moonExec from '../moonExec.js'
import moonPublishRetry from './moonPublishRetry.js'
import { PUB_FAIL, PUB_OK } from './pubConst.js'
import workspaceSnapshotCreate from './workspaceSnapshotCreate.js'
import workspaceSnapshotRestore from './workspaceSnapshotRestore.js'

const pkgPublish = async (
  ws_li,
  pkg,
  to_publish_li,
  pkg_idx,
  published_li,
  timeout_sec,
  ctrl_ref
) => {
  const {
      name,
      version,
      target_ver,
      action,
      dir,
      manifest_path,
      dep_li,
      nested_mod_dir_set
    } = pkg,
    step_snap_map = await workspaceSnapshotCreate(ws_li),
    stepRollback = async () => {
      await workspaceSnapshotRestore(step_snap_map)
      cyanLog(`==> 已回滚 ${name} 本步清单修改（保留已发布成果）`)
    }
  ctrl_ref[CTRL_ROLLBACK] = stepRollback

  const new_ver = action === ACTION_BUMP_AND_PUBLISH ? target_ver : version
  if (action === ACTION_BUMP_AND_PUBLISH) {
    cyanLog(`==> 更新 ${name} ${version} → ${new_ver}...`)
    await manifestVerSet(manifest_path, new_ver)
  }

  await depVerSync(ws_li, name, new_ver)

  const published_name_set = new Set(published_li.map((item) => item.name))
  if (dep_li.some((dep) => published_name_set.has(dep.name))) {
    await moonExec(['update'], dir)
  }

  cyanLog(`==> 发布 ${name} ${new_ver} 到 mooncakes.io...`)
  const pub_status = await moonPublishRetry(dir, name, new_ver, timeout_sec)
  if (ctrl_ref[CTRL_SIGNAL]) return PUB_FAIL
  ctrl_ref[CTRL_ROLLBACK] = null

  if (pub_status !== PUB_OK) {
    ERR(`错误: 发布 ${name} ${new_ver} 失败，请检查错误后重试。`)
    await stepRollback()
    return pub_status
  }

  published_li.push({ name, version: new_ver })

  const final_hash = await modHash(dir, ws_li, nested_mod_dir_set)
  await hashWrite(dir, final_hash)

  const has_downstream = to_publish_li
    .slice(pkg_idx + 1)
    .some((next_pkg) => next_pkg.dep_li.some((dep) => dep.name === name))
  if (has_downstream) await indexSyncWait(name, new_ver)

  return PUB_OK
}

export default pkgPublish
