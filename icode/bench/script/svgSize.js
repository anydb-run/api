import { CARD_R, CARD_W, CARD_X, svgHead } from '../../../tool/svg/chrome.js'
import {
  MONO_FONT,
  SANS_FONT,
  fmt1,
  fmtByte,
  fmtPct,
  xmlEsc
} from '../../../tool/svg/fmt.js'
import { LIB_ICO, SZ_BYTES, SZ_FNV64, SZ_ID, SZ_NOTE } from './data.js'
import { icoFoot, libSpecLi, sizeSav } from './svgBase.js'

const CARD_Y = 76,
  HEAD_H = 30,
  ROW_H = 74,
  BAR_X = 250,
  BAR_MAX_W = 300,
  LIB_SPEC_LI = libSpecLi('szIco'),
  svgSize = (size_li) => {
    const [pb_sav, js_sav] = sizeSav(size_li),
      card_h = HEAD_H + size_li.length * ROW_H + 10,
      svg_h = CARD_Y + card_h + 34,
      legend_y = CARD_Y + card_h + 20,
      part_li = [
        ...svgHead(
          svg_h,
          'szIco',
          'MoonBit · icode vs protobuf vs JSON · Wire Size',
          'Deterministic Little-Endian Wire Stream (Identical on Native & Wasm-GC) · Shorter Bar = Smaller',
          '4-DATASET GEOMEAN SAVINGS',
          '-' + fmt1(pb_sav) + '% vs protobuf · -' + fmt1(js_sav) + '% vs json'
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
          '" font-size="8.5" font-weight="700" letter-spacing="0.06em" fill="#64748b">DATASET</text>',
        '<text x="' +
          BAR_X +
          '" y="' +
          (CARD_Y + 20) +
          '" font-family="' +
          SANS_FONT +
          '" font-size="8.5" font-weight="700" letter-spacing="0.05em" fill="#64748b">RAW WIRE SIZE COMPARISON (RELATIVE TO LARGEST)</text>',
        '<text x="' +
          (CARD_R - 14) +
          '" y="' +
          (CARD_Y + 20) +
          '" text-anchor="end" font-family="' +
          SANS_FONT +
          '" font-size="8.5" font-weight="700" letter-spacing="0.05em" fill="#64748b">BYTES &amp; DELTA VS ICODE</text>',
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

    size_li.forEach((row, idx) => {
      const ry = CARD_Y + HEAD_H + idx * ROW_H,
        sz_li = row[SZ_BYTES],
        max_sz = Math.max(...sz_li),
        ico_sz = sz_li[LIB_ICO]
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
          (ry + 25) +
          '" font-family="' +
          SANS_FONT +
          '" font-size="11" font-weight="700" fill="#0f172a">' +
          xmlEsc(row[SZ_ID]) +
          '</text>',
        '<text x="40" y="' +
          (ry + 40) +
          '" font-family="' +
          SANS_FONT +
          '" font-size="8.5" fill="#64748b">' +
          xmlEsc(row[SZ_NOTE]) +
          '</text>',
        '<text x="40" y="' +
          (ry + 55) +
          '" font-family="' +
          MONO_FONT +
          '" font-size="8" fill="#94a3b8">fnv64:' +
          row[SZ_FNV64] +
          '</text>'
      )

      for (let l_idx = 0; l_idx < LIB_SPEC_LI.length; ++l_idx) {
        const [lib_key, lib_name, fill, label_col, badge_col] =
            LIB_SPEC_LI[l_idx],
          sz = sz_li[lib_key],
          by = ry + 13 + l_idx * 18,
          w = Math.max(6, (sz / max_sz) * BAR_MAX_W)
        part_li.push(
          '<text x="' +
            (BAR_X - 8) +
            '" y="' +
            (by + 9) +
            '" text-anchor="end" font-family="' +
            MONO_FONT +
            '" font-size="8.6" font-weight="' +
            (lib_key === LIB_ICO ? '700' : '500') +
            '" fill="' +
            label_col +
            '">' +
            lib_name +
            '</text>',
          '<rect x="' +
            BAR_X +
            '" y="' +
            by +
            '" width="' +
            BAR_MAX_W +
            '" height="12" rx="3" fill="#f1f5f9"/>',
          '<rect x="' +
            BAR_X +
            '" y="' +
            by +
            '" width="' +
            fmt1(w) +
            '" height="12" rx="3" fill="' +
            fill +
            '"/>',
          '<text x="' +
            (BAR_X + BAR_MAX_W + 12) +
            '" y="' +
            (by + 9.5) +
            '" font-family="' +
            MONO_FONT +
            '" font-size="8.8" font-weight="' +
            (lib_key === LIB_ICO ? '700' : '500') +
            '" fill="' +
            label_col +
            '">' +
            fmtByte(sz) +
            ' (' +
            sz +
            ' B)</text>',
          '<text x="' +
            (CARD_R - 14) +
            '" y="' +
            (by + 9.5) +
            '" text-anchor="end" font-family="' +
            MONO_FONT +
            '" font-size="8.3" font-weight="600" fill="' +
            badge_col +
            '">' +
            (lib_key === LIB_ICO
              ? '100% ref'
              : fmtPct(ico_sz / sz) + ' icode') +
            '</text>'
        )
      }
    })

    part_li.push(
      ...icoFoot(
        legend_y,
        'szIco',
        'Identical wire bytes across native & wasm-gc'
      )
    )

    return part_li.join('')
  }

export default svgSize
