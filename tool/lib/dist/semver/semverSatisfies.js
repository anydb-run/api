const semverSatisfies = (req, ver) => {
  if (!req || !ver) return false
  const part_li = req.split(',').map((seg) => seg.trim())
  if (part_li.some((part) => !part)) return false
  const range = part_li
    .map((part) => {
      const bare = part.split(/[-+]/)[0]
      return /^\d/.test(part) && !/[*xX]/.test(bare)
        ? '^' + part
        : part.replace(/\s+/g, '')
    })
    .join(' ')
  return Bun.semver.satisfies(ver, range)
}

export default semverSatisfies
