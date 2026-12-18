import { MONO_FONT, SANS_FONT, fmt1, xmlEsc } from './fmt.js'

const SVG_W = 880,
  LEG_LABEL = 0,
  LEG_FILL = 1,
  LEG_COLOR = 2,
  GRAD_ID = 0,
  GRAD_C0 = 1,
  GRAD_C1 = 2

export const CARD_X = 24,
  CARD_W = 832,
  CARD_R = CARD_X + CARD_W,
  HEADER_Y = 76,
  svgHead = (
    svg_h,
    grad_id,
    title,
    subtitle,
    kpi_label,
    kpi_val,
    extra_grad_li = []
  ) => {
    const grad_li = [[grad_id, '#2563eb', '#0ea5e9'], ...extra_grad_li],
      part_li = [
        '<svg xmlns="http://www.w3.org/2000/svg" width="' +
          SVG_W +
          '" height="' +
          svg_h +
          '" viewBox="0 0 ' +
          SVG_W +
          ' ' +
          svg_h +
          '">',
        '<defs>'
      ]
    for (const g of grad_li) {
      part_li.push(
        '<linearGradient id="' + g[GRAD_ID] + '" x1="0" y1="0" x2="1" y2="0">',
        '<stop offset="0%" stop-color="' + g[GRAD_C0] + '"/>',
        '<stop offset="100%" stop-color="' + g[GRAD_C1] + '"/>',
        '</linearGradient>'
      )
    }
    part_li.push(
      '</defs>',
      '<rect x="0.5" y="0.5" width="' +
        (SVG_W - 1) +
        '" height="' +
        (svg_h - 1) +
        '" rx="14" fill="#fafbfc" stroke="#e2e8f0"/>',
      '<rect x="24" y="18" width="4" height="38" rx="2" fill="url(#' +
        grad_id +
        ')"/>',
      '<text x="36" y="33" font-family="' +
        SANS_FONT +
        '" font-size="15.5" font-weight="700" fill="#0f172a">' +
        xmlEsc(title) +
        '</text>',
      '<text x="36" y="51" font-family="' +
        SANS_FONT +
        '" font-size="10.2" fill="#64748b">' +
        xmlEsc(subtitle) +
        '</text>',
      '<rect x="576" y="18" width="280" height="38" rx="8" fill="#f0f9ff" stroke="#bae6fd"/>',
      '<text x="588" y="31" font-family="' +
        SANS_FONT +
        '" font-size="8.3" font-weight="700" letter-spacing="0.05em" fill="#0369a1">' +
        xmlEsc(kpi_label) +
        '</text>',
      '<text x="588" y="46" font-family="' +
        MONO_FONT +
        '" font-size="9.5" font-weight="700" fill="#0c4a6e">' +
        xmlEsc(kpi_val) +
        '</text>'
    )
    return part_li
  },
  svgCardChrome = (card_y, card_h, title, arch, summary_txt) => [
    '<rect x="' +
      CARD_X +
      '" y="' +
      card_y +
      '" width="' +
      CARD_W +
      '" height="' +
      card_h +
      '" rx="10" fill="#ffffff" stroke="#e2e8f0"/>',
    '<rect x="' +
      (CARD_X + 1) +
      '" y="' +
      (card_y + 1) +
      '" width="' +
      (CARD_W - 2) +
      '" height="32" rx="9" fill="#f8fafc"/>',
    '<line x1="' +
      CARD_X +
      '" y1="' +
      (card_y + 33) +
      '" x2="' +
      CARD_R +
      '" y2="' +
      (card_y + 33) +
      '" stroke="#e2e8f0"/>',
    '<text x="40" y="' +
      (card_y + 21) +
      '" font-family="' +
      SANS_FONT +
      '" font-size="11.5" font-weight="700" fill="#0f172a">' +
      xmlEsc(title) +
      '</text>',
    '<text x="' +
      (50 + title.length * 7.2) +
      '" y="' +
      (card_y + 21) +
      '" font-family="' +
      MONO_FONT +
      '" font-size="9.5" fill="#64748b">' +
      xmlEsc(arch) +
      '</text>',
    '<text x="' +
      (CARD_R - 14) +
      '" y="' +
      (card_y + 21) +
      '" text-anchor="end" font-family="' +
      MONO_FONT +
      '" font-size="9.3" font-weight="600" fill="#0369a1">' +
      xmlEsc(summary_txt) +
      '</text>'
  ],
  svgBar = (x, y, track_w, w, h, rx, fill) => [
    '<rect x="' +
      x +
      '" y="' +
      y +
      '" width="' +
      track_w +
      '" height="' +
      h +
      '" rx="' +
      rx +
      '" fill="#f1f5f9"/>',
    '<rect x="' +
      x +
      '" y="' +
      y +
      '" width="' +
      fmt1(w) +
      '" height="' +
      h +
      '" rx="' +
      rx +
      '" fill="' +
      fill +
      '"/>'
  ],
  svgFoot = (legend_y, item_li, note) => {
    const part_li = []
    let x = 24
    for (const item of item_li) {
      const label = item[LEG_LABEL]
      part_li.push(
        '<rect x="' +
          x +
          '" y="' +
          (legend_y - 7) +
          '" width="12" height="8" rx="2" fill="' +
          item[LEG_FILL] +
          '"/>',
        '<text x="' +
          (x + 17) +
          '" y="' +
          legend_y +
          '" font-family="' +
          SANS_FONT +
          '" font-size="9" fill="' +
          item[LEG_COLOR] +
          '">' +
          xmlEsc(label) +
          '</text>'
      )
      x += 23 + label.length * 5.6
    }
    part_li.push(
      '<text x="856" y="' +
        legend_y +
        '" text-anchor="end" font-family="' +
        MONO_FONT +
        '" font-size="8.5" fill="#94a3b8">' +
        xmlEsc(note) +
        '</text>',
      '</svg>'
    )
    return part_li
  }
