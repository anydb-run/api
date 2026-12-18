import mooncakesIndex from './mooncakesIndex.js'

const INDEX_POLL_SEC = 3,
  INDEX_POLL_MAX_SEC = 60,
  indexSyncWait = async (name, version) => {
    const start = Date.now()
    while (true) {
      const [ver_set] = await mooncakesIndex(name, true)
      if (
        ver_set.has(version) ||
        (Date.now() - start) / 1000 >= INDEX_POLL_MAX_SEC
      ) {
        return
      }
      await Bun.sleep(INDEX_POLL_SEC * 1000)
    }
  }

export default indexSyncWait
