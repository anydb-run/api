import { existsSync, realpathSync } from 'node:fs'
import { basename, resolve } from 'node:path'
import errExit from '../errExit.js'

const realDir = (path_str) =>
    existsSync(path_str) ? realpathSync(path_str) : resolve(path_str),
  shortNameOf = (name) => {
    const slash = name.indexOf('/')
    return slash === -1 ? name : name.slice(slash + 1)
  },
  addGroup = (map, key, pkg) => {
    const li = map.get(key)
    if (li) li.push(pkg)
    else map.set(key, [pkg])
  },
  selectionClosure = (all_pkg_li, cwd, ws_root, specific_pkg_li) => {
    if (specific_pkg_li.length === 0) return [null, null]

    const by_name_map = new Map(),
      by_dir_map = new Map(),
      by_short_map = new Map(),
      by_base_map = new Map()

    for (const pkg of all_pkg_li) {
      by_name_map.set(pkg.name, pkg)
      by_dir_map.set(pkg.dir, pkg)
      by_dir_map.set(realDir(pkg.dir), pkg)
      addGroup(by_short_map, shortNameOf(pkg.name), pkg)
      addGroup(by_base_map, basename(pkg.dir), pkg)
    }

    const explicit_set = new Set(),
      missing_li = []

    for (const raw_arg of specific_pkg_li) {
      if (!raw_arg) {
        missing_li.push(raw_arg)
        continue
      }

      const cleaned =
          raw_arg.replaceAll('\\', '/').replace(/\/+$/, '') || raw_arg,
        rel_cleaned = cleaned.replace(/^\.\//, ''),
        abs_arg = resolve(cwd, raw_arg),
        real_arg = realDir(abs_arg)

      let matched =
        by_name_map.get(cleaned) ??
        by_dir_map.get(real_arg) ??
        by_dir_map.get(abs_arg)

      if (!matched && rel_cleaned !== '..') {
        const ws_abs = resolve(ws_root, rel_cleaned),
          ws_real = realDir(ws_abs)
        matched = by_dir_map.get(ws_real) ?? by_dir_map.get(ws_abs)
      }

      if (!matched) {
        const short_li = by_short_map.get(cleaned)
        if (short_li?.length === 1) {
          matched = short_li[0]
        } else if (short_li?.length > 1) {
          errExit(
            `模块短名存在歧义 (${raw_arg}): ` +
              short_li.map((pkg) => pkg.name).join(', ')
          )
        }
      }

      if (!matched) {
        const base_li = by_base_map.get(cleaned)
        if (base_li?.length === 1) {
          matched = base_li[0]
        } else if (base_li?.length > 1) {
          errExit(
            `模块目录名存在歧义 (${raw_arg}): ` +
              base_li.map((pkg) => pkg.name).join(', ')
          )
        }
      }

      if (matched) {
        explicit_set.add(matched.name)
      } else {
        missing_li.push(raw_arg)
      }
    }

    if (missing_li.length > 0) {
      errExit('未找到工作区模块: ' + missing_li.join(', '))
    }

    const scope_set = new Set(explicit_set),
      queue_li = [...explicit_set]
    while (queue_li.length > 0) {
      for (const { name: dep_name } of by_name_map.get(queue_li.shift())
        ?.dep_li ?? []) {
        if (!by_name_map.has(dep_name) || scope_set.has(dep_name)) continue
        scope_set.add(dep_name)
        queue_li.push(dep_name)
      }
    }

    return [all_pkg_li.filter((pkg) => scope_set.has(pkg.name)), explicit_set]
  }

export default selectionClosure
