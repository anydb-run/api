import commentStrip from './commentStrip.js'

const STR_RE = /"((?:[^"\\]|\\.)*)"/g,
  unescapeStr = (raw) => {
    try {
      return JSON.parse(`"${raw}"`)
    } catch {
      return raw
    }
  },
  strField = (clean, key) => {
    const re = new RegExp(`^\\s*${key}\\s*=\\s*"((?:[^"\\\\]|\\\\.)*)"`, 'm'),
      m = clean.match(re)
    return m ? unescapeStr(m[1]) : ''
  },
  boolField = (clean, key) => {
    const re = new RegExp(`^\\s*${key}\\s*=\\s*(true|false)\\b`, 'm'),
      m = clean.match(re)
    return m ? m[1] === 'true' : false
  },
  strArrayField = (clean, key) => {
    const re = new RegExp(`^\\s*${key}\\s*=\\s*\\[([\\s\\S]*?)\\]`, 'm'),
      m = clean.match(re)
    if (!m) return []
    const out = []
    for (const item of m[1].matchAll(STR_RE)) {
      out.push(unescapeStr(item[1]))
    }
    return out
  },
  depSpecParse = (raw) => {
    const at = raw.lastIndexOf('@')
    if (at > 0) {
      return {
        name: raw.slice(0, at),
        ver: raw.slice(at + 1),
        path: null
      }
    }
    return { name: raw, ver: '', path: null }
  },
  importBlockParse = (clean) => {
    const m = clean.match(/^\s*import\s*\{([\s\S]*?)\}/m)
    if (!m) return []
    const dep_li = []
    for (const item of m[1].matchAll(STR_RE)) {
      const val = unescapeStr(item[1]).trim()
      if (val) dep_li.push(depSpecParse(val))
    }
    return dep_li
  },
  jsonParse = (text) => {
    const data = JSON.parse(text),
      dep_li = []
    if (data.deps && typeof data.deps === 'object') {
      for (const [name, spec] of Object.entries(data.deps)) {
        if (typeof spec === 'string') {
          dep_li.push({ name, ver: spec, path: null })
        } else if (spec && typeof spec === 'object') {
          dep_li.push({
            name,
            ver: typeof spec.version === 'string' ? spec.version : '',
            path: typeof spec.path === 'string' ? spec.path : null
          })
        }
      }
    }
    return {
      format: 'json',
      name: data.name ?? '',
      version: data.version ?? '0.1.0',
      is_private: Boolean(data.private),
      readme: data.readme ?? '',
      repository: data.repository ?? '',
      license: data.license ?? '',
      description: data.description ?? '',
      source: data.source ?? '',
      preferred_target: data['preferred-target'] ?? data.preferred_target ?? '',
      supported_targets:
        data['supported-targets'] ?? data.supported_targets ?? '',
      warnings: data['warn-list'] ?? data.warnings ?? '',
      keywords: Array.isArray(data.keywords) ? data.keywords.map(String) : [],
      dep_li
    }
  },
  moonModParse = (text, is_json = false) => {
    if (is_json) return jsonParse(text)
    const clean = commentStrip(text)
    return {
      format: 'mod',
      name: strField(clean, 'name'),
      version: strField(clean, 'version') || '0.1.0',
      is_private: boolField(clean, 'private'),
      readme: strField(clean, 'readme'),
      repository: strField(clean, 'repository'),
      license: strField(clean, 'license'),
      description: strField(clean, 'description'),
      source: strField(clean, 'source'),
      preferred_target: strField(clean, 'preferred_target'),
      supported_targets: strField(clean, 'supported_targets'),
      warnings: strField(clean, 'warnings'),
      keywords: strArrayField(clean, 'keywords'),
      dep_li: importBlockParse(clean)
    }
  }

export default moonModParse
