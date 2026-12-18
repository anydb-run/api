#!/usr/bin/env -S bun
import { resolve } from 'node:path'
import readmeSync, {
  SYNC_TOTAL,
  SYNC_UPDATED
} from './lib/readme/readmeSync.js'

const target = resolve(Bun.argv[2] ?? '.'),
  res = await readmeSync(target)

console.log(
  'README.mdt 扫描 ' +
    res[SYNC_TOTAL] +
    ' 个，更新 ' +
    res[SYNC_UPDATED] +
    ' 个'
)
