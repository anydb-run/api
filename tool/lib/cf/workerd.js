import { ROOT } from '../moonRun.js'

const SLEEP_STEP_MS = 150,
  sleepMs = (ms) => new Promise((resolve) => setTimeout(resolve, ms)),
  capnpStr = (val) => JSON.stringify(String(val))

export const workerdBin = () => {
    if (process.env.WORKERD) return process.env.WORKERD
    try {
      // Spawn the binary directly so stop() signals the server itself.
      return require('workerd').default
    } catch (err) {
      const bin = Bun.which('workerd')
      if (bin) return bin
      throw err
    }
  },
  capnpRender = (base_capnp, env_entry_li) => {
    const lines = env_entry_li
      .map(
        ([name, value]) =>
          '          ( name = ' +
          capnpStr(name) +
          ', text = ' +
          capnpStr(value) +
          ' )'
      )
      .join(',\n')
    if (!lines) return base_capnp
    const marker = '        bindings = [',
      rendered = base_capnp.replace(marker, marker + '\n' + lines)
    if (rendered === base_capnp) {
      throw new Error('failed to inject bindings into workerd.capnp')
    }
    return rendered
  },
  workerdStart = async (
    capnp_path,
    ready_url,
    timeout_ms = 10000,
    cwd = ROOT
  ) => {
    const bin = workerdBin(),
      proc = Bun.spawn([bin, 'serve', capnp_path], {
        cwd,
        stdout: 'inherit',
        stderr: 'inherit'
      }),
      stop = async () => {
        try {
          proc.kill()
        } catch {}
        await proc.exited
      },
      deadline = Date.now() + timeout_ms
    while (Date.now() < deadline) {
      if (proc.exitCode !== null) {
        throw new Error('workerd exited before readiness: ' + proc.exitCode)
      }
      try {
        const resp = await fetch(ready_url)
        if (resp.status > 0) return [proc, stop]
      } catch {}
      await sleepMs(SLEEP_STEP_MS)
    }
    await stop()
    throw new Error('workerd failed to become ready at ' + ready_url)
  },
  workerdServe = async (capnp_path, cwd = ROOT, onCleanup = null) => {
    let proc = null,
      stopping = false
    const onSignal = () => {
      stopping = true
      if (proc) {
        try {
          proc.kill()
        } catch {}
      }
    }
    process.on('SIGINT', onSignal)
    process.on('SIGTERM', onSignal)
    try {
      proc = Bun.spawn([workerdBin(), 'serve', capnp_path], {
        cwd,
        stdout: 'inherit',
        stderr: 'inherit'
      })
      const code = await proc.exited
      if (!stopping && code !== 0) process.exitCode = code
    } finally {
      process.off('SIGINT', onSignal)
      process.off('SIGTERM', onSignal)
      if (onCleanup) await onCleanup()
    }
  }
