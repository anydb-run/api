import badgeLineIs from './badgeLineIs.js'
import langLineIs from './langLineIs.js'

const NL = '\n',
  CRLF = '\r\n',
  EN_INCLUDE = '${ ./i18n/en/README.md }',
  INCLUDE_RE = /\$\{\s*\.\/i18n\/[^/}\s]+\/README\.md\s*\}/g,
  topBlankTrim = (line_li) => {
    const idx = line_li.findIndex((line) => line.trim() !== '')
    return idx === -1 ? [] : line_li.slice(idx)
  },
  mdtUpdate = (raw, badge_line, nav_line) => {
    const lines = raw.replaceAll(CRLF, NL).split(NL),
      first = lines[0] ?? '',
      rest = badgeLineIs(first) ? lines.slice(1) : lines,
      first_non_empty = rest.findIndex((line) => line.trim() !== ''),
      body_li = first_non_empty === -1 ? [] : rest.slice(first_non_empty),
      text = (body_li.length > 0 ? [badge_line, '', ...body_li] : [badge_line])
        .join(NL)
        .replace(INCLUDE_RE, EN_INCLUDE),
      with_include = text.includes(EN_INCLUDE)
        ? text
        : text + NL + NL + EN_INCLUDE,
      clean_li = topBlankTrim(
        with_include.split(NL).filter((line) => !langLineIs(line))
      )

    let result
    if (clean_li.length > 0 && badgeLineIs(clean_li[0])) {
      const badge = clean_li[0],
        content_li = topBlankTrim(clean_li.slice(1))
      result =
        content_li.length === 0
          ? badge + NL + NL + nav_line
          : [badge, '', nav_line, '', ...content_li].join(NL)
    } else if (clean_li.length > 0) {
      result = [nav_line, '', ...clean_li].join(NL)
    } else {
      result = nav_line
    }

    return result.replace(/\n*$/, NL)
  }

export default mdtUpdate
