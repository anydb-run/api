import langLineIs from './langLineIs.js'

const BADGE_ITEM =
    '(?:!\\[[^\\]]*\\]\\([^)\\s]+\\)|\\[!\\[[^\\]]*\\]\\([^)\\s]+\\)\\]\\([^)\\s]+\\))',
  BADGE_RE = new RegExp('^' + BADGE_ITEM + '(?:\\s+' + BADGE_ITEM + ')*$'),
  badgeLineIs = (line) => {
    const trimmed = line.trim()
    return !!trimmed && !langLineIs(trimmed) && BADGE_RE.test(trimmed)
  }

export default badgeLineIs
