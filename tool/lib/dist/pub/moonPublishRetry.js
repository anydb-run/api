import durationFormat from '../durationFormat.js'
import mooncakesIndex from '../index/mooncakesIndex.js'
import { ERR, WARN, grayLog, greenLog } from '../log.js'
import moonExec from '../moonExec.js'
import { ERR_FATAL, ERR_RATE_LIMIT, ERR_UNAUTHORIZED } from './errConst.js'
import {
  INDEX_TIMEOUT_SEC,
  PUB_FAIL,
  PUB_OK,
  PUB_RATE_LIMIT,
  RETRY_DELAY_SEC
} from './pubConst.js'
import publishErrClassify from './publishErrClassify.js'
import publishErrMsgExtract from './publishErrMsgExtract.js'
import rateLimitSec from './rateLimitSec.js'

const moonPublishRetry = async (dir, name, new_ver, timeout_sec) => {
  let retry = 0
  const start_time = Date.now()

  while (true) {
    const res = await moonExec(['publish'], dir),
      output = res.stderr + '\n' + res.stdout

    if (res.exitCode === 0) {
      greenLog(`==> 成功发布 ${name} ${new_ver}`)
      return PUB_OK
    }

    const lower = output.toLowerCase(),
      already_uploaded =
        lower.includes('409 conflict') ||
        lower.includes('duplicated with an existing version') ||
        lower.includes('already exists') ||
        lower.includes('already uploaded')

    if (already_uploaded) {
      greenLog(`==> ${name} ${new_ver} 已在 registry 存在，视为发布成功`)
      return PUB_OK
    }

    const err_type = publishErrClassify(output),
      detail = publishErrMsgExtract(output)

    if (err_type === ERR_UNAUTHORIZED) {
      ERR(`错误: 发布 ${name} 失败: 没有发布权限或未登录 (请运行 moon login)！`)
      if (detail) ERR('  详情: ' + detail)
      return PUB_FAIL
    }

    if (err_type === ERR_FATAL) {
      ERR(`错误: 发布 ${name} 失败: 本地检查/编译或 moon.mod 配置错误！`)
      if (detail) ERR('  详情: ' + detail)
      return PUB_FAIL
    }

    const [all_ver_set] = await mooncakesIndex(name, true)
    if (all_ver_set.has(new_ver)) {
      greenLog(`==> 成功发布 ${name} ${new_ver}`)
      return PUB_OK
    }

    const elapsed_sec = Math.round((Date.now() - start_time) / 1000),
      is_rate_limit = err_type === ERR_RATE_LIMIT,
      effective_timeout_sec = is_rate_limit
        ? timeout_sec
        : Math.min(timeout_sec, INDEX_TIMEOUT_SEC),
      wait_sec = is_rate_limit ? rateLimitSec(output) : RETRY_DELAY_SEC

    if (elapsed_sec + wait_sec >= effective_timeout_sec) {
      ERR(
        `错误: 发布 ${name} ${new_ver} 超时 (${durationFormat(elapsed_sec + wait_sec)} >= ${durationFormat(effective_timeout_sec)})！`
      )
      if (detail) ERR('  详情: ' + detail)
      return is_rate_limit ? PUB_RATE_LIMIT : PUB_FAIL
    }

    ++retry
    WARN(
      '警告: ' +
        (is_rate_limit
          ? '触发 mooncakes.io 发布频次限制，'
          : '依赖索引尚未同步或网络抖动，') +
        `等待 ${wait_sec} 秒后第 ${retry} 次重试 (已等待 ${durationFormat(elapsed_sec)} / 超时 ${durationFormat(effective_timeout_sec)})...`
    )
    if (detail) grayLog('  提示: ' + detail)
    await Bun.sleep(wait_sec * 1000)
    if (!is_rate_limit) {
      await moonExec(['update'], dir)
    }
  }
}

export default moonPublishRetry
