import renderPairChart from '../../../tool/svg/pairChart.js'

const BUF_CFG = [
    'spBuf',
    'MoonBit · @anydb/api/buf vs stdlib @buffer.Buffer',
    'Native & Wasm-GC Throughput (ops/s · Longer Bar = Faster)',
    'GEOMEAN SPEEDUP',
    [
      ['@buf.ByteBuf', '#1d4ed8', '#1d4ed8'],
      ['@buffer.Buffer', '#64748b', '#475569']
    ],
    'Apple M2 Max (ARM64) & AMD Ryzen AI Max+ 395 (x86_64) · zero-copy FixedArray[Byte]'
  ],
  svgBuf = (host_li) => renderPairChart(BUF_CFG, host_li, false)

export default svgBuf
