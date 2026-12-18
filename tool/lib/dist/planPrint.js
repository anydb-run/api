import {
  ACTION_BUMP_AND_PUBLISH,
  ACTION_PUBLISH_CURRENT
} from './actionConst.js'
import { cyan, cyanLog, gray, grayLog, green, greenLog } from './log.js'

const planPrint = (plan_li) => {
  plan_li.forEach(({ name, version, target_ver, action, reason }) => {
    if (action === ACTION_PUBLISH_CURRENT) {
      greenLog(`  ${green('[发布]')} ${name} ${version} (${reason})`)
    } else if (action === ACTION_BUMP_AND_PUBLISH) {
      cyanLog(
        `  ${cyan('[升级]')} ${name} ${version} → ${target_ver} (${reason})`
      )
    } else {
      grayLog(`  ${gray('[跳过]')} ${name} ${version} (${reason})`)
    }
  })
  console.log('')
}

export default planPrint
