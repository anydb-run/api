import {
  CARD_R,
  CARD_X,
  HEADER_Y,
  svgBar,
  svgCardChrome,
  svgFoot,
  svgHead
} from '../../../tool/svg/chrome.js'
import {
  MONO_FONT,
  SANS_FONT,
  fmt1,
  fmtOps,
  fmtX,
  geomean,
  xmlEsc
} from '../../../tool/svg/fmt.js'
import {
  HOST_ARCH,
  HOST_NAME,
  HOST_ROWS,
  LIB_C,
  LIB_MI,
  LIB_MZ,
  LIB_WEBP,
  LIB_WW,
  ROW_DEC,
  ROW_ENC,
  ROW_ENC_NOTE,
  ROW_ID,
  ROW_NOTE
} from './data.js'

const CARD_GAP = 16,
  CARD_HEAD_H = 56,
  BAR_H = 9.5,
  BAR_STEP = 14,
  LBL_W = 66,
  BAR_MAX_W = 116,
  COL_W = 330,
  COL_SPEC_LI = [
    ['ENCODE THROUGHPUT (OPS/S · LONGER = FASTER)', ROW_ENC, 180],
    ['DECODE THROUGHPUT (OPS/S · LONGER = FASTER)', ROW_DEC, 522]
  ],
  fmtRatio = (r) => (r >= 10 ? fmt1(r) : r.toFixed(2)) + 'x',
  LIB_SPEC_LI = [
    [LIB_WEBP, '@webp', 'url(#spWebp)', '#1d4ed8', '#1d4ed8'],
    [LIB_MI, 'moonimage', '#f59e0b', '#b45309', '#b45309'],
    [LIB_MZ, 'mizchi/img', '#a855f7', '#7e22ce', '#7e22ce'],
    [LIB_WW, 'moon-webp', '#10b981', '#047857', '#047857'],
    [LIB_C, 'libwebp 1.6', '#64748b', '#475569', '#64748b']
  ],
  activeLibLi = (row, is_native) => {
    const enc = row[ROW_ENC],
      dec = row[ROW_DEC],
      note_li = row[ROW_ENC_NOTE],
      out_li = []
    for (const spec of LIB_SPEC_LI) {
      const k = spec[0]
      if (!is_native && k === LIB_C) continue
      if (enc[k] > 0 || dec[k] > 0 || note_li[k]) {
        out_li.push(spec)
      }
    }
    return out_li
  },
  logBarW = (us, min_fps, max_fps) => {
    const fps = 1e6 / us,
      span = Math.log10(max_fps / min_fps) + 0.45,
      pos = (Math.log10(fps / min_fps) + 0.45) / span
    return Math.max(8, Math.min(BAR_MAX_W, pos * BAR_MAX_W))
  },
  hostGmSummary = (row_li, lib_key, field_key) => {
    const ratio_li = []
    for (const row of row_li) {
      const v_ours = row[field_key][LIB_WEBP],
        v_other = row[field_key][lib_key]
      if (v_ours > 0 && v_other > 0) {
        ratio_li.push(v_other / v_ours)
      }
    }
    return ratio_li.length > 0 ? geomean(ratio_li) : 1
  },
  hostPanel = (host, card_y) => {
    const is_native = host[HOST_NAME].startsWith('Native'),
      row_li = host[HOST_ROWS],
      row_lib_li = row_li.map((r) => activeLibLi(r, is_native)),
      row_h_li = row_lib_li.map((s) => Math.max(60, 18 + s.length * BAR_STEP)),
      body_h = row_h_li.reduce((a, b) => a + b, 0),
      card_h = CARD_HEAD_H + body_h + 10,
      mi_e = hostGmSummary(row_li, LIB_MI, ROW_ENC),
      mz_e = hostGmSummary(row_li, LIB_MZ, ROW_ENC),
      c_e = is_native ? hostGmSummary(row_li, LIB_C, ROW_ENC) : 0,
      summary_txt =
        'geomean encode speedup · vs moonimage ' +
        fmtX(mi_e) +
        ' · vs mizchi ' +
        fmtX(mz_e) +
        (is_native ? ' · vs libwebp ' + fmtX(c_e) : ''),
      part_li = [
        ...svgCardChrome(
          card_y,
          card_h,
          host[HOST_NAME],
          host[HOST_ARCH],
          summary_txt
        ),
        '<text x="40" y="' +
          (card_y + 48) +
          '" font-family="' +
          SANS_FONT +
          '" font-size="8.5" font-weight="700" letter-spacing="0.06em" fill="#64748b">WORKLOAD</text>',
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
          (card_y + 48) +
          '" font-family="' +
          SANS_FONT +
          '" font-size="8.3" font-weight="700" letter-spacing="0.04em" fill="#64748b">' +
          title +
          '</text>'
      )
    }

    let ry = card_y + CARD_HEAD_H
    row_li.forEach((row, r_idx) => {
      const rh = row_h_li[r_idx],
        spec_li = row_lib_li[r_idx],
        note_li = row[ROW_ENC_NOTE]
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
          (ry + Math.round(rh * 0.44)) +
          '" font-family="' +
          SANS_FONT +
          '" font-size="11" font-weight="700" fill="#0f172a">' +
          xmlEsc(row[ROW_ID]) +
          '</text>',
        '<text x="40" y="' +
          (ry + Math.round(rh * 0.44) + 14) +
          '" font-family="' +
          SANS_FONT +
          '" font-size="8.4" fill="#64748b">' +
          xmlEsc(row[ROW_NOTE]) +
          '</text>'
      )

      for (const [, metric_key, col_x] of COL_SPEC_LI) {
        const val_li = row[metric_key],
          ours_us = val_li[LIB_WEBP],
          fps_li = spec_li
            .map((s) => val_li[s[0]])
            .filter((v) => v > 0)
            .map((v) => 1e6 / v),
          min_fps = fps_li.length > 0 ? Math.min(...fps_li) : 1,
          max_fps = fps_li.length > 0 ? Math.max(...fps_li) : 1,
          bar_x = col_x + LBL_W
        spec_li.forEach((spec, s_idx) => {
          const [lib_key, lib_name, fill, label_col, num_col] = spec,
            us = val_li[lib_key],
            by = ry + 9 + s_idx * BAR_STEP,
            tag = note_li[lib_key],
            lbl_weight = lib_key === LIB_WEBP ? '700' : '500'
          part_li.push(
            '<text x="' +
              (bar_x - 6) +
              '" y="' +
              (by + 8) +
              '" text-anchor="end" font-family="' +
              MONO_FONT +
              '" font-size="8.2" font-weight="' +
              lbl_weight +
              '" fill="' +
              label_col +
              '">' +
              lib_name +
              '</text>'
          )
          if (us > 0) {
            const w = logBarW(us, min_fps, max_fps),
              short_tag = tag === 'VP8L only' ? 'VP8L' : tag,
              show_tag =
                short_tag === 'VP8L' ||
                (short_tag === 'dec only' && metric_key === ROW_DEC),
              ratio_txt =
                lib_key === LIB_WEBP
                  ? show_tag
                    ? ' ' + short_tag
                    : ''
                  : ' (' +
                    fmtRatio(ours_us / us) +
                    (show_tag ? ' ' + short_tag : '') +
                    ')'
            part_li.push(
              ...svgBar(bar_x, by, BAR_MAX_W, w, BAR_H, 2.5, fill),
              '<text x="' +
                (col_x + COL_W) +
                '" y="' +
                (by + 8) +
                '" text-anchor="end" font-family="' +
                MONO_FONT +
                '" font-size="8.1" font-weight="' +
                lbl_weight +
                '" fill="' +
                num_col +
                '">' +
                fmtOps(us) +
                xmlEsc(ratio_txt) +
                '</text>'
            )
          } else {
            const na_txt =
              metric_key === ROW_ENC && lib_key === LIB_WW
                ? 'decode only'
                : tag || 'n/a'
            part_li.push(
              '<rect x="' +
                bar_x +
                '" y="' +
                by +
                '" width="' +
                BAR_MAX_W +
                '" height="' +
                fmt1(BAR_H) +
                '" rx="2.5" fill="#f8fafc" stroke="#e2e8f0" stroke-dasharray="3,2"/>',
              '<text x="' +
                (col_x + COL_W) +
                '" y="' +
                (by + 8) +
                '" text-anchor="end" font-family="' +
                MONO_FONT +
                '" font-size="8.0" fill="#94a3b8">' +
                xmlEsc(na_txt) +
                '</text>'
            )
          }
        })
      }
      ry += rh
    })

    return [part_li.join(''), card_y + card_h]
  },
  svgSpeed = (host_li) => {
    const nat_arm_rows = host_li[0][HOST_ROWS],
      nat_x86_rows = host_li[1][HOST_ROWS],
      nat_arm_mi = hostGmSummary(nat_arm_rows, LIB_MI, ROW_ENC),
      nat_arm_mz = hostGmSummary(nat_arm_rows, LIB_MZ, ROW_ENC),
      nat_x86_mi = hostGmSummary(nat_x86_rows, LIB_MI, ROW_ENC),
      nat_x86_mz = hostGmSummary(nat_x86_rows, LIB_MZ, ROW_ENC),
      panel_li = []
    let cur_y = HEADER_Y
    for (const host of host_li) {
      const [svg_str, end_y] = hostPanel(host, cur_y)
      panel_li.push(svg_str)
      cur_y = end_y + CARD_GAP
    }
    const last_y = cur_y - CARD_GAP,
      svg_h = last_y + 34,
      legend_y = last_y + 20,
      head = svgHead(
        svg_h,
        'spWebp',
        'MoonBit · @anydb/api/webp vs Competitors & libwebp · Speed',
        'Native (NEON / AVX2) & Wasm-GC Throughput (Log10 ops/s · Longer Bar = Faster)',
        'ENCODE GEOMEAN (VS MI / MZ)',
        'ARM ' +
          fmtX(nat_arm_mi) +
          '/' +
          fmtX(nat_arm_mz) +
          ' · x86 ' +
          fmtX(nat_x86_mi) +
          '/' +
          fmtX(nat_x86_mz)
      ),
      foot = svgFoot(
        legend_y,
        [
          ['@webp', 'url(#spWebp)', '#1d4ed8'],
          ['moonimage', '#f59e0b', '#b45309'],
          ['mizchi/img', '#a855f7', '#7e22ce'],
          ['moon-webp', '#10b981', '#047857'],
          ['libwebp 1.6', '#64748b', '#475569']
        ],
        'Log10 ops/s width · labels: throughput & ratio vs @webp'
      )
    return head.join('') + panel_li.join('') + foot.join('')
  }

export default svgSpeed
