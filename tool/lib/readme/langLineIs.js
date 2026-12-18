const SVG_MARKER = '@i18n.site/svg',
  MDT_PREFIX = '<+',
  SVG_LINK_RE = /\[!\[[^\]]*\]\([^)\n]*@i18n\.site\/svg[^)\n]*\)\]\([^)\s]+\)/g,
  I18N_README_RE = /(?:^|[/(])i18n\/[^/)\s]+\/README\.md/,
  I18N_LINK_RE =
    /\[(?:!\[[^\]]*\]\([^)\n]*\)|[^\]]+)\]\((?:[^)\s]*\/)?i18n\/[^/)\s]+\/README\.md\)/g,
  SEP_RE = /[\s|·/•-]+/g,
  langLineIs = (line) => {
    const trimmed = line.trim()
    if (!trimmed || trimmed.startsWith(MDT_PREFIX)) return false
    if (trimmed.includes(SVG_MARKER)) {
      return trimmed.replace(SVG_LINK_RE, '').replace(SEP_RE, '') === ''
    }
    if (!I18N_README_RE.test(trimmed)) return false
    return trimmed.replace(I18N_LINK_RE, '').replace(SEP_RE, '') === ''
  }

export default langLineIs
