import { svgFoot } from '../../../tool/svg/chrome.js'
import { geomean } from '../../../tool/svg/fmt.js'
import { LIB_ICO, LIB_JS, LIB_PB, ROW_DE, ROW_SER, SZ_BYTES } from './data.js'

export const speedGm = (row_li) => [
    geomean(row_li.map((r) => r[ROW_SER][LIB_PB] / r[ROW_SER][LIB_ICO])),
    geomean(row_li.map((r) => r[ROW_DE][LIB_PB] / r[ROW_DE][LIB_ICO])),
    geomean(row_li.map((r) => r[ROW_SER][LIB_JS] / r[ROW_SER][LIB_ICO])),
    geomean(row_li.map((r) => r[ROW_DE][LIB_JS] / r[ROW_DE][LIB_ICO]))
  ],
  sizeSav = (size_li) => [
    (1 -
      geomean(size_li.map((r) => r[SZ_BYTES][LIB_ICO] / r[SZ_BYTES][LIB_PB]))) *
      100,
    (1 -
      geomean(size_li.map((r) => r[SZ_BYTES][LIB_ICO] / r[SZ_BYTES][LIB_JS]))) *
      100
  ],
  libSpecLi = (grad_id) => [
    [LIB_ICO, 'icode', 'url(#' + grad_id + ')', '#1d4ed8', '#1d4ed8'],
    [LIB_PB, 'protobuf', '#f59e0b', '#b45309', '#b45309'],
    [LIB_JS, 'json', '#94a3b8', '#475569', '#64748b']
  ],
  icoFoot = (legend_y, grad_id, note) =>
    svgFoot(
      legend_y,
      [
        ['icode', 'url(#' + grad_id + ')', '#1d4ed8'],
        ['moonbitlang/protobuf', '#f59e0b', '#b45309'],
        ['core/json', '#94a3b8', '#475569']
      ],
      note
    )
