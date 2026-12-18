import { existsSync, realpathSync } from 'node:fs'
import { dirname, join, relative, resolve } from 'node:path'
import errExit from '../errExit.js'
import moonModParse from '../manifest/moonModParse.js'
import moonWorkParse from '../manifest/moonWorkParse.js'

const realPath = (p) => (existsSync(p) ? realpathSync(p) : resolve(p)),
  findUp = (start_dir, file_li) => {
    let cur = realPath(start_dir)
    while (true) {
      for (const name of file_li) {
        if (existsSync(join(cur, name))) return cur
      }
      const parent = dirname(cur)
      if (parent === cur) return null
      cur = parent
    }
  },
  memberManifestPath = (dir) => {
    const mod = join(dir, 'moon.mod'),
      json = join(dir, 'moon.mod.json')
    if (existsSync(mod)) return [mod, false]
    if (existsSync(json)) return [json, true]
    return [null, false]
  },
  isSubDir = (parent_dir, child_dir) => {
    const rel = relative(parent_dir, child_dir).replaceAll('\\', '/')
    return Boolean(rel && rel !== '.' && !rel.startsWith('../'))
  },
  workspaceMetaLoad = async (cwd) => {
    const repo_fallback = resolve(import.meta.dirname, '../../../..'),
      work_root = findUp(cwd, ['moon.work']),
      mod_root = work_root ? null : findUp(cwd, ['moon.mod', 'moon.mod.json']),
      ws_root =
        work_root ??
        mod_root ??
        (existsSync(join(repo_fallback, 'moon.work')) ||
        existsSync(join(repo_fallback, 'moon.mod')) ||
        existsSync(join(repo_fallback, 'moon.mod.json'))
          ? repo_fallback
          : null)

    if (!ws_root) {
      errExit('未找到 moon.work 或 moon.mod / moon.mod.json: ' + cwd)
    }

    const has_work = existsSync(join(ws_root, 'moon.work')),
      member_rel_li = has_work
        ? moonWorkParse(await Bun.file(join(ws_root, 'moon.work')).text())
        : ['.'],
      raw_pkg_li = [],
      ws_member_set = new Set()

    for (const rel of member_rel_li) {
      const dir = realPath(resolve(ws_root, rel)),
        [manifest_path, is_json] = memberManifestPath(dir)
      if (!manifest_path) {
        errExit('工作区成员缺少 moon.mod 或 moon.mod.json: ' + dir)
      }
      const parsed = moonModParse(await Bun.file(manifest_path).text(), is_json)
      if (!parsed.name) {
        errExit('模块缺少 name 字段: ' + manifest_path)
      }
      ws_member_set.add(parsed.name)
      raw_pkg_li.push({
        name: parsed.name,
        version: parsed.version,
        is_private: parsed.is_private,
        supported_targets: parsed.supported_targets,
        manifest_path,
        dir,
        parsed,
        raw_dep_li: parsed.dep_li
      })
    }

    const all_pkg_li = raw_pkg_li.map((pkg) => {
      const nested_mod_dir_set = new Set()
      for (const other of raw_pkg_li) {
        if (other.dir !== pkg.dir && isSubDir(pkg.dir, other.dir)) {
          nested_mod_dir_set.add(other.dir)
        }
      }
      return {
        name: pkg.name,
        version: pkg.version,
        is_private: pkg.is_private,
        supported_targets: pkg.supported_targets,
        manifest_path: pkg.manifest_path,
        dir: pkg.dir,
        parsed: pkg.parsed,
        nested_mod_dir_set,
        dep_li: pkg.raw_dep_li
          .filter((dep) => ws_member_set.has(dep.name))
          .map((dep) => ({ name: dep.name, req: dep.ver }))
      }
    })

    return [ws_root, ws_member_set, all_pkg_li]
  }

export default workspaceMetaLoad
