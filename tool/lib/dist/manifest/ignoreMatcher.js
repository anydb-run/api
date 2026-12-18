import { existsSync } from 'node:fs'
import { join, relative } from 'node:path'

const globToRegExp = (pattern, anchored) => {
    let re = '',
      i = 0
    while (i < pattern.length) {
      const ch = pattern[i]
      if (ch === '*') {
        if (pattern[i + 1] === '*') {
          const prev_slash = i === 0 || pattern[i - 1] === '/',
            next_slash = pattern[i + 2] === '/'
          if (prev_slash && next_slash) {
            re += '(?:.*/)?'
            i += 3
            continue
          }
          if (prev_slash && i + 2 === pattern.length) {
            re += '.*'
            i += 2
            continue
          }
          re += '.*'
          i += 2
          continue
        }
        re += '[^/]*'
        ++i
        continue
      }
      if (ch === '?') {
        re += '[^/]'
        ++i
        continue
      }
      if (ch === '[') {
        const close = pattern.indexOf(']', i + 1)
        if (close !== -1) {
          let cls = pattern.slice(i + 1, close)
          if (cls.startsWith('!')) cls = '^' + cls.slice(1)
          re += '[' + cls + ']'
          i = close + 1
          continue
        }
      }
      re += ch.replace(/[.+^${}()|\\]/g, '\\$&')
      ++i
    }
    return new RegExp(anchored ? '^' + re + '$' : '(?:^|/)' + re + '$')
  },
  parseRules = (text) => {
    const rule_li = []
    for (const raw_line of text.split(/\r?\n/)) {
      let line = raw_line.replace(/(?<!\\) +$/, '')
      if (!line) continue
      if (line.startsWith('#')) continue

      let negate = false
      if (line.startsWith('!')) {
        negate = true
        line = line.slice(1)
      }
      line = line.replace(/\\([#! ])/g, '$1')
      if (!line) continue

      let dir_only = false
      if (line.endsWith('/')) {
        dir_only = true
        line = line.replace(/\/+$/, '')
      }
      if (!line) continue

      let anchored = false
      if (line.startsWith('/')) {
        anchored = true
        line = line.slice(1)
      } else if (line.includes('/')) {
        anchored = true
      }
      if (!line) continue

      rule_li.push({
        negate,
        dir_only,
        re: globToRegExp(line, anchored)
      })
    }
    return rule_li
  }

export const ignoreMatcherLoad = async (dir_li) => {
  const source_li = []
  let has_negation = false

  for (const dir of dir_li) {
    if (!dir) continue
    for (const fname of ['.gitignore', '.moonignore']) {
      const file_path = join(dir, fname)
      if (!existsSync(file_path)) continue
      const rule_li = parseRules(await Bun.file(file_path).text())
      if (rule_li.some((r) => r.negate)) has_negation = true
      if (rule_li.length > 0) source_li.push({ base_dir: dir, rule_li })
    }
  }

  const isIgnored = (abs_path, is_dir) => {
    let ignored = false
    for (const { base_dir, rule_li } of source_li) {
      const rel = relative(base_dir, abs_path).replaceAll('\\', '/')
      if (!rel || rel === '..' || rel.startsWith('../')) continue
      for (const rule of rule_li) {
        if (rule.dir_only && !is_dir) continue
        if (rule.re.test(rel)) {
          ignored = !rule.negate
        }
      }
    }
    return ignored
  }

  return { isIgnored, has_negation }
}
