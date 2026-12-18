import { ERR } from './log.js'

const errExit = (msg) => {
  ERR(msg)
  process.exit(1)
}

export default errExit
