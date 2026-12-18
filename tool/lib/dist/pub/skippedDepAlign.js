import depVerSync from '../manifest/depVerSync.js'
import manifestVerSet from '../manifest/manifestVerSet.js'
import workspaceSnapshotCreate from './workspaceSnapshotCreate.js'

const semverCmp = Bun.semver.order,
  skippedDepAlign = async (ws_li, state_li, to_publish_li) => {
    const needed_skip_set = new Set(),
      publishing_set = new Set(to_publish_li.map((pkg) => pkg.name)),
      align_snap_map = await workspaceSnapshotCreate(ws_li)

    for (const pkg of to_publish_li) {
      for (const dep of pkg.dep_li) needed_skip_set.add(dep.name)
    }

    let any_aligned = false
    for (const pkg_state of state_li) {
      if (
        !publishing_set.has(pkg_state.name) &&
        needed_skip_set.has(pkg_state.name) &&
        pkg_state.max_active_ver &&
        semverCmp(pkg_state.version, pkg_state.max_active_ver) !== 0
      ) {
        if (
          await manifestVerSet(
            pkg_state.manifest_path,
            pkg_state.max_active_ver
          )
        ) {
          any_aligned = true
        }
        if (
          (await depVerSync(ws_li, pkg_state.name, pkg_state.max_active_ver))
            .length > 0
        ) {
          any_aligned = true
        }
      }
    }

    return any_aligned ? align_snap_map : null
  }

export default skippedDepAlign
