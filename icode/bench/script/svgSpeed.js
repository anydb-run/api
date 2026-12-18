import {
  CARD_R,
  CARD_X,
  HEADER_Y,
  svgCardChrome,
  svgHead
} from '../../../tool/svg/chrome.js'
import {
  MONO_FONT,
  SANS_FONT,
  fmt1,
  fmtOps,
  fmtShare,
  fmtX,
  xmlEsc
} from '../../../tool/svg/fmt.js'
import {
  HOST_ARCH,
  HOST_NAME,
  HOST_ROWS,
  LIB_ICO,
  ROW_DE,
  ROW_ID,
  ROW_NOTE,
  ROW_SER
} from './data.js'
import { icoFoot, libSpecLi, speedGm } from './svgBase.js'

const CARD_GAP = 16,
  CARD_HEAD_H = 58,
  ROW_H = 68,
  LBL_W = 54,
  BAR_MAX_W = 140,
  COL_W = 314,
  COL_SPEC_LI = [
    ['SERIALIZE THROUGHPUT', ROW_SER, 198],
    ['DESERIALIZE THROUGHPUT', ROW_DE, 528]
  ],
  LIB_SPEC_LI = libSpecLi('spIco'),
  barWidth = (ops, max_ops) =>
    Math.max(4, Math.min(BAR_MAX_W, (ops / max_ops) * BAR_MAX_W)),
  hostPanel = (host, idx) => {
    const row_li = host[HOST_ROWS],
      card_h = CARD_HEAD_H + row_li.length * ROW_H + 10,
      card_y = HEADER_Y + idx * (card_h + CARD_GAP),
      [ser_pb_gm, de_pb_gm, ser_js_gm, de_js_gm] = speedGm(row_li),
      summary_txt =
        'vs protobuf: ' +
        fmtX(ser_pb_gm) +
        ' ser · ' +
        fmtX(de_pb_gm) +
        ' de | vs json: ' +
        fmtX(ser_js_gm) +
        ' ser · ' +
        fmtX(de_js_gm) +
        ' de',
      part_li = [
        ...svgCardChrome(
          card_y,
          card_h,
          host[HOST_NAME],
          host[HOST_ARCH],
          summary_txt
        ),
        '<text x="40" y="' +
          (card_y + 50) +
          '" font-family="' +
          SANS_FONT +
          '" font-size="8.5" font-weight="700" letter-spacing="0.06em" fill="#64748b">DATASET</text>',
        '<line x1="' +
          CARD_X +
          '" y1="' +
          (card_y + CARD_HEAD_H) +
          '" x2="' +
          CARD_R +
          '" y2="' +
          (card_y + CARD_HEAD_H) +
          '" stroke="#f1f5f9"/>'
      ]

    for (const [title, , col_x] of COL_SPEC_LI) {
      part_li.push(
        '<text x="' +
          col_x +
          '" y="' +
          (card_y + 50) +
          '" font-family="' +
          SANS_FONT +
          '" font-size="8.5" font-weight="700" letter-spacing="0.05em" fill="#64748b">' +
          title +
          '</text>'
      )
    }

    row_li.forEach((row, r_idx) => {
      const ry = card_y + CARD_HEAD_H + r_idx * ROW_H
      if (r_idx > 0) {
        part_li.push(
          '<line x1="40" y1="' +
            ry +
            '" x2="' +
            (CARD_R - 14) +
            '" y2="' +
            ry +
            '" stroke="#f1f5f9"/>'
        )
      }
      part_li.push(
        '<text x="40" y="' +
          (ry + 28) +
          '" font-family="' +
          SANS_FONT +
          '" font-size="11" font-weight="700" fill="#0f172a">' +
          xmlEsc(row[ROW_ID]) +
          '</text>',
        '<text x="40" y="' +
          (ry + 43) +
          '" font-family="' +
          SANS_FONT +
          '" font-size="8.5" fill="#64748b">' +
          xmlEsc(row[ROW_NOTE]) +
          '</text>'
      )

      for (const [, metric_key, col_x] of COL_SPEC_LI) {
        const val_li = row[metric_key],
          ico_us = val_li[LIB_ICO],
          max_ops = Math.max(...val_li.map((us) => 1e6 / us)),
          bar_x = col_x + LBL_W
        for (let l_idx = 0; l_idx < LIB_SPEC_LI.length; ++l_idx) {
          const [lib_key, lib_name, fill, label_col, num_col] =
              LIB_SPEC_LI[l_idx],
            us = val_li[lib_key],
            by = ry + 11 + l_idx * 17,
            w = barWidth(1e6 / us, max_ops),
            ratio_txt =
              lib_key === LIB_ICO ? '' : ' (' + fmtShare(ico_us / us) + ')'
          part_li.push(
            '<text x="' +
              (bar_x - 6) +
              '" y="' +
              (by + 8.5) +
              '" text-anchor="end" font-family="' +
              MONO_FONT +
              '" font-size="8.4" font-weight="' +
              (lib_key === LIB_ICO ? '700' : '500') +
              '" fill="' +
              label_col +
              '">' +
              lib_name +
              '</text>',
            '<rect x="' +
              bar_x +
              '" y="' +
              by +
              '" width="' +
              BAR_MAX_W +
              '" height="11" rx="2.5" fill="#f1f5f9"/>',
            '<rect x="' +
              bar_x +
              '" y="' +
              by +
              '" width="' +
              fmt1(w) +
              '" height="11" rx="2.5" fill="' +
              fill +
              '"/>',
            '<text x="' +
              (col_x + COL_W) +
              '" y="' +
              (by + 8.5) +
              '" text-anchor="end" font-family="' +
              MONO_FONT +
              '" font-size="8.4" font-weight="' +
              (lib_key === LIB_ICO ? '700' : '500') +
              '" fill="' +
              num_col +
              '">' +
              fmtOps(us) +
              ratio_txt +
              '</text>'
          )
        }
      }
    })

    return [part_li.join(''), card_y + card_h]
  },
  svgSpeed = (host_li) => {
    const all_rows = host_li.flatMap((h) => h[HOST_ROWS]),
      [pb_ser_gm, pb_de_gm, js_ser_gm, js_de_gm] = speedGm(all_rows),
      panel_li = host_li.map((h, i) => hostPanel(h, i)),
      last_y = panel_li[panel_li.length - 1][1],
      svg_h = last_y + 34,
      legend_y = last_y + 20,
      head = svgHead(
        svg_h,
        'spIco',
        'MoonBit · icode vs protobuf vs JSON · Throughput',
        'Native & Wasm-GC Throughput (ops/s) · Longer Bar = Faster · Linear Scale',
        '2-TARGET GEOMEAN SPEEDUP',
        'vs pb ' +
          fmtX(pb_ser_gm) +
          '/' +
          fmtX(pb_de_gm) +
          ' · vs json ' +
          fmtX(js_ser_gm) +
          '/' +
          fmtX(js_de_gm)
      ),
      foot = icoFoot(
        legend_y,
        'spIco',
        'moon run --release · linear scale (full-dataset ops/s)'
      )

    return head.join('') + panel_li.map((p) => p[0]).join('') + foot.join('')
  }

export default svgSpeed
