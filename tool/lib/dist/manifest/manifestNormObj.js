const manifestNormObj = (parsed, ws_member_set) => {
  const deps = {}
  for (const dep of [...(parsed.dep_li ?? [])].sort((a, b) =>
    a.name < b.name ? -1 : a.name > b.name ? 1 : 0
  )) {
    deps[dep.name] = ws_member_set.has(dep.name) ? null : dep.ver || ''
  }

  const out = {
    name: parsed.name || '',
    deps
  }

  if (parsed.is_private) out.is_private = true
  if (parsed.readme) out.readme = parsed.readme
  if (parsed.repository) out.repository = parsed.repository
  if (parsed.license) out.license = parsed.license
  if (parsed.description) out.description = parsed.description
  if (parsed.source) out.source = parsed.source
  if (parsed.preferred_target) out.preferred_target = parsed.preferred_target
  if (parsed.supported_targets) {
    out.supported_targets = parsed.supported_targets
  }
  if (parsed.warnings) out.warnings = parsed.warnings
  if (parsed.keywords?.length > 0) out.keywords = [...parsed.keywords]

  return out
}

export default manifestNormObj
