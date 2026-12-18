import {
  CARD_R,
  HEADER_Y,
  svgBar,
  svgCardChrome,
  svgFoot,
  svgHead
} from './chrome.js'
import {
  MONO_FONT,
  SANS_FONT,
  fmt1,
  fmtOps,
  fmtX,
  geomean,
  xmlEsc
} from './fmt.js'

const CFG_GRAD = 0,
  CFG_TITLE = 1,
  CFG_SUBTITLE = 2,
  CFG_KPI_LBL = 3,
  CFG_LIBS = 4,
  CFG_FOOT = 5,
  LIB_NAME = 0,
  LIB_FILL = 1,
  LIB_TXT_COL = 2,
  HOST_TITLE = 0,
  HOST_ARCH = 1,
  HOST_ROWS = 2,
  HOST_KPI_TAG = 3,
  ROW_NAME = 0,
  ROW_NOTE = 1,
  ROW_US_LI = 2,
  ROW_BYTES = 3,
  CARD_GAP = 16,
  CARD_HEAD_H = 52,
  BAR_X = 304,
  BAR_MAX_W = 352,
  fmtGbps = (bytes, us) => {
    const gbps = bytes / (us * 1000)
    if (gbps >= 10) return gbps.toFixed(1) + ' GB/s'
    if (gbps >= 1) return gbps.toFixed(2) + ' GB/s'
    return (gbps * 1000).toFixed(0) + ' MB/s'
  },
  fmtVal = (us, bytes, show_gbps) =>
    show_gbps ? fmtGbps(bytes, us) : fmtOps(us),
  fmtRatio = (r) => (r >= 10 ? fmt1(r) : r.toFixed(2)) + 'x',
  calcGm = (row_li, ref_idx) => {
    const ratio_li = []
    for (const r of row_li) {
      const ours = r[ROW_US_LI][0],
        other = r[ROW_US_LI][ref_idx]
      if (ours > 0 && other > 0) ratio_li.push(other / ours)
    }
    return ratio_li.length > 0 ? geomean(ratio_li) : null
  },
  renderPairChart = (cfg, host_li, show_gbps = false) => {
    const lib_li = cfg[CFG_LIBS],
      n_libs = lib_li.length,
      part_li = [],
      nat_gm = calcGm(host_li[0][HOST_ROWS], 1),
      wasm_gm = host_li.length > 1 ? calcGm(host_li[1][HOST_ROWS], 1) : 1
    let cur_y = HEADER_Y
    for (const host of host_li) {
      const row_li = host[HOST_ROWS],
        row_active_li = row_li.map((r) => {
          const us_li = r[ROW_US_LI],
            out = []
          for (let k = 0; k < n_libs; k += 1) {
            if (us_li[k] !== null && us_li[k] !== undefined) out.push(k)
          }
          return out
        }),
        row_h_li = row_active_li.map((a) => Math.max(46, 16 + a.length * 14)),
        body_h = row_h_li.reduce((a, b) => a + b, 0),
        card_h = CARD_HEAD_H + body_h + 8,
        summary_parts = []
      for (let k = 1; k < n_libs; k += 1) {
        const gm = calcGm(row_li, k)
        if (gm !== null) {
          summary_parts.push('vs ' + lib_li[k][LIB_NAME] + ' ' + fmtX(gm))
        }
      }
      part_li.push(
        ...svgCardChrome(
          cur_y,
          card_h,
          host[HOST_TITLE],
          host[HOST_ARCH],
          'geomean ' + summary_parts.join(' · ')
        ),
        '<line x1="24" y1="' +
          (cur_y + CARD_HEAD_H) +
          '" x2="' +
          CARD_R +
          '" y2="' +
          (cur_y + CARD_HEAD_H) +
          '" stroke="#f1f5f9"/>'
      )
      let ry = cur_y + CARD_HEAD_H
      row_li.forEach((row, r_idx) => {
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
        const row_h = row_h_li[r_idx],
          active_li = row_active_li[r_idx],
          us_li = row[ROW_US_LI],
          bytes = row[ROW_BYTES] || 0,
          tps_li = us_li.filter((v) => v !== null && v > 0).map((v) => 1e6 / v),
          max_tps = tps_li.length > 0 ? Math.max(...tps_li) : 1,
          min_tps = tps_li.length > 0 ? Math.min(...tps_li) : 1,
          use_log = max_tps / min_tps >= 12,
          span = use_log ? Math.log10(max_tps / min_tps) + 0.35 : 1
        part_li.push(
          '<text x="40" y="' +
            (ry + Math.round(row_h * 0.44)) +
            '" font-family="' +
            SANS_FONT +
            '" font-size="11" font-weight="700" fill="#0f172a">' +
            xmlEsc(row[ROW_NAME]) +
            '</text>',
          '<text x="40" y="' +
            (ry + Math.round(row_h * 0.44) + 14) +
            '" font-family="' +
            SANS_FONT +
            '" font-size="8.4" fill="#64748b">' +
            xmlEsc(row[ROW_NOTE]) +
            '</text>'
        )
        active_li.forEach((l_idx, a_idx) => {
          const lib = lib_li[l_idx],
            [lname, fill, tcol] = lib,
            us = us_li[l_idx],
            by = ry + 9 + a_idx * 14,
            w =
              us > 0
                ? use_log
                  ? Math.max(
                      10,
                      ((Math.log10(1e6 / us / min_tps) + 0.35) / span) *
                        BAR_MAX_W
                    )
                  : Math.max(10, (1e6 / us / max_tps) * BAR_MAX_W)
                : 0,
            val_txt =
              us > 0
                ? fmtVal(us, bytes, show_gbps) +
                  (l_idx === 0 ? '' : ' (' + fmtRatio(us_li[0] / us) + ')')
                : 'n/a'
          part_li.push(
            '<text x="' +
              (BAR_X - 8) +
              '" y="' +
              (by + 8) +
              '" text-anchor="end" font-family="' +
              MONO_FONT +
              '" font-size="8.4" font-weight="' +
              (l_idx === 0 ? '700' : '500') +
              '" fill="' +
              tcol +
              '">' +
              xmlEsc(lname) +
              '</text>'
          )
          if (us > 0) {
            const bar_fill = l_idx === 0 ? 'url(#' + cfg[CFG_GRAD] + ')' : fill
            part_li.push(
              ...svgBar(BAR_X, by, BAR_MAX_W, w, 9.5, 2.5, bar_fill),
              '<text x="' +
                (CARD_R - 14) +
                '" y="' +
                (by + 8) +
                '" text-anchor="end" font-family="' +
                MONO_FONT +
                '" font-size="8.4" font-weight="' +
                (l_idx === 0 ? '700' : '500') +
                '" fill="' +
                tcol +
                '">' +
                xmlEsc(val_txt) +
                '</text>'
            )
          } else {
            part_li.push(
              '<rect x="' +
                BAR_X +
                '" y="' +
                by +
                '" width="' +
                BAR_MAX_W +
                '" height="9.5" rx="2.5" fill="#f8fafc" stroke="#e2e8f0" stroke-dasharray="3,2"/>',
              '<text x="' +
                (CARD_R - 14) +
                '" y="' +
                (by + 8) +
                '" text-anchor="end" font-family="' +
                MONO_FONT +
                '" font-size="8.2" fill="#94a3b8">n/a</text>'
            )
          }
        })
        ry += row_h
      })
      cur_y += card_h + CARD_GAP
    }
    const last_y = cur_y - CARD_GAP,
      svg_h = last_y + 34,
      legend_y = last_y + 20,
      tag_parts = []
    for (const host of host_li) {
      if (host[HOST_KPI_TAG]) {
        const gm = calcGm(host[HOST_ROWS], 1)
        if (gm !== null) tag_parts.push(host[HOST_KPI_TAG] + ' ' + fmtX(gm))
      }
    }
    const kpi_val =
        tag_parts.length > 0
          ? tag_parts.join(' · ')
          : 'Nat ' +
            fmtX(nat_gm ?? 1) +
            (host_li.length > 1 ? ' · Wasm ' + fmtX(wasm_gm ?? 1) : ''),
      head = svgHead(
        svg_h,
        cfg[CFG_GRAD],
        cfg[CFG_TITLE],
        cfg[CFG_SUBTITLE],
        cfg[CFG_KPI_LBL],
        kpi_val
      ),
      foot = svgFoot(
        legend_y,
        lib_li.map((l, idx) => [
          l[LIB_NAME],
          idx === 0 ? 'url(#' + cfg[CFG_GRAD] + ')' : l[LIB_FILL],
          l[LIB_TXT_COL]
        ]),
        cfg[CFG_FOOT]
      )
    return head.join('') + part_li.join('') + foot.join('')
  }

export default renderPairChart
