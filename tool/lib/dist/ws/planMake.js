import { ACTION_PUBLISH_CURRENT, ACTION_SKIP } from '../actionConst.js'
import errExit from '../errExit.js'
import fmtRun from '../fmtRun.js'
import semverSatisfies from '../semver/semverSatisfies.js'
import targetVerResolve from '../semver/targetVerResolve.js'
import pkgStateLoad from './pkgStateLoad.js'
import selectionClosure from './selectionClosure.js'
import topoSort from './topoSort.js'
import unpublishEnsure from './unpublishEnsure.js'
import workspaceMetaLoad from './workspaceMetaLoad.js'
import { WS_ALL_PKG_LI, WS_ROOT } from './wsIndex.js'

const semverCmp = Bun.semver.order,
  planMake = async (cwd, is_dry_run, is_force, bump_mode, specific_pkg_li) => {
    const ws_li = await workspaceMetaLoad(cwd),
      ws_root = ws_li[WS_ROOT],
      [scope_pkg_li, explicit_set] = selectionClosure(
        ws_li[WS_ALL_PKG_LI],
        cwd,
        ws_root,
        specific_pkg_li
      ),
      publishable_li = unpublishEnsure(
        scope_pkg_li ?? ws_li[WS_ALL_PKG_LI],
        explicit_set
      ),
      [pkg_li, cycle_path] = topoSort(publishable_li)

    if (cycle_path) errExit('检测到循环依赖: ' + cycle_path)
    if (!is_dry_run && pkg_li.length > 0) {
      await fmtRun(pkg_li)
    }

    const state_li = await pkgStateLoad(pkg_li, ws_li, is_dry_run),
      eff_ver_map = new Map(),
      plan_li = []

    for (const state of state_li) {
      const {
          name,
          version,
          dir,
          manifest_path,
          dep_li,
          nested_mod_dir_set,
          supported_targets,
          all_ver_set,
          max_any_ver,
          max_active_ver,
          online_dep_li,
          has_src_changes,
          readme_changed
        } = state,
        online_req_map = new Map()

      for (const [dep_name, req] of online_dep_li) {
        if (!online_req_map.has(dep_name)) online_req_map.set(dep_name, [])
        online_req_map.get(dep_name).push(req)
      }

      const is_dep_incompatible =
        max_active_ver != null &&
        dep_li.some(({ name: dep_name }) => {
          if (!eff_ver_map.has(dep_name)) return false
          const dep_eff_ver = eff_ver_map.get(dep_name),
            req_li = online_req_map.get(dep_name)
          return (
            !req_li ||
            req_li.length === 0 ||
            !req_li.every((req) => semverSatisfies(req, dep_eff_ver))
          )
        })

      let action = ACTION_SKIP,
        reason = '已是最新',
        target_ver = max_active_ver ?? version

      if (max_any_ver == null) {
        action = ACTION_PUBLISH_CURRENT
        target_ver = version
        reason = '首次发布'
      } else if (is_force && (!explicit_set || explicit_set.has(name))) {
        ;[action, target_ver] = targetVerResolve(
          version,
          max_any_ver,
          all_ver_set,
          bump_mode
        )
        reason = '强制发布'
      } else if (has_src_changes || is_dep_incompatible) {
        ;[action, target_ver] = targetVerResolve(
          version,
          max_any_ver,
          all_ver_set,
          bump_mode
        )
        reason =
          readme_changed && has_src_changes
            ? '文档/源码改动'
            : has_src_changes
              ? max_active_ver == null
                ? '线上版本已撤回'
                : '源码改动'
              : '依赖不兼容升级'
      } else if (semverCmp(version, max_active_ver) !== 0) {
        reason = `已是最新 (线上 ${max_active_ver})`
      }

      eff_ver_map.set(name, target_ver)
      plan_li.push({
        name,
        version,
        target_ver,
        dep_li,
        dir,
        manifest_path,
        nested_mod_dir_set,
        supported_targets,
        action,
        reason
      })
    }

    return [plan_li, state_li, ws_li]
  }

export default planMake
