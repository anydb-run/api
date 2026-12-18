#!/usr/bin/env bun
import { cmdRun, pkgArgLi, targetGroups, targetsRun } from './lib/moonRun.js'

const pkg_li = pkgArgLi('Usage: ./tool/verify.js [packages..]')

cmdRun(['moon', 'fmt', ...pkg_li])
cmdRun(['moon', 'info', ...pkg_li])

targetsRun(await targetGroups(pkg_li), (target, li) => {
  cmdRun(['moon', 'check', '--deny-warn', '--target', target, ...li])
  cmdRun(['moon', 'test', '--target', target, ...li])
})

cmdRun(['moon', 'ide', 'analyze', ...pkg_li])
cmdRun(['git', 'diff', '--stat', '--', '*.mbti'])
