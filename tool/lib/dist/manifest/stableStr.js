const normVal = (val) => {
    if (Array.isArray(val)) return val.map(normVal)
    if (val && typeof val === 'object') {
      const out = {}
      for (const key of Object.keys(val).sort()) {
        if (val[key] !== undefined) out[key] = normVal(val[key])
      }
      return out
    }
    return val
  },
  stableStr = (obj) => JSON.stringify(normVal(obj))

export default stableStr
