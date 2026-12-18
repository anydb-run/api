const commentStrip = (text) => {
  let out = '',
    in_str = false,
    escape = false,
    in_line = false,
    in_block = false

  for (let i = 0; i < text.length; ++i) {
    const ch = text[i],
      next = text[i + 1]

    if (in_line) {
      if (ch === '\n') {
        in_line = false
        out += '\n'
      }
      continue
    }

    if (in_block) {
      if (ch === '*' && next === '/') {
        in_block = false
        ++i
        out += ' '
      } else if (ch === '\n') {
        out += '\n'
      }
      continue
    }

    if (in_str) {
      out += ch
      if (escape) {
        escape = false
      } else if (ch === '\\') {
        escape = true
      } else if (ch === '"') {
        in_str = false
      }
      continue
    }

    if (ch === '"') {
      in_str = true
      out += ch
      continue
    }

    if (ch === '/' && next === '/') {
      in_line = true
      ++i
      continue
    }

    if (ch === '/' && next === '*') {
      in_block = true
      ++i
      continue
    }

    out += ch
  }

  return out
}

export default commentStrip
