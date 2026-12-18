import read from '@1-/read'
import write from '@3-/write'
import svg from '@i18n.site/s3up/svg.js'
import { mkdirSync } from 'node:fs'
import { join } from 'node:path'

export const svgPublish = async (
    arg_li,
    pair_li,
    md_path = '',
    existing_fn = null
  ) => {
    const offline = arg_li.includes('--offline'),
      preview_idx = arg_li.indexOf('--preview'),
      preview_dir = preview_idx >= 0 ? arg_li[preview_idx + 1] : null
    if (preview_dir) {
      mkdirSync(preview_dir, { recursive: true })
      for (const [name, content] of pair_li) {
        write(join(preview_dir, name), content)
      }
      return [pair_li.map(() => ''), preview_dir]
    }
    if (offline && md_path && existing_fn) {
      const old_li = existing_fn(await read(md_path))
      if (old_li.length >= pair_li.length) {
        return [old_li.slice(0, pair_li.length), null]
      }
    }
    const url_li = await Promise.all(pair_li.map((pair) => svg(pair[1])))
    return [url_li, null]
  },
  renderSingleSvg = async (arg_li, filename, svg_str, key) => {
    const [url_li, preview_dir] = await svgPublish(arg_li, [
      [filename, svg_str]
    ])
    if (preview_dir) {
      console.log('preview_dir=' + preview_dir)
    } else {
      console.log(key + '=' + url_li[0])
    }
  }
