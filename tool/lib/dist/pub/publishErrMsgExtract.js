const publishErrMsgExtract = (output) => {
  const line_li = output
    .split('\n')
    .map((line) => line.trim())
    .filter(
      (line) =>
        line.startsWith('Server status:') ||
        line.startsWith('Error:') ||
        line.startsWith('error:')
    )
  return line_li.length > 0 ? line_li.join('\n') : output.trim()
}

export default publishErrMsgExtract
