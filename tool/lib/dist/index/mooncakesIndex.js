import fetchTimeout from './fetchTimeout.js'

const semverCmp = Bun.semver.order,
  API_BASE = (process.env.MOONCAKES_API_URL || 'https://mooncakes.io').replace(
    /\/+$/,
    ''
  ),
  mooncakesIndex = async (name, bust_cache = false) => {
    const base_url = `${API_BASE}/api/v0/manifest/${name}`
    let res
    try {
      res = await fetchTimeout(base_url, bust_cache)
    } catch {
      return [new Set(), null, null, [], false]
    }

    if (res.status === 404) {
      return [new Set(), null, null, [], true]
    }
    if (res.status !== 200) {
      return [new Set(), null, null, [], false]
    }

    let data
    try {
      data = await res.json()
    } catch {
      return [new Set(), null, null, [], false]
    }

    const raw_vers =
        Array.isArray(data.versions) && data.versions.length > 0
          ? data.versions
          : data.version
            ? [{ version: data.version, yanked: Boolean(data.yanked) }]
            : [],
      all_ver_set = new Set()

    let max_any_ver = null,
      max_active_ver = null

    for (const item of raw_vers) {
      const ver = item?.version
      if (!ver) continue
      all_ver_set.add(ver)
      if (!max_any_ver || semverCmp(ver, max_any_ver) > 0) {
        max_any_ver = ver
      }
      if (
        !item.yanked &&
        (!max_active_ver || semverCmp(ver, max_active_ver) > 0)
      ) {
        max_active_ver = ver
      }
    }

    let target_meta = data.metadata
    if (max_active_ver && data.version !== max_active_ver) {
      try {
        const active_res = await fetchTimeout(
          `${base_url}/${max_active_ver}`,
          bust_cache
        )
        if (active_res.status === 200) {
          const active_data = await active_res.json()
          if (active_data?.metadata) target_meta = active_data.metadata
        }
      } catch {
        // Fallback to default metadata from manifest endpoint
      }
    }

    const online_dep_li = Object.entries(target_meta?.deps ?? {}).map(
      ([dep_name, req]) => [dep_name, String(req)]
    )

    return [all_ver_set, max_any_ver, max_active_ver, online_dep_li, true]
  }

export default mooncakesIndex
