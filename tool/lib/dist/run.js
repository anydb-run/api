import { ACTION_SKIP } from './actionConst.js'
import argParse from './argParse.js'
import { CTRL_ROLLBACK, CTRL_SIGNAL } from './ctrlConst.js'
import { WARN, cyanLog, greenLog, yellowLog } from './log.js'
import planPrint from './planPrint.js'
import gitFinalize from './pub/gitFinalize.js'
import pkgPublish from './pub/pkgPublish.js'
import {
  EXIT_GIT_PUSH,
  EXIT_RATE_LIMIT,
  PUB_OK,
  PUB_RATE_LIMIT
} from './pub/pubConst.js'
import skippedDepAlign from './pub/skippedDepAlign.js'
import workspaceSnapshotRestore from './pub/workspaceSnapshotRestore.js'
import workspaceTest from './workspaceTest.js'
import planMake from './ws/planMake.js'
import testPkgResolve from './ws/testPkgResolve.js'
import { WS_ROOT } from './ws/wsIndex.js'

const distRun = async (arg_li = process.argv.slice(2)) => {
  const {
    cwd,
    is_dry_run,
    is_force,
    no_test,
    bump_mode,
    specific_pkg_li,
    timeout_sec
  } = await argParse(arg_li)

  cyanLog(`==> 分析工作区 (${cwd}) 依赖与发布状态...\n`)

  const [plan_li, state_li, ws_li] = await planMake(
      cwd,
      is_dry_run,
      is_force,
      bump_mode,
      specific_pkg_li
    ),
    to_publish_li = plan_li.filter((pkg) => pkg.action !== ACTION_SKIP),
    root_dir = ws_li[WS_ROOT]

  planPrint(plan_li)

  if (to_publish_li.length === 0) {
    greenLog('所有模块均已是最新版本，无需发布。\n')
    return
  }
  if (is_dry_run) {
    yellowLog('[预览] 预览模式，不执行实际修改与发布。\n')
    return
  }

  if (!no_test) {
    const test_mod_li =
      specific_pkg_li.length > 0
        ? testPkgResolve(plan_li, to_publish_li)
        : to_publish_li
    await workspaceTest(root_dir, test_mod_li)
  }

  const align_snap_map = await skippedDepAlign(ws_li, state_li, to_publish_li),
    published_li = [],
    ctrl_ref = [null, false],
    sigCleanup = async (sig) => {
      if (ctrl_ref[CTRL_SIGNAL]) return
      ctrl_ref[CTRL_SIGNAL] = true
      WARN(`收到中断信号 (${sig})，正在清理并保存已完成成果...`)
      if (ctrl_ref[CTRL_ROLLBACK]) await ctrl_ref[CTRL_ROLLBACK]()
      if (published_li.length > 0) {
        await gitFinalize(root_dir, published_li)
      } else {
        await workspaceSnapshotRestore(align_snap_map)
      }
      process.exit(sig === 'SIGTERM' ? 143 : 130)
    },
    onSigInt = () => sigCleanup('SIGINT'),
    onSigTerm = () => sigCleanup('SIGTERM')

  process.on('SIGINT', onSigInt)
  process.on('SIGTERM', onSigTerm)

  let pub_status = PUB_OK
  try {
    for (let i = 0; i < to_publish_li.length; ++i) {
      pub_status = await pkgPublish(
        ws_li,
        to_publish_li[i],
        to_publish_li,
        i,
        published_li,
        timeout_sec,
        ctrl_ref
      )
      if (ctrl_ref[CTRL_SIGNAL] || pub_status !== PUB_OK) break
    }
  } finally {
    process.off('SIGINT', onSigInt)
    process.off('SIGTERM', onSigTerm)
  }

  if (ctrl_ref[CTRL_SIGNAL]) return

  if (pub_status !== PUB_OK) {
    if (published_li.length > 0) {
      yellowLog(
        `==> 中断前已发布 ${published_li.length} 个模块，正在保存其版本与 .dist.hash...`
      )
      await gitFinalize(root_dir, published_li)
    } else {
      await workspaceSnapshotRestore(align_snap_map)
    }
    process.exit(pub_status === PUB_RATE_LIMIT ? EXIT_RATE_LIMIT : 1)
  }

  const push_ok = await gitFinalize(root_dir, published_li)
  if (!push_ok) process.exit(EXIT_GIT_PUSH)
  greenLog('全部完成！\n')
}

export default distRun
