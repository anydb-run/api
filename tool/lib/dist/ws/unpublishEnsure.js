import { basename } from 'node:path'
import errExit from '../errExit.js'
import { WARN, yellowLog } from '../log.js'
import pkgAutoUnpublish from './pkgAutoUnpublish.js'

const unpublishEnsure = (all_pkg_li, explicit_set = null) => {
  const pkg_map = new Map(all_pkg_li.map((pkg) => [pkg.name, pkg])),
    autoSkipCheck = ({ name, dir }) => pkgAutoUnpublish(name, basename(dir)),
    referenced_set = new Set(),
    queue_li = []

  for (const pkg of all_pkg_li) {
    const { name, is_private } = pkg,
      is_explicit = Boolean(explicit_set?.has(name))
    if (is_explicit && is_private) {
      errExit('指定模块已配置 private = true，不可发布: ' + name)
    }
    if (!is_private && (!autoSkipCheck(pkg) || is_explicit)) {
      queue_li.push(name)
    }
  }

  const visited_set = new Set(queue_li)
  while (queue_li.length > 0) {
    const cur = pkg_map.get(queue_li.shift())
    if (!cur) continue
    for (const { name: dep_name } of cur.dep_li) {
      referenced_set.add(dep_name)
      if (!visited_set.has(dep_name)) {
        visited_set.add(dep_name)
        queue_li.push(dep_name)
      }
    }
  }

  const publishable_li = []
  for (const pkg of all_pkg_li) {
    const { name, is_private } = pkg
    if (is_private) {
      if (referenced_set.has(name)) {
        errExit('可发布模块依赖了 private = true 的内部模块: ' + name)
      }
      yellowLog(`  [跳过私有] ${name} (private = true)`)
      continue
    }
    if (autoSkipCheck(pkg)) {
      if (referenced_set.has(name)) {
        WARN(
          `  警告: ${name} 默认判定为非发布模块，但被可发布模块依赖，保留可发布。`
        )
        publishable_li.push(pkg)
      } else if (explicit_set?.has(name)) {
        WARN(`  警告: ${name} 默认判定为非发布模块，但被显式指定，保留可发布。`)
        publishable_li.push(pkg)
      } else {
        yellowLog(`  [跳过非发布] ${name}`)
      }
    } else {
      publishable_li.push(pkg)
    }
  }

  return publishable_li
}

export default unpublishEnsure
