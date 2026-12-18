import renderPairChart from '../../../tool/svg/pairChart.js'

const IHASH_CFG = [
    'spIhash',
    'MoonBit · @anydb/api/ihash vs Rust ihash & @builtin.Hasher',
    'Native (Crypto AES / VAES) & Wasm-GC Throughput (GB/s · Longer Bar = Faster)',
    'GEOMEAN VS RUST',
    [
      ['@ihash', '#2563eb', '#1d4ed8'],
      ['Rust ihash 0.2.5', '#64748b', '#475569'],
      ['@builtin.Hasher', '#f59e0b', '#b45309']
    ],
    'ARMv8 Crypto (M2 Max) & x86_64 VAES (Ryzen AI Max+ 395) vs Rust ihash 0.2.5 & stdlib'
  ],
  svgIhash = (host_li) => renderPairChart(IHASH_CFG, host_li, true)

export default svgIhash
