const FETCH_TIMEOUT_MS = 30_000,
  fetchTimeout = (url, bust_cache = false) => {
    const target_url = bust_cache
      ? `${url}${url.includes('?') ? '&' : '?'}_t=${Date.now()}`
      : url
    return fetch(target_url, {
      signal: AbortSignal.timeout(FETCH_TIMEOUT_MS),
      cache: bust_cache ? 'no-store' : 'default'
    })
  }

export default fetchTimeout
