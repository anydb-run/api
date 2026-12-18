import {
  CARD_R,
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
  fmtByte,
  fmtOps,
  fmtShare,
  fmtX,
  xmlEsc
} from '../../../tool/svg/fmt.js'
import {
  CAP_BYTES,
  CAP_LABEL,
  CAP_NOTE,
  CAP_RENDER_US,
  CAP_TARGET_US,
  CAP_TOTAL_US,
  CAP_VERIFY_US,
  CAP_WEBP_US
} from './data.js'

const BAR_X = 240,
  BAR_MAX_W = 334,
  svgCaptcha = (host_li) => {
    const primary = host_li[0],
      nat0 = primary[2][0],
      speedup_li = host_li.map((h) => [
        h[3],
        h[2][1][CAP_TOTAL_US] / h[2][0][CAP_TOTAL_US]
      ]),
      kpi_txt = speedup_li.map(([tag, s]) => tag + ' ' + fmtX(s)).join(' · '),
      card_gap = 16,
      gen_card_h = 186,
      c2_h = 148,
      svg_h = HEADER_Y + host_li.length * (gen_card_h + card_gap) + c2_h + 34,
      legend_y = svg_h - 14,
      part_li = [
        ...svgHead(
          svg_h,
          'capSp',
          '@anydb/api/captcha · 3D Animated WebP CAPTCHA',
          '318x318 x 12 Frames Pipeline & Stateless Verification (Native ARM64 / x86_64 & Wasm-GC)',
          'NATIVE VS RUST CAPTCHA_VERIFY',
          kpi_txt + ' (' + fmtOps(nat0[CAP_TOTAL_US]) + ')',
          [['capRen', '#06b6d4', '#22d3ee']]
        )
      ]

    let cur_y = HEADER_Y
    for (const [host_title, host_arch, cap_li] of host_li) {
      const nat = cap_li[0],
        rust = cap_li[1],
        wasm = cap_li[2],
        speedup = rust[CAP_TOTAL_US] / nat[CAP_TOTAL_US],
        max_gen_ops = Math.max(...cap_li.map((r) => 1e6 / r[CAP_TOTAL_US]))
      part_li.push(
        ...svgCardChrome(
          cur_y,
          gen_card_h,
          host_title,
          host_arch,
          'Native ' +
            fmtX(speedup) +
            ' vs Rust · Wasm-GC ' +
            fmtOps(wasm[CAP_TOTAL_US])
        )
      )
      cap_li.forEach((row, idx) => {
        const ry = cur_y + 44 + idx * 45,
          tot = row[CAP_TOTAL_US],
          ren = row[CAP_RENDER_US],
          gen_ops = 1e6 / tot,
          is_nat = idx === 0,
          tot_w = Math.max(8, (gen_ops / max_gen_ops) * BAR_MAX_W),
          ratio_txt = is_nat
            ? fmtOps(tot) + ' (' + fmtX(speedup) + ' vs Rust)'
            : fmtOps(tot) + ' (' + fmtByte(row[CAP_BYTES]) + ')'
        part_li.push(
          '<text x="40" y="' +
            (ry + 12) +
            '" font-family="' +
            SANS_FONT +
            '" font-size="10.6" font-weight="' +
            (is_nat ? '700' : '600') +
            '" fill="' +
            (is_nat ? '#1d4ed8' : '#0f172a') +
            '">' +
            xmlEsc(row[CAP_LABEL]) +
            '</text>',
          '<text x="40" y="' +
            (ry + 26) +
            '" font-family="' +
            SANS_FONT +
            '" font-size="8.2" fill="#64748b">' +
            xmlEsc(row[CAP_NOTE]) +
            '</text>',
          '<rect x="' +
            BAR_X +
            '" y="' +
            (ry + 6) +
            '" width="' +
            BAR_MAX_W +
            '" height="18" rx="4" fill="#f1f5f9"/>'
        )
        if (ren > 0) {
          const ren_w = tot_w * (ren / tot),
            webp_w = tot_w - ren_w
          part_li.push(
            '<rect x="' +
              BAR_X +
              '" y="' +
              (ry + 6) +
              '" width="' +
              fmt1(ren_w) +
              '" height="18" rx="4" fill="url(#capRen)"/>',
            '<rect x="' +
              fmt1(BAR_X + ren_w - 2) +
              '" y="' +
              (ry + 6) +
              '" width="' +
              fmt1(webp_w + 2) +
              '" height="18" rx="4" fill="' +
              (is_nat ? 'url(#capSp)' : '#3b82f6') +
              '"/>',
            '<text x="' +
              BAR_X +
              '" y="' +
              (ry + 36) +
              '" font-family="' +
              MONO_FONT +
              '" font-size="8.1" fill="#475569">render ' +
              fmtShare(ren / tot) +
              ' + webp ' +
              fmtShare(row[CAP_WEBP_US] / tot) +
              ' · ' +
              fmtByte(row[CAP_BYTES]) +
              '</text>'
          )
        } else {
          part_li.push(
            '<rect x="' +
              BAR_X +
              '" y="' +
              (ry + 6) +
              '" width="' +
              fmt1(tot_w) +
              '" height="18" rx="4" fill="#f59e0b"/>',
            '<text x="' +
              BAR_X +
              '" y="' +
              (ry + 36) +
              '" font-family="' +
              MONO_FONT +
              '" font-size="8.1" fill="#b45309">' +
              fmtByte(row[CAP_BYTES]) +
              ' · zenwebp 0.5.0</text>'
          )
        }
        part_li.push(
          '<text x="' +
            (CARD_R - 14) +
            '" y="' +
            (ry + 18) +
            '" text-anchor="end" font-family="' +
            MONO_FONT +
            '" font-size="9.0" font-weight="' +
            (is_nat ? '700' : '500') +
            '" fill="' +
            (is_nat ? '#1d4ed8' : idx === 1 ? '#b45309' : '#334155') +
            '">' +
            xmlEsc(ratio_txt) +
            '</text>'
        )
      })
      cur_y += gen_card_h + card_gap
    }

    const cap_li = primary[2],
      c2_y = cur_y
    part_li.push(
      ...svgCardChrome(
        c2_y,
        c2_h,
        'Stateless Target & Verify (' + primary[3] + ')',
        '2 Rounds · 6 Clicks · Longer = Faster',
        'Zero pixel decode · Native ' + fmtOps(nat0[CAP_TARGET_US])
      )
    )
    const op_li = [
        ['target_li (2r)', 'Derive 6 expected circular targets', CAP_TARGET_US],
        [
          'verify (2r + MemStore)',
          'Verify 6 clicks + one-time seed consume',
          CAP_VERIFY_US
        ]
      ],
      op_max_ops = Math.max(
        ...cap_li.map((r) =>
          Math.max(1e6 / r[CAP_TARGET_US], 1e6 / r[CAP_VERIFY_US])
        )
      )
    op_li.forEach((op, o_idx) => {
      const oy = c2_y + 42 + o_idx * 50,
        [op_title, op_note, field] = op
      if (o_idx > 0) {
        part_li.push(
          '<line x1="40" y1="' +
            (oy - 4) +
            '" x2="' +
            (CARD_R - 14) +
            '" y2="' +
            (oy - 4) +
            '" stroke="#f1f5f9"/>'
        )
      }
      part_li.push(
        '<text x="40" y="' +
          (oy + 16) +
          '" font-family="' +
          SANS_FONT +
          '" font-size="10.5" font-weight="700" fill="#0f172a">' +
          xmlEsc(op_title) +
          '</text>',
        '<text x="40" y="' +
          (oy + 30) +
          '" font-family="' +
          SANS_FONT +
          '" font-size="8.2" fill="#64748b">' +
          xmlEsc(op_note) +
          '</text>'
      )
      cap_li.forEach((row, r_idx) => {
        const by = oy + 2 + r_idx * 14,
          us = row[field],
          ops = 1e6 / us,
          bw = Math.max(8, (ops / op_max_ops) * 260),
          col =
            r_idx === 0 ? 'url(#capSp)' : r_idx === 1 ? '#f59e0b' : '#3b82f6',
          tcol = r_idx === 0 ? '#1d4ed8' : r_idx === 1 ? '#b45309' : '#475569'
        part_li.push(
          '<text x="312" y="' +
            (by + 8) +
            '" text-anchor="end" font-family="' +
            MONO_FONT +
            '" font-size="8.2" font-weight="' +
            (r_idx === 0 ? '700' : '500') +
            '" fill="' +
            tcol +
            '">' +
            xmlEsc(row[CAP_LABEL]) +
            '</text>',
          ...svgBar(320, by, 260, bw, 9.5, 2.5, col),
          '<text x="' +
            (CARD_R - 14) +
            '" y="' +
            (by + 8) +
            '" text-anchor="end" font-family="' +
            MONO_FONT +
            '" font-size="8.2" font-weight="' +
            (r_idx === 0 ? '700' : '500') +
            '" fill="' +
            tcol +
            '">' +
            fmtOps(us) +
            '</text>'
        )
      })
    })

    part_li.push(
      ...svgFoot(
        legend_y,
        [
          ['Render (NEON/AVX2/Scalar)', 'url(#capRen)', '#0284c7'],
          ['WebP Anim Encode', 'url(#capSp)', '#1d4ed8'],
          ['Rust captcha_verify', '#f59e0b', '#b45309']
        ],
        'Apple M2 Max (ARM64) & AMD Ryzen AI Max+ 395 (x86_64) · 318x318x12 WebP q35 e1'
      )
    )
    return part_li.join('')
  }

export default svgCaptcha
