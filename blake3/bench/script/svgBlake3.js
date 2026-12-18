import renderPairChart from '../../../tool/svg/pairChart.js'

const BLAKE3_CFG = [
    'spBlake3',
    'MoonBit · @anydb/api/blake3 vs Rust blake3 1.8.9 & b3_tree',
    'Native (NEON / AVX-512) & Wasm-GC Throughput (GB/s · Longer Bar = Faster)',
    'GEOMEAN VS RUST',
    [
      ['@blake3', '#2563eb', '#1d4ed8'],
      ['Rust blake3 1.8.9', '#64748b', '#475569'],
      ['Rust b3_tree', '#059669', '#047857']
    ],
    'ARMv8 NEON (M2 Max) & x86_64 AVX-512F+BW (Ryzen AI Max+ 395) vs blake3 1.8.9 & b3_tree'
  ],
  svgBlake3 = (host_li) => renderPairChart(BLAKE3_CFG, host_li, true)

export default svgBlake3
