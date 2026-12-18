const minifyFile = async (abs_path) => {
  const res = await Bun.build({
    entrypoints: [abs_path],
    minify: true,
    format: 'esm',
    packages: 'external',
    external: ['*'],
    target: 'browser'
  })
  if (!res.success || !res.outputs[0]) {
    const msg = res.logs.map((l) => l.message).join('; ') || abs_path
    throw new Error('minifyFile failed for ' + abs_path + ': ' + msg)
  }
  return await res.outputs[0].text()
}

export { minifyFile }
