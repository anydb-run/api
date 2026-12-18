const moonExec = async (arg_li, cwd) => {
  const proc = Bun.spawn(['moon', ...arg_li], {
      cwd,
      env: { ...process.env, MOON_WORK: 'off' },
      stdout: 'pipe',
      stderr: 'pipe'
    }),
    [exitCode, stdout, stderr] = await Promise.all([
      proc.exited,
      new Response(proc.stdout).text(),
      new Response(proc.stderr).text()
    ])
  return { exitCode, stdout, stderr }
}

export default moonExec
