import { BUMP_MAJOR, BUMP_MINOR } from './bumpConst.js'

const semverBump = (ver, bump_mode) => {
  const part_li = ver
    .split('-')[0]
    .split('+')[0]
    .split('.')
    .map((seg) => parseInt(seg, 10) || 0)
  let [maj = 0, min = 0, pat = 0] = part_li
  if (bump_mode === BUMP_MAJOR) {
    ++maj
    min = 0
    pat = 0
  } else if (bump_mode === BUMP_MINOR) {
    ++min
    pat = 0
  } else {
    ++pat
  }
  return `${maj}.${min}.${pat}`
}

export default semverBump
