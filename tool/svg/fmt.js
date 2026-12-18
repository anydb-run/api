const fmt2 = (n) => n.toFixed(2)

export const SANS_FONT =
    "-apple-system, BlinkMacSystemFont, 'Segoe UI', Roboto, 'Helvetica Neue', Arial, sans-serif",
  MONO_FONT =
    "ui-monospace, SFMono-Regular, Menlo, Monaco, Consolas, 'Liberation Mono', monospace",
  xmlEsc = (s) =>
    String(s)
      .replaceAll('&', '&amp;')
      .replaceAll('<', '&lt;')
      .replaceAll('>', '&gt;')
      .replaceAll('"', '&quot;'),
  fmt1 = (n) => n.toFixed(1),
  fmtX = (n) => fmt1(n) + 'x',
  fmtShare = (ratio) => fmt1(ratio * 100) + '%',
  fmtPct = (ratio) => {
    const pct = (ratio - 1) * 100
    return (pct >= 0 ? '+' : '') + fmt1(pct) + '%'
  },
  fmtOps = (us) => {
    const ops = 1e6 / us
    if (ops >= 1e6) return fmt2(ops / 1e6) + 'M ops/s'
    if (ops >= 1000) return fmt2(ops / 1000) + 'k ops/s'
    if (ops >= 100) return ops.toFixed(0) + ' ops/s'
    if (ops >= 10) return fmt1(ops) + ' ops/s'
    return fmt2(ops) + ' ops/s'
  },
  fmtByte = (n) => {
    if (n >= 1048576) return fmt2(n / 1048576) + ' MiB'
    if (n >= 1024) return fmt1(n / 1024) + ' KiB'
    return String(n) + ' B'
  },
  geomean = (val_li) =>
    Math.exp(val_li.reduce((acc, v) => acc + Math.log(v), 0) / val_li.length)
