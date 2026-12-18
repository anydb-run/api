import { cyanLog } from './log.js'
import moonExec from './moonExec.js'

const fmtRun = async (pkg_li) => {
  if (!pkg_li || pkg_li.length === 0) return
  cyanLog(
    `==> 执行 moon fmt 格式化代码 (${pkg_li.map((p) => p.name).join(', ')})...`
  )
  for (const pkg of pkg_li) {
    await moonExec(['fmt'], pkg.dir)
  }
}

export default fmtRun
