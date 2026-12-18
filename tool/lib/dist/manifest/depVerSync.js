import { WS_ALL_PKG_LI } from '../ws/wsIndex.js'

const escapeRe = (str) => str.replace(/[.*+?^${}()|[\]\\]/g, '\\$&'),
  depVerSync = async (ws_li, dep_name, new_ver) => {
    const changed_li = [],
      escaped = escapeRe(dep_name),
      mod_re = new RegExp(`("${escaped})(?:@[^"]*)?(")`, 'g')

    for (const pkg of ws_li[WS_ALL_PKG_LI]) {
      if (pkg.name === dep_name) continue
      const has_dep = pkg.dep_li.some((d) => d.name === dep_name)
      if (!has_dep) continue

      const file = Bun.file(pkg.manifest_path),
        text = await file.text()
      let updated = text

      if (pkg.manifest_path.endsWith('.json')) {
        const json_re = new RegExp(`("${escaped}"\\s*:\\s*")([^"]*)(")`, 'g')
        updated = text.replace(json_re, `$1${new_ver}$3`)
      } else {
        const import_m = text.match(/^(\s*import\s*\{)([\s\S]*?)(\})/m)
        if (import_m) {
          const next_body = import_m[2].replace(mod_re, `$1@${new_ver}$2`)
          if (next_body !== import_m[2]) {
            updated =
              text.slice(0, import_m.index) +
              import_m[1] +
              next_body +
              import_m[3] +
              text.slice(import_m.index + import_m[0].length)
          }
        }
      }

      if (updated !== text) {
        await Bun.write(pkg.manifest_path, updated)
        changed_li.push(pkg.manifest_path)
      }
    }

    return changed_li
  }

export default depVerSync
