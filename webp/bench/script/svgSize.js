import {
  CARD_R,
  CARD_W,
  CARD_X,
  svgBar,
  svgFoot,
  svgHead
} from '../../../tool/svg/chrome.js'
import {
  MONO_FONT,
  SANS_FONT,
  fmt1,
  fmtByte,
  fmtPct,
  xmlEsc
} from '../../../tool/svg/fmt.js'
import {
  HOST_ROWS,
  LIB_C,
  LIB_MI,
  LIB_MZ,
  LIB_WEBP,
  ROW_ENC_NOTE,
  ROW_ID,
  ROW_NOTE,
  ROW_PSNR,
  ROW_SZ
} from './data.js'

const CARD_Y = 76,
  HEAD_H = 30,
  BAR_X = 240,
  BAR_MAX_W = 300,
  LIB_SPEC_LI = [
    [LIB_WEBP, '@webp', 'url(#szWebp)', '#1d4ed8', '#1d4ed8'],
    [LIB_C, 'libwebp 1.6', '#64748b', '#475569', '#64748b'],
    [LIB_MI, 'moonimage', '#f59e0b', '#b45309', '#b45309'],
    [LIB_MZ, 'mizchi/img', '#a855f7', '#7e22ce', '#7e22ce']
  ],
  logSizeW = (sz, min_sz, max_sz) => {
    const span = Math.log10(max_sz / min_sz) + 0.35,
      pos = (Math.log10(sz / min_sz) + 0.35) / span
    return Math.max(12, Math.min(BAR_MAX_W, pos * BAR_MAX_W))
  },
  svgSize = (host_li) => {
    const row_li = host_li[0][HOST_ROWS],
      row_h = 84,
      card_h = HEAD_H + row_li.length * row_h + 10,
      svg_h = CARD_Y + card_h + 34,
      legend_y = CARD_Y + card_h + 20,
      ui_l = row_li[2][ROW_SZ],
      anim_l = row_li[4][ROW_SZ],
      kpi_txt =
        'ALPH ' +
        ui_l[LIB_WEBP] +
        'B vs ' +
        Math.round(ui_l[LIB_MI] / 1024) +
        'KiB · Anim ' +
        fmt1(anim_l[LIB_WEBP] / 1024) +
        ' vs ' +
        Math.round(anim_l[LIB_MI] / 1024) +
        'KiB',
      part_li = [
        ...svgHead(
          svg_h,
          'szWebp',
          'MoonBit · @anydb/api/webp vs Competitors · Size & Quality',
          'Encoded Output Size (Log10 Bytes · Shorter Bar = Smaller) & PSNR Quality',
          'COMPRESSION HIGHLIGHTS',
          kpi_txt
        ),
        '<rect x="' +
          CARD_X +
          '" y="' +
          CARD_Y +
          '" width="' +
          CARD_W +
          '" height="' +
          card_h +
          '" rx="10" fill="#ffffff" stroke="#e2e8f0"/>',
        '<text x="40" y="' +
          (CARD_Y + 20) +
          '" font-family="' +
          SANS_FONT +
          '" font-size="8.5" font-weight="700" letter-spacing="0.06em" fill="#64748b">WORKLOAD</text>',
        '<text x="' +
          BAR_X +
          '" y="' +
          (CARD_Y + 20) +
          '" font-family="' +
          SANS_FONT +
          '" font-size="8.5" font-weight="700" letter-spacing="0.05em" fill="#64748b">ENCODED SIZE (LOG10 SCALE)</text>',
        '<text x="' +
          (CARD_R - 14) +
          '" y="' +
          (CARD_Y + 20) +
          '" text-anchor="end" font-family="' +
          SANS_FONT +
          '" font-size="8.5" font-weight="700" letter-spacing="0.05em" fill="#64748b">SIZE · PSNR · DELTA VS @WEBP</text>',
        '<line x1="' +
          CARD_X +
          '" y1="' +
          (CARD_Y + HEAD_H) +
          '" x2="' +
          CARD_R +
          '" y2="' +
          (CARD_Y + HEAD_H) +
          '" stroke="#f1f5f9"/>'
      ]

    row_li.forEach((row, idx) => {
      const ry = CARD_Y + HEAD_H + idx * row_h,
        sz_li = row[ROW_SZ],
        psnr_li = row[ROW_PSNR],
        note_li = row[ROW_ENC_NOTE],
        valid_sz_li = LIB_SPEC_LI.map((s) => sz_li[s[0]]).filter((v) => v > 0),
        min_sz = Math.min(...valid_sz_li),
        max_sz = Math.max(...valid_sz_li),
        ours_sz = sz_li[LIB_WEBP]
      if (idx > 0) {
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
          (ry + 36) +
          '" font-family="' +
          SANS_FONT +
          '" font-size="11" font-weight="700" fill="#0f172a">' +
          xmlEsc(row[ROW_ID]) +
          '</text>',
        '<text x="40" y="' +
          (ry + 51) +
          '" font-family="' +
          SANS_FONT +
          '" font-size="8.5" fill="#64748b">' +
          xmlEsc(row[ROW_NOTE]) +
          '</text>'
      )
      LIB_SPEC_LI.forEach((spec, l_idx) => {
        const [lib_key, lib_name, fill, label_col, badge_col] = spec,
          sz = sz_li[lib_key],
          psnr = psnr_li[lib_key],
          by = ry + 11 + l_idx * 16.5,
          w = logSizeW(sz, min_sz, max_sz),
          psnr_txt = psnr >= 99.0 ? 'LL' : fmt1(psnr) + 'dB',
          tag = note_li[lib_key],
          delta_txt =
            lib_key === LIB_WEBP
              ? '100% ref'
              : fmtPct(ours_sz / sz) + (tag ? ' (' + tag + ')' : '')
        part_li.push(
          '<text x="' +
            (BAR_X - 8) +
            '" y="' +
            (by + 8.5) +
            '" text-anchor="end" font-family="' +
            MONO_FONT +
            '" font-size="8.4" font-weight="' +
            (lib_key === LIB_WEBP ? '700' : '500') +
            '" fill="' +
            label_col +
            '">' +
            lib_name +
            '</text>',
          ...svgBar(BAR_X, by, BAR_MAX_W, w, 10.5, 2.5, fill),
          '<text x="' +
            (BAR_X + BAR_MAX_W + 12) +
            '" y="' +
            (by + 8.5) +
            '" font-family="' +
            MONO_FONT +
            '" font-size="8.4" font-weight="' +
            (lib_key === LIB_WEBP ? '700' : '500') +
            '" fill="' +
            label_col +
            '">' +
            fmtByte(sz) +
            ' · ' +
            psnr_txt +
            '</text>',
          '<text x="' +
            (CARD_R - 14) +
            '" y="' +
            (by + 8.5) +
            '" text-anchor="end" font-family="' +
            MONO_FONT +
            '" font-size="8.1" font-weight="600" fill="' +
            badge_col +
            '">' +
            xmlEsc(delta_txt) +
            '</text>'
        )
      })
    })

    part_li.push(
      ...svgFoot(
        legend_y,
        [
          ['@webp (e=1)', 'url(#szWebp)', '#1d4ed8'],
          ['libwebp 1.6.0', '#64748b', '#475569'],
          ['moonimage 0.3.1', '#f59e0b', '#b45309'],
          ['mizchi/image 0.5.0', '#a855f7', '#7e22ce']
        ],
        'LL = bit-exact lossless · Log10 width · dB = RGB PSNR'
      )
    )
    return part_li.join('')
  }

export default svgSize
