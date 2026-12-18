import renderPairChart from '../../../tool/svg/pairChart.js'

const RAND_CFG = [
    'spRand',
    'MoonBit · @anydb/api/rand vs @random.Rand vs Rust fastrand',
    'Native & Wasm-GC Throughput (ops/s · Longer Bar = Faster)',
    'GEOMEAN SPEEDUP',
    [
      ['@rand.Rng', '#2563eb', '#1d4ed8'],
      ['@random.Rand', '#64748b', '#475569'],
      ['Rust fastrand', '#f59e0b', '#b45309']
    ],
    'ARM64 & x86_64 · 1 KiB FixedArray[UInt64] @ihash.Stream + Lemire range'
  ],
  svgRand = (host_li) => renderPairChart(RAND_CFG, host_li, false)

export default svgRand
