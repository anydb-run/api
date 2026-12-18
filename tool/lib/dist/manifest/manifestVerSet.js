const MOD_VER_RE = /^(\s*version\s*=\s*")([^"]*)(")/m,
  JSON_VER_RE = /("version"\s*:\s*")([^"]*)(")/,
  manifestVerSet = async (manifest_path, target_ver) => {
    const file = Bun.file(manifest_path),
      text = await file.text(),
      is_json = manifest_path.endsWith('.json'),
      re = is_json ? JSON_VER_RE : MOD_VER_RE
    if (!re.test(text)) return false
    const updated = text.replace(re, `$1${target_ver}$3`)
    if (updated === text) return false
    await Bun.write(manifest_path, updated)
    return true
  }

export default manifestVerSet
