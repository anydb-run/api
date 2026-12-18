import commentStrip from './commentStrip.js'

const MEMBERS_RE = /\bmembers\s*=\s*\[([\s\S]*?)\]/,
  STR_RE = /"((?:[^"\\]|\\.)*)"/g,
  unescapeStr = (raw) => {
    try {
      return JSON.parse(`"${raw}"`)
    } catch {
      return raw
    }
  },
  moonWorkParse = (text) => {
    const clean = commentStrip(text),
      m = clean.match(MEMBERS_RE)
    if (!m) return []
    const member_li = []
    for (const item of m[1].matchAll(STR_RE)) {
      const val = unescapeStr(item[1]).trim()
      if (val) member_li.push(val)
    }
    return member_li
  }

export default moonWorkParse
