#!/usr/bin/env bun

import { existsSync, readFileSync, writeFileSync } from 'node:fs'
import { join, resolve } from 'node:path'

const ROOT = resolve(import.meta.dir, '..'),
  SUITES = [
    {
      name: 'http',
      script: join(ROOT, 'hio/http/bench/script/run.js'),
      baseline: join(ROOT, 'hio/http/bench/script/baseline.json'),
      sections: [
        { key: 'http_native', field: 'us' },
        { key: 'http_wasm_gc', field: 'us' },
        { key: 'http_tcp', field: 'ours_us', compareOfficial: true }
      ]
    },
    {
      name: 'hix',
      script: join(ROOT, 'hix/bench/script/run.js'),
      baseline: join(ROOT, 'hix/bench/script/baseline.json'),
      sections: [
        { key: 'hix_native', field: 'us' },
        { key: 'hix_wasm_gc', field: 'us' }
      ]
    }
  ]

const parseArgs = (argv) => {
  let only = '',
    update = false,
    thresholdOverride = null
  for (let i = 0; i < argv.length; ++i) {
    const arg = argv[i]
    if (arg === '--update') {
      update = true
    } else if (arg.startsWith('--only=')) {
      only = arg.slice(7)
    } else if (arg.startsWith('--threshold=')) {
      const val = Number(arg.slice(12))
      if (!Number.isFinite(val) || val <= 1) {
        throw new Error('Invalid --threshold value: ' + arg)
      }
      thresholdOverride = val
    } else {
      throw new Error('Unknown argument: ' + arg)
    }
  }
  if (only !== '' && only !== 'http' && only !== 'hix') {
    throw new Error("--only must be 'http' or 'hix'")
  }
  return { only, update, thresholdOverride }
}

const runSuite = (suite) => {
  const proc = Bun.spawnSync(['bun', suite.script], {
    cwd: ROOT,
    stdout: 'pipe',
    stderr: 'pipe'
  })
  const out = proc.stdout.toString()
  if (proc.exitCode !== 0) {
    throw new Error(
      "Benchmark suite '" +
        suite.name +
        "' failed (" +
        proc.exitCode +
        '):\n' +
        proc.stderr.toString() +
        '\n' +
        out
    )
  }
  const lines = out.split('\n')
  for (let i = lines.length - 1; i >= 0; --i) {
    if (lines[i].startsWith('JSON_SUMMARY ')) {
      return JSON.parse(lines[i].slice(13))
    }
  }
  throw new Error('Missing JSON_SUMMARY line from ' + suite.script)
}

const padR = (s, w) => (s.length >= w ? s : s + ' '.repeat(w - s.length)),
  padL = (s, w) => (s.length >= w ? s : ' '.repeat(w - s.length) + s)

const fmtDelta = (base, cur) => {
  const pct = ((cur - base) / base) * 100
  return (pct >= 0 ? '+' : '') + pct.toFixed(1) + '%'
}

const checkSection = (
  suiteName,
  sec,
  baselineData,
  currentData,
  thresholdOverride
) => {
  const baseArr = baselineData[sec.key] || [],
    curArr = currentData[sec.key] || [],
    baseMap = new Map(),
    curMap = new Map(),
    rustMap = new Map()
  if (!baseArr.length || !curArr.length) {
    console.error(
      "Missing or empty section '" + suiteName + '/' + sec.key + "'"
    )
    return 1
  }
  for (let i = 0; i < baseArr.length; ++i) {
    baseMap.set(baseArr[i].id, baseArr[i])
  }
  for (let i = 0; i < curArr.length; ++i) {
    curMap.set(curArr[i].id, curArr[i])
  }
  if (sec.key === 'hix_native' && Array.isArray(currentData.hix_rust)) {
    for (let i = 0; i < currentData.hix_rust.length; ++i) {
      rustMap.set(currentData.hix_rust[i].id, currentData.hix_rust[i].us)
    }
  }
  let failures = 0
  for (let i = 0; i < baseArr.length; ++i) {
    if (!curMap.has(baseArr[i].id)) {
      console.error(
        padR(suiteName + '/' + sec.key + '/' + baseArr[i].id, 42) +
          ' ' +
          padL(baseArr[i][sec.field].toFixed(2), 10) +
          ' ' +
          padL('MISSING', 10) +
          ' ' +
          padL('-', 8) +
          '  FAIL(missing)'
      )
      ++failures
    }
  }
  for (let i = 0; i < curArr.length; ++i) {
    const item = curArr[i],
      curVal = item[sec.field],
      baseEntry = baseMap.get(item.id)
    if (!baseEntry) {
      console.log(
        padR(suiteName + '/' + sec.key + '/' + item.id, 42) +
          ' ' +
          padL('NEW', 10) +
          ' ' +
          padL(curVal.toFixed(2) + ' us', 12) +
          ' ' +
          padL('-', 8) +
          '  SKIP(new)'
      )
      continue
    }
    const baseVal = baseEntry[sec.field],
      factor = thresholdOverride ?? (baseVal >= 20 ? 1.2 : 1.25),
      limit =
        baseVal < 10
          ? Math.max(baseVal * factor, baseVal + 0.5)
          : baseVal * factor
    let status = 'PASS',
      ok = curVal <= limit
    if (!ok) {
      status = 'REGRESS'
      ++failures
    } else if (sec.compareOfficial && curVal > item.official_us * 1.05) {
      status = 'SLOWER_THAN_OFFICIAL'
      ok = false
      ++failures
    }
    let extra = sec.compareOfficial
      ? '  (vs official ' + item.official_us.toFixed(0) + ' us)'
      : ''
    if (!sec.compareOfficial && rustMap.has(item.id)) {
      const rustUs = rustMap.get(item.id)
      extra +=
        '  (rust ' +
        rustUs.toFixed(2) +
        ' us, ratio=' +
        (curVal / rustUs).toFixed(2) +
        'x)'
    }
    console.log(
      padR(suiteName + '/' + sec.key + '/' + item.id, 42) +
        ' ' +
        padL(baseVal.toFixed(2), 10) +
        ' ' +
        padL(curVal.toFixed(2), 10) +
        ' ' +
        padL(fmtDelta(baseVal, curVal), 8) +
        '  ' +
        status +
        extra
    )
  }
  return failures
}

const main = () => {
  const opts = parseArgs(process.argv.slice(2))
  let totalFailures = 0

  if (!opts.update) {
    console.log(
      padR('metric', 42) +
        ' ' +
        padL('base(us)', 10) +
        ' ' +
        padL('curr(us)', 10) +
        ' ' +
        padL('delta', 8) +
        '  status'
    )
  }

  for (let i = 0; i < SUITES.length; ++i) {
    const suite = SUITES[i]
    if (opts.only !== '' && suite.name !== opts.only) {
      continue
    }
    const current = runSuite(suite)
    if (opts.update) {
      const payload = {
        updated_at: new Date().toISOString(),
        platform: process.platform + '-' + process.arch,
        ...current
      }
      writeFileSync(suite.baseline, JSON.stringify(payload, null, 2) + '\n')
      console.log('Updated baseline: ' + suite.baseline)
      continue
    }
    if (!existsSync(suite.baseline)) {
      throw new Error(
        'Missing baseline ' +
          suite.baseline +
          '. Run `bun ./tool/perf_regress.js --update` first.'
      )
    }
    const baseline = JSON.parse(readFileSync(suite.baseline, 'utf8'))
    for (let j = 0; j < suite.sections.length; ++j) {
      totalFailures += checkSection(
        suite.name,
        suite.sections[j],
        baseline,
        current,
        opts.thresholdOverride
      )
    }
  }

  if (!opts.update) {
    if (totalFailures > 0) {
      console.error(
        '\nPerformance regression check FAILED (' + totalFailures + ' failures)'
      )
      process.exit(1)
    }
    console.log('\nPerformance regression check PASSED (0 regressions)')
  }
}

main()
