import {
  HOST_ARCH,
  HOST_NAME,
  HOST_ROWS,
  LIB_ICO,
  LIB_JS,
  LIB_PB,
  ROW_DE,
  ROW_ID,
  ROW_NOTE,
  ROW_SER,
  SZ_BYTES,
  SZ_FNV64,
  SZ_ID,
  SZ_NOTE
} from './data.js'
import { fmt1, fmtByte, fmtOps, fmtX } from '../../../tool/svg/fmt.js'
import { sizeSav, speedGm } from './svgBase.js'

const OVERVIEW_LINK_RE = /!\[[^\]]*\]\(([^)]+)\)/g,
  zhNote = (id, fallback) => {
    switch (id) {
      case 'log':
        return '1 万条结构化日志'
      case 'mesh':
        return '2.5 万个 3D 三角形'
      case 'minecraft_savedata':
        return '500 个嵌套玩家档案'
      case 'mk48':
        return '1 千条实体更新'
      default:
        return fallback
    }
  },
  hostLines = (host) => {
    const row_li = host[HOST_ROWS],
      [ser_pb, de_pb, ser_js, de_js] = speedGm(row_li),
      out = [
        '### ' + host[HOST_NAME] + '（' + host[HOST_ARCH] + '）',
        '',
        '- 相对 `moonbitlang/protobuf` 几何平均吞吐提升：序列化 ' +
          fmtX(ser_pb) +
          '，反序列化 ' +
          fmtX(de_pb),
        '- 相对 `core/json` 几何平均吞吐提升：序列化 ' +
          fmtX(ser_js) +
          '，反序列化 ' +
          fmtX(de_js),
        ''
      ]
    for (const r of row_li) {
      const s = r[ROW_SER],
        d = r[ROW_DE]
      out.push(
        '- `' +
          r[ROW_ID] +
          '`（' +
          zhNote(r[ROW_ID], r[ROW_NOTE]) +
          '）：序列化吞吐 `icode` ' +
          fmtOps(s[LIB_ICO]) +
          ' / `protobuf` ' +
          fmtOps(s[LIB_PB]) +
          ' / `json` ' +
          fmtOps(s[LIB_JS]) +
          '；反序列化吞吐 `icode` ' +
          fmtOps(d[LIB_ICO]) +
          ' / `protobuf` ' +
          fmtOps(d[LIB_PB]) +
          ' / `json` ' +
          fmtOps(d[LIB_JS])
      )
    }
    out.push('')
    return out
  },
  sizeLines = (size_li) => {
    const out = ['### 编码体积与确定性摘要', '']
    for (const r of size_li) {
      const b = r[SZ_BYTES],
        vs_pb = (1 - b[LIB_ICO] / b[LIB_PB]) * 100,
        vs_js = (1 - b[LIB_ICO] / b[LIB_JS]) * 100
      out.push(
        '- `' +
          r[SZ_ID] +
          '`（' +
          zhNote(r[SZ_ID], r[SZ_NOTE]) +
          '）：`icode` ' +
          fmtByte(b[LIB_ICO]) +
          '（' +
          b[LIB_ICO] +
          ' B，fnv64 `' +
          r[SZ_FNV64] +
          '`），`protobuf` ' +
          fmtByte(b[LIB_PB]) +
          '（节省 ' +
          fmt1(vs_pb) +
          '%），`json` ' +
          fmtByte(b[LIB_JS]) +
          '（节省 ' +
          fmt1(vs_js) +
          '%）'
      )
    }
    out.push('')
    return out
  },
  benchMd = (host_li, size_li, speed_url, size_url) => {
    const all_rows = host_li.flatMap((h) => h[HOST_ROWS]),
      [pb_ser_gm, pb_de_gm, js_ser_gm, js_de_gm] = speedGm(all_rows),
      [pb_sav, js_sav] = sizeSav(size_li),
      img_li =
        speed_url && size_url
          ? [
              '',
              '![MoonBit 序列化与反序列化吞吐对比（Native 与 Wasm-GC）](' +
                speed_url +
                ')',
              '',
              '![MoonBit 编码体积对比（icode、moonbitlang/protobuf、JSON）](' +
                size_url +
                ')'
            ]
          : [],
      line_li = [
        '基于 [rust_serialization_benchmark](https://github.com/djkoloski/rust_serialization_benchmark) 的四组数据集（`log`、`mesh`、`minecraft_savedata`、`mk48`），在 Native（Apple M2 Max）与 Wasm-GC（moonrun release）下，将 `icode` 与官方 `moonbitlang/protobuf` 及标准库 `@json` 对比：',
        '',
        '- 相对 `moonbitlang/protobuf`：双目标序列化几何平均吞吐提升 ' +
          fmtX(pb_ser_gm) +
          '，反序列化提升 ' +
          fmtX(pb_de_gm) +
          '，原始体积减小 ' +
          fmt1(pb_sav) +
          '%',
        '- 相对 `core/json`：双目标序列化几何平均吞吐提升 ' +
          fmtX(js_ser_gm) +
          '，反序列化提升 ' +
          fmtX(js_de_gm) +
          '，原始体积减小 ' +
          fmt1(js_sav) +
          '%',
        ...img_li,
        ''
      ]
    for (const h of host_li) {
      line_li.push(...hostLines(h))
    }
    line_li.push(...sizeLines(size_li))
    return line_li.join('\n')
  },
  existingUrlLi = (txt) => {
    const out = []
    for (const m of txt.matchAll(OVERVIEW_LINK_RE)) {
      out.push(m[1])
    }
    return out
  }

export { benchMd, existingUrlLi }
