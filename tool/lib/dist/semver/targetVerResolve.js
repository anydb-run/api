import {
  ACTION_BUMP_AND_PUBLISH,
  ACTION_PUBLISH_CURRENT
} from '../actionConst.js'
import semverBump from './semverBump.js'

const semverCmp = Bun.semver.order,
  targetVerResolve = (version, max_any_ver, all_ver_set, bump_mode) => {
    if (!all_ver_set.has(version) && semverCmp(version, max_any_ver) > 0) {
      return [ACTION_PUBLISH_CURRENT, version]
    }
    const base_ver =
      semverCmp(version, max_any_ver) >= 0 ? version : max_any_ver
    return [ACTION_BUMP_AND_PUBLISH, semverBump(base_ver, bump_mode)]
  }

export default targetVerResolve
