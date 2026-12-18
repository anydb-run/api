import { existsSync, readdirSync, statSync } from 'node:fs'
import { join, posix, relative } from 'node:path'
import yargs from 'yargs'
import { hideBin } from 'yargs/helpers'
import { ROOT, pkgRel } from './moonRun.js'
import sizeFmt from './sizeFmt.js'
import wasmOpt, {
  OPT_AFTER,
  OPT_BEFORE,
  OPT_BR,
  OPT_LEVEL,
  wasmOptPreset
} from './wasmOpt.js'

export const ART_REL = 0,
  ART_ABS = 1,
  ART_BEFORE = 2,
  ART_AFTER = 3,
  ART_BR = 4

const optMerge = (base_li, override_li) => {
    const merged = new Map(base_li)
    for (const [k, v] of override_li) {
      merged.set(k, v)
    }
    return [...merged.entries()]
  },
  normOptLevel = (raw) => {
    if (!raw) return ''
    const s = String(raw).trim()
    if (!s) return ''
    return s.startsWith('-O') ? s : '-O' + s
  },
  fallbackArtifacts = (target_rel, target, release) => {
    const mode = release ? 'release' : 'debug',
      pkg_dir = target_rel === '.' ? '' : target_rel,
      build_dir = join(
        ROOT,
        '_build',
        target,
        mode,
        'build',
        'anydb',
        'api',
        pkg_dir
      )
    if (!existsSync(build_dir)) return []
    const ext_li =
        target === 'wasm-gc'
          ? ['.wasm', '.core']
          : ['.exe', '.a', '.so', '.dylib', '.core'],
      found = []
    for (const entry of readdirSync(build_dir, { withFileTypes: true })) {
      if (!entry.isFile()) continue
      const full = join(build_dir, entry.name)
      if (ext_li.some((ext) => entry.name.endsWith(ext))) {
        found.push(full)
      }
    }
    if (found.length > 0) return found
    for (const entry of readdirSync(build_dir, { withFileTypes: true })) {
      if (!entry.isFile()) continue
      if (!entry.name.endsWith('.mi') && !entry.name.endsWith('.ast')) {
        found.push(join(build_dir, entry.name))
      }
    }
    return found
  },
  pkgBuild = async (
    pkg_li,
    target,
    release = false,
    optimize_wasm = false,
    opt_li = []
  ) => {
    const targets = pkg_li.map((item) => pkgRel(String(item))),
      args = [
        'moon',
        'build',
        '--target',
        target,
        ...(release ? ['--release', '--strip'] : ['--debug']),
        '--output-json',
        ...targets
      ],
      proc = Bun.spawn(args, {
        cwd: ROOT,
        stdout: 'pipe',
        stderr: 'pipe'
      }),
      [code, stdout_text, stderr_text] = await Promise.all([
        proc.exited,
        new Response(proc.stdout).text(),
        new Response(proc.stderr).text()
      ])

    if (stderr_text.trim()) {
      console.error(stderr_text.trimEnd())
    }

    const artifact_li = []
    for (const line of stdout_text.split('\n')) {
      const trimmed = line.trim()
      if (!trimmed) continue
      let msg = null
      try {
        msg = JSON.parse(trimmed)
      } catch {
        console.log(trimmed)
        continue
      }
      if (msg.$message_type === 'artifact' && msg.path) {
        artifact_li.push(msg.path)
      } else if (msg.$message_type === 'diagnostic') {
        console.error(msg.rendered || msg.message || trimmed)
      } else if (msg.message) {
        console.error(msg.message)
      }
    }

    if (code !== 0) {
      throw new Error('moon build failed with exit code ' + code)
    }

    const out_li =
        artifact_li.length > 0
          ? artifact_li
          : targets.flatMap((t) => fallbackArtifacts(t, target, release)),
      res_li = [],
      merged_opt_li = optMerge(wasmOptPreset(release), opt_li)

    for (const abs_path of out_li) {
      const rel_path = posix.normalize(
        relative(ROOT, abs_path).replaceAll('\\', '/')
      )
      if (optimize_wasm && abs_path.endsWith('.wasm')) {
        const res = await wasmOpt(abs_path, merged_opt_li)
        res_li.push([
          rel_path,
          abs_path,
          res[OPT_BEFORE],
          res[OPT_AFTER],
          res[OPT_BR]
        ])
      } else {
        const size = statSync(abs_path).size
        res_li.push([rel_path, abs_path, size, size, 0])
      }
    }

    return res_li
  },
  wasmBuild = async (pkg_rel, level = '-Oz') => {
    const art_li = await pkgBuild([pkg_rel], 'wasm-gc', true, true, [
        [OPT_LEVEL, level]
      ]),
      wasm_art = art_li.find((a) => a[ART_ABS].endsWith('.wasm'))
    if (!wasm_art) {
      throw new Error('no .wasm artifact produced for ' + pkg_rel)
    }
    return wasm_art
  },
  runBuild = async (target, release = false, optimize_wasm = false) => {
    const argv = yargs(hideBin(process.argv))
        .usage('Usage: $0 [--opt <z|s|0|1|2|3|4>] <packages..>')
        .option('opt', {
          type: 'string',
          describe: 'Override wasm-opt level (e.g. z, s, 0, 1, 2, 3, 4)'
        })
        .demandCommand(1, 'Please provide at least one package path or .mbtx')
        .help()
        .parseSync(),
      pkg_li = argv._.map((item) => String(item)),
      level = normOptLevel(argv.opt),
      opt_li = level ? [[OPT_LEVEL, level]] : [],
      art_li = await pkgBuild(
        pkg_li,
        target,
        release,
        optimize_wasm,
        opt_li
      ).catch((err) => {
        console.error(err.message)
        process.exit(1)
      })

    if (art_li.length === 0) {
      console.log('build succeeded (no output files matched)')
      return
    }

    for (const art of art_li) {
      const rel_path = art[ART_REL],
        before = art[ART_BEFORE],
        after = art[ART_AFTER],
        br = art[ART_BR]
      if (optimize_wasm && rel_path.endsWith('.wasm')) {
        const saved =
          before > 0 ? (((before - after) / before) * 100).toFixed(1) : '0.0'
        console.log(
          rel_path +
            '  ' +
            sizeFmt(before) +
            ' -> ' +
            sizeFmt(after) +
            ' (-' +
            saved +
            '%), br=' +
            sizeFmt(br)
        )
      } else {
        console.log(rel_path + '  ' + sizeFmt(before))
      }
    }
  }

export { pkgBuild, wasmBuild }
export default runBuild
