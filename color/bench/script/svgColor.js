import renderPairChart from '../../../tool/svg/pairChart.js'

const COLOR_CFG = [
    'spColor',
    'MoonBit · @anydb/api/color vs C libwebp 1.6.0',
    'Native (NEON / AVX2) & Wasm-GC Throughput (GB/s · Longer Bar = Faster)',
    'GEOMEAN VS C REF',
    [
      ['@color', '#059669', '#047857'],
      ['C libwebp 1.6.0', '#64748b', '#475569']
    ],
    'ARM64 NEON & x86_64 AVX2/AVX-512 vs libwebp 1.6.0 · exact BT.601 RGB/RGBA <-> YUV420'
  ],
  svgColor = (host_li) => renderPairChart(COLOR_CFG, host_li, true)

export default svgColor
