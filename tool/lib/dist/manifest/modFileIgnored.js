import { basename } from 'node:path'

const IGNORED_FILE_SET = new Set([
    '.dist.hash',
    '.gitignore',
    '.moonignore',
    'AGENTS.md',
    'CLAUDE.md',
    'bisect.coverage',
    'moon.mod',
    'moon.mod.json'
  ]),
  modFileIgnored = (rel) => {
    if (!rel) return true
    const clean = rel.replace(/^\.\//, ''),
      base = basename(clean)
    if (IGNORED_FILE_SET.has(clean) || IGNORED_FILE_SET.has(base)) return true
    if (clean.endsWith('.mdt') || clean.endsWith('.coverage')) return true
    if (
      clean === 'i18n' ||
      clean.startsWith('i18n/') ||
      clean.includes('/i18n/')
    ) {
      return true
    }
    return false
  }

export default modFileIgnored
