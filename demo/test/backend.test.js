import { afterAll, afterEach, expect, test } from 'bun:test'
import { existsSync, readFileSync, rmSync } from 'node:fs'
import { join } from 'node:path'
import { bytes, str, struct, u32, u8, vec } from '@i18n.site/icode/encode.js'
import { ART_ABS, pkgBuild } from '../../tool/lib/build.js'
import { workerdStart } from '../../tool/lib/cf/workerd.js'
import {
  closeTcpServer,
  freePort,
  startMockPgServer,
  startMockVkServer
} from '../../tool/lib/mockDb.js'
import { ROOT } from '../../tool/lib/moonRun.js'
import {
  ERR_PAYLOAD,
  ERR_STATE,
  STATE_ARGS_INVALID,
  STATE_CAPTCHA,
  STATE_NEED_SIGNIN,
  setCaptcha,
  setFetch,
  statusOf
} from '../gen/js/hix/_.js'
import { versions } from '../gen/js/home.js'
import {
  DEMO_ERR_EMPTY_TITLE,
  DEMO_ERR_NOT_FOUND,
  checkTitle,
  echo,
  guestInfo,
  login,
  progress,
  secretAction,
  uidLookupCount,
  userInfo,
  who
} from '../gen/js/demo.js'
import {
  BUILD_DIR,
  buildAppWorker,
  stageWorkerdDir,
  workerEnv
} from '../gen/cf/stage.js'

const STATE_FOUND = 0,
  STATE_NOT_CONFIGURED = 1,
  STATE_UNAVAILABLE = 2,
  CALL_LI = struct([vec(u32), vec(str), vec(bytes), vec(struct([u8, bytes]))])

let native_bin, worker_modules

const test_dir = join(BUILD_DIR, 'test-' + process.pid)
afterAll(() => rmSync(test_dir, { recursive: true, force: true }))
afterEach(() => {
  setFetch(null)
  setCaptcha(null)
})

const caught = async (p) => {
    try {
      await p
    } catch (e) {
      return e
    }
    throw new Error('expected promise to reject')
  },
  startNativeServer = async (extra_env = {}) => {
    if (!native_bin) {
      const artifacts = await pkgBuild(['demo/gen/native'], 'native')
      native_bin = artifacts.find((art) => art[ART_ABS].endsWith('.exe'))?.[
        ART_ABS
      ]
      if (!native_bin) throw new Error('missing demo/gen/native executable')
    }
    const ready = join(
      ROOT,
      '_build/demo_native_' + process.pid + '_' + freePort() + '.port'
    )
    rmSync(ready, { force: true })
    const proc = Bun.spawn([native_bin], {
        cwd: ROOT,
        env: {
          ...process.env,
          PG_URL: '',
          VK_URL: '',
          HOST: '127.0.0.1',
          PORT: '0',
          READY_FILE: ready,
          ...extra_env
        },
        stdout: 'ignore',
        stderr: 'inherit'
      }),
      stop = async () => {
        try {
          proc.kill('SIGTERM')
        } catch {}
        await proc.exited
        rmSync(ready, { force: true })
      }
    let port = ''
    for (let i = 0; i < 60; ++i) {
      if (existsSync(ready)) {
        port = readFileSync(ready, 'utf8').trim()
        if (port) break
      }
      await Bun.sleep(100)
    }
    if (!port) {
      await stop()
      throw new Error('demo/gen/native failed to become ready')
    }
    return ['http://127.0.0.1:' + port, stop]
  },
  startWorkerdServer = async (extra_env = {}) => {
    const addr = '127.0.0.1:' + freePort(),
      base = 'http://' + addr,
      env = await workerEnv('test', extra_env)
    worker_modules ??= await buildAppWorker()
    const path = stageWorkerdDir(test_dir, worker_modules, addr, env)
    const [, stop] = await workerdStart(path, base + '/health', 15000, test_dir)
    return [base, stop]
  }

for (const [runtime, start] of [
  ['native', startNativeServer],
  ['workerd', startWorkerdServer]
]) {
  test(
    runtime + ' serves pure API routes, CORS, batching, uid cache, cookie, stream, captcha, and errors',
    async () => {
      const [base, stop] = await start()
      try {
        // 1. /health and 404 on unknown GET
        const health = await fetch(base + '/health')
        expect(health.status).toBe(200)
        expect(await health.text()).toBe('ok')
        expect((await fetch(base + '/unknown')).status).toBe(404)

        // CORS preflight
        const preflight = await fetch(base + '/', {
          method: 'OPTIONS',
          headers: {
            Origin: 'http://127.0.0.1:3000',
            'Access-Control-Request-Method': 'PUT',
            'Access-Control-Request-Headers': 'x-demo-uid'
          }
        })
        expect(preflight.status).toBe(204)

        // 2. Solo call hits PUT /<uri>; cross-module microtask batch hits ONE PUT /
        const requests = []
        setFetch(async (url, init) => {
          const resp = await fetch(url, init)
          requests.push({
            url: String(url),
            setCookie: resp.headers.get('set-cookie') || ''
          })
          return resp
        })

        expect(await echo('solo', [1, 2], { base })).toEqual(['solo', 3])
        expect(requests.length).toBe(1)
        expect(requests[0].url).toBe(base + '/demo/echo')

        requests.length = 0
        const [verRes, echoRes, whoRes] = await Promise.all([
          versions(5000, { base }),
          echo('hi', [1, 2, 3], { base }),
          who({ base })
        ])
        expect(requests.length).toBe(1)
        expect(requests[0].url).toBe(base + '/')
        expect(verRes).toEqual([STATE_NOT_CONFIGURED, '', STATE_NOT_CONFIGURED, ''])
        expect(echoRes).toEqual(['hi', 6])
        expect(whoRes[0]).toHaveLength(22)
        if (runtime === 'native') {
          expect(whoRes[1]).toBe('127.0.0.1')
        } else {
          expect(typeof whoRes[1]).toBe('string')
        }
        const whoProxied = await who({
          base,
          headers: { 'x-forwarded-for': '203.0.113.9' }
        })
        expect(whoProxied[1]).toBe('203.0.113.9')

        // 3. Unified Uid + GuestUid single lookup per batch
        const authHdr = { 'x-demo-uid': '42' }
        const [g1, u1, cnt1] = await Promise.all([
          guestInfo({ base, headers: authHdr }),
          userInfo({ base, headers: authHdr }),
          uidLookupCount({ base, headers: authHdr })
        ])
        expect([g1, u1, cnt1]).toEqual([42, 42, 1])

        const [gRes, uRes] = await Promise.allSettled([
          guestInfo({ base }),
          userInfo({ base })
        ])
        expect(gRes.status).toBe('fulfilled')
        expect(gRes.value).toBe(0)
        expect(uRes.status).toBe('rejected')
        expect(statusOf(uRes.reason)[ERR_STATE]).toBe(STATE_NEED_SIGNIN)

        // 4. SetCookie write-head barrier even inside a batch
        requests.length = 0
        const [loginMsg, echoAfter] = await Promise.all([
          login('alice', { base }),
          echo('after', [7], { base })
        ])
        expect(loginMsg).toBe('hello, alice')
        expect(echoAfter).toEqual(['after', 7])
        expect(requests.length).toBe(1)
        expect(requests[0].setCookie).toContain('sid=alice;')

        // 5. Business errors (DemoErr)
        expect(await checkTitle('  hello  ', { base })).toBe('hello')
        expect(await caught(checkTitle('   ', { base }))).toBe(
          DEMO_ERR_EMPTY_TITLE
        )
        expect(await caught(checkTitle('missing', { base }))).toBe(
          DEMO_ERR_NOT_FOUND
        )

        // 6. StreamTx + AbortSignal
        const got = []
        for await (const item of progress(4, 1, { base })) got.push(item)
        expect(got).toEqual([0, 1, 2, 3])

        const ac = new AbortController()
        const abortedItems = []
        const streamErr = await caught(
          (async () => {
            for await (const item of progress(20, 10, {
              base,
              signal: ac.signal
            })) {
              abortedItems.push(item)
              ac.abort()
            }
          })()
        )
        expect(streamErr.name).toBe('AbortError')
        expect(abortedItems).toEqual([0])

        // 7. Captcha endpoint + solo reqCap + multi-call batch rejection
        const capPost = await fetch(base + '/captcha', { method: 'POST' })
        expect(capPost.status).toBe(200)
        expect((await capPost.bytes()).length).toBeGreaterThan(16)

        const unsolv = await caught(secretAction('ok', { base }))
        expect(statusOf(unsolv)[ERR_STATE]).toBe(STATE_CAPTCHA)
        expect(statusOf(unsolv)[ERR_PAYLOAD].length).toBeGreaterThan(16)

        let inPlaceCh = null
        setCaptcha(async (_ch, _signal, submit) => {
          inPlaceCh = await submit(new Uint8Array([1, 2, 3]))
        })
        const abErr = await caught(secretAction('ok', { base }))
        expect(abErr.name).toBe('AbortError')
        expect(inPlaceCh).toBeInstanceOf(Uint8Array)
        expect(inPlaceCh.length).toBeGreaterThan(16)

        // Raw multi-call batch containing captcha endpoint must be rejected with STATE_ARGS_INVALID
        const badBatchResp = await fetch(base + '/', {
          method: 'PUT',
          body: CALL_LI([
            [1, 2],
            ['demo/secret_action', 'demo/who'],
            [new Uint8Array([0]), new Uint8Array()],
            []
          ])
        })
        const badBytes = await badBatchResp.bytes()
        expect(badBytes[0]).toBe(0)
        expect(badBytes[1]).toBe(STATE_ARGS_INVALID)
      } finally {
        await stop()
      }
    },
    90000
  )

  test(
    runtime + ' queries both servers before either replies, with peer failover',
    async () => {
      let release,
        timer,
        expired = false
      const gate = new Promise((resolve) => {
          release = resolve
        }),
        seen = new Set(),
        arrive = (query) => {
          if (!seen.size) {
            timer = setTimeout(() => {
              expired = true
              release()
            }, 2000)
          }
          seen.add(query)
          if (seen.size === 2) {
            clearTimeout(timer)
            release()
          }
          return gate
        },
        pgVersion = 'PostgreSQL 19.0 ' + 'x'.repeat(140),
        pg = await startMockPgServer({ version: pgVersion, onQuery: arrive }),
        vk = await startMockVkServer({ onInfo: arrive }),
        dead = freePort()
      try {
        const [base, stop] = await start({
          PG_URL:
            'postgres://demo@127.0.0.1:' +
            dead +
            ',127.0.0.1:' +
            pg.port +
            '/demo',
          VK_URL:
            'valkey://127.0.0.1:' +
            dead +
            ', valkey://127.0.0.1:' +
            vk.port +
            ','
        })
        try {
          const result = await versions(5000, { base })
          expect(seen).toEqual(new Set(['SELECT version()', 'server']))
          expect(expired).toBe(false)
          expect(result).toEqual([
            STATE_FOUND,
            pgVersion,
            STATE_FOUND,
            '8.1.0'
          ])
        } finally {
          await stop()
        }
      } finally {
        clearTimeout(timer)
        release()
        await Promise.all([closeTcpServer(pg), closeTcpServer(vk)])
      }
    },
    15000
  )

  test(
    runtime + ' isolates connection failures',
    async () => {
      const vk = await startMockVkServer()
      try {
        const [base, stop] = await start({
          PG_URL: 'bad://user:secret@host/demo',
          VK_URL: 'redis://127.0.0.1:' + vk.port
        })
        try {
          expect(await versions(5000, { base })).toEqual([
            STATE_UNAVAILABLE,
            '',
            STATE_FOUND,
            '8.1.0'
          ])
        } finally {
          await stop()
        }
      } finally {
        await closeTcpServer(vk)
      }
    },
    15000
  )

  if (process.env.DEMO_PG_VERSION && process.env.DEMO_VK_VERSION) {
    test(
      runtime + ' reads live PostgreSQL and Valkey versions',
      async () => {
        const { PG_URL, VK_URL } = process.env,
          [base, stop] = await start({ PG_URL, VK_URL })
        try {
          const result = await versions(5000, { base })
          expect(result).toEqual([
            STATE_FOUND,
            process.env.DEMO_PG_VERSION,
            STATE_FOUND,
            process.env.DEMO_VK_VERSION
          ])
        } finally {
          await stop()
        }
      },
      15000
    )
  }
}
