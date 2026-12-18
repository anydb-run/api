const AUTO_UNPUBLISH_RE =
    /(^|[-_/])(bench|benches|benchmark|benchmarks|test|tests|demo|example|examples|compare)($|[-_])/i,
  pkgAutoUnpublish = (name, folder) => {
    const slash = name.indexOf('/'),
      short_name = slash === -1 ? name : name.slice(slash + 1)
    return AUTO_UNPUBLISH_RE.test(short_name) || AUTO_UNPUBLISH_RE.test(folder)
  }

export default pkgAutoUnpublish
