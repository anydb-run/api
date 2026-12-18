const RESET = '\x1b[0m',
  wrap = (code) => (str) => '\x1b[' + code + 'm' + str + RESET,
  yellow = wrap(33),
  red = wrap(31),
  blue = wrap(34)

export const cyan = wrap(36),
  green = wrap(32),
  gray = wrap(90),
  cyanLog = (msg) => console.log(cyan(msg)),
  greenLog = (msg) => console.log(green(msg)),
  yellowLog = (msg) => console.log(yellow(msg)),
  grayLog = (msg) => console.log(gray(msg)),
  blueLog = (msg) => console.log(blue(msg)),
  WARN = (msg) => console.error(yellow(msg)),
  ERR = (msg) => console.error(red(msg))
