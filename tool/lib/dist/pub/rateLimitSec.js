import { RETRY_DELAY_SEC } from './pubConst.js'

const rateLimitSec = (output) => {
  const match_li = output.match(
    /(?:try again after|retry-after:?)\s+([A-Za-z]{3},\s*[^\n]+?\bGMT\b|\d+|[^\n]+?)(?:\s+(?:and|or)\b|\.(?:\s|$)|$)/i
  )
  if (match_li) {
    const raw = match_li[1].trim().replace(/\.$/, '')
    if (/^\d+$/.test(raw)) {
      const sec = parseInt(raw, 10)
      if (sec > 0) return sec + 2
    }
    const target = Date.parse(raw)
    if (!Number.isNaN(target)) {
      const diff_sec = Math.ceil((target - Date.now()) / 1000)
      if (diff_sec > 0) return diff_sec + 2
    }
  }
  return RETRY_DELAY_SEC
}

export default rateLimitSec
