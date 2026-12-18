import read from '@1-/read'
import render from '@1-/mdt'
import write from '@3-/write'
import {
  cpSync,
  existsSync,
  mkdirSync,
  readdirSync,
  renameSync,
  rmSync,
  symlinkSync
} from 'node:fs'
import { join, posix, resolve } from 'node:path'
import badgeLine from './readme/badgeLine.js'
import langBar from './readme/langBar.js'
import mdtUpdate from './readme/mdtUpdate.js'

const ROOT = resolve(import.meta.dirname, '../..'),
  TMPL_DIR = join(ROOT, '_tmpl'),
  DOC_ROOT = join(ROOT, 'doc'),
  REPO_NAME = 'api',
  NAME_RE = /^[a-z][a-z0-9_]*$/,
  errThrow = (msg) => {
    throw new Error(msg)
  },
  relPathNormalize = (raw) => {
    if (!raw || raw.startsWith('/'))
      errThrow('usage: ./new.js <rel_path> [lib_name]')
    const clean = posix
      .normalize(raw.replaceAll('\\', '/'))
      .replace(/^\/+|\/+$/g, '')
    if (!clean || clean === '.' || clean === '..' || clean.startsWith('../')) {
      errThrow('invalid rel_path: ' + raw)
    }
    return clean
  },
  SKIP_COPY = new Set(['README.md', 'i18n', 'pkg.generated.mbti']),
  entryCopy = (dir, from_dir) => {
    for (const entry of readdirSync(from_dir, { withFileTypes: true })) {
      if (entry.name === 'i18n' && entry.isSymbolicLink()) continue
      if (SKIP_COPY.has(entry.name)) continue
      cpSync(join(from_dir, entry.name), join(dir, entry.name), {
        recursive: true
      })
    }
  },
  nameReplace = (dir, from, to) => {
    for (const entry of readdirSync(dir, { withFileTypes: true })) {
      if (entry.isSymbolicLink()) continue
      const src = join(dir, entry.name),
        name = entry.name.replaceAll(from, to),
        dst = join(dir, name)
      if (name !== entry.name) renameSync(src, dst)
      if (entry.isDirectory()) nameReplace(dst, from, to)
    }
  },
  textReplace = async (dir, from, to) => {
    for (const entry of readdirSync(dir, { withFileTypes: true })) {
      if (entry.isSymbolicLink()) continue
      const full = join(dir, entry.name)
      if (entry.isDirectory()) {
        await textReplace(full, from, to)
      } else {
        const text = await read(full)
        if (text.includes(from)) write(full, text.replaceAll(from, to))
      }
    }
  },
  libCreate = async (raw_path, lib_name, opts = {}) => {
    const { bin = false } = opts,
      rel_path = relPathNormalize(raw_path),
      name = lib_name || posix.basename(rel_path)

    if (!NAME_RE.test(name)) errThrow('invalid lib_name: ' + name)

    const lib_dir = join(ROOT, rel_path)
    if (existsSync(lib_dir)) {
      errThrow('target directory already exists: ' + lib_dir)
    }

    mkdirSync(lib_dir, { recursive: true })
    entryCopy(lib_dir, TMPL_DIR)
    nameReplace(lib_dir, '_tmpl', name)
    await textReplace(lib_dir, '_tmpl', name)

    if (bin) {
      rmSync(join(lib_dir, name + '.mbt'))
      write(
        join(lib_dir, 'main.mbt'),
        '///|\nfn main {\n  println("' + name + '")\n}\n'
      )
      write(join(lib_dir, 'moon.pkg'), 'pkgtype(kind: "executable")\n')
    }

    const doc_i18n_dir = join(DOC_ROOT, rel_path, 'i18n'),
      zh_readme = join(doc_i18n_dir, 'zh', 'README.md'),
      en_readme = join(doc_i18n_dir, 'en', 'README.md')

    if (!existsSync(zh_readme)) write(zh_readme, '# ' + name + '\n')
    if (!existsSync(en_readme)) write(en_readme, '# ' + name + '\n')

    const link_target = posix.relative(lib_dir, doc_i18n_dir)
    symlinkSync(link_target, join(lib_dir, 'i18n'))

    const mdt_path = join(lib_dir, 'README.mdt'),
      md_path = join(lib_dir, 'README.md'),
      raw_mdt = await read(mdt_path)
    write(
      mdt_path,
      mdtUpdate(raw_mdt, badgeLine(REPO_NAME, rel_path), langBar(rel_path))
    )
    write(md_path, await render(mdt_path))

    return [rel_path, name, link_target]
  }

export default libCreate
