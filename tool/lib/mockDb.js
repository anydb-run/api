import { createServer } from 'node:net'

const pgFrame = (tag, payload) => {
    const out = Buffer.allocUnsafe(5 + payload.length)
    out.writeUInt8(tag.charCodeAt(0), 0)
    out.writeInt32BE(4 + payload.length, 1)
    payload.copy(out, 5)
    return out
  },
  pgAuthOk = () => pgFrame('R', Buffer.alloc(4)),
  pgRowDesc = (name, oid) => {
    const name_buf = Buffer.from(name + '\0', 'utf8'),
      p = Buffer.allocUnsafe(2 + name_buf.length + 18)
    let off = 0
    p.writeUInt16BE(1, off)
    off += 2
    name_buf.copy(p, off)
    off += name_buf.length
    p.writeInt32BE(0, off)
    off += 4
    p.writeInt16BE(0, off)
    off += 2
    p.writeInt32BE(oid, off)
    off += 4
    p.writeInt16BE(-1, off)
    off += 2
    p.writeInt32BE(-1, off)
    off += 4
    p.writeInt16BE(0, off)
    return pgFrame('T', p)
  },
  pgDataRow = (val) => {
    const v_buf = Buffer.from(val, 'utf8'),
      p = Buffer.allocUnsafe(6 + v_buf.length)
    p.writeUInt16BE(1, 0)
    p.writeInt32BE(v_buf.length, 2)
    v_buf.copy(p, 6)
    return pgFrame('D', p)
  },
  pgCmdComplete = (tag) => pgFrame('C', Buffer.from(tag + '\0', 'utf8')),
  pgReady = () => pgFrame('Z', Buffer.from('I', 'utf8'))

export const freePort = () => {
    const srv = Bun.listen({
        hostname: '127.0.0.1',
        port: 0,
        socket: { data: () => {} }
      }),
      port = srv.port
    srv.stop()
    return port
  },
  startSlowTcpServer = () =>
    new Promise((resolve) => {
      const srv = createServer((socket) => {
        socket.on('error', () => {})
      })
      srv.listen(0, '127.0.0.1', () =>
        resolve({ server: srv, port: srv.address().port })
      )
    }),
  startMockPgServer = ({ version = 'PostgreSQL 19.0 (mock)', onQuery } = {}) =>
    new Promise((resolve) => {
      const srv = createServer((socket) => {
        let buf = Buffer.alloc(0),
          startup_done = false,
          last_param = null
        socket.on('error', () => {})
        socket.on('data', async (chunk) => {
          buf = Buffer.concat([buf, chunk])
          if (!startup_done) {
            if (buf.length < 4) return
            const len = buf.readInt32BE(0)
            if (buf.length < len) return
            buf = buf.subarray(len)
            startup_done = true
            socket.write(Buffer.concat([pgAuthOk(), pgReady()]))
          }
          while (buf.length >= 5) {
            const tag = String.fromCharCode(buf[0]),
              len = buf.readInt32BE(1),
              total = 1 + len
            if (buf.length < total) break
            const payload = buf.subarray(5, total)
            buf = buf.subarray(total)
            if (onQuery && (tag === 'Q' || tag === 'P')) {
              const start = tag === 'Q' ? 0 : payload.indexOf(0) + 1
              socket.pause()
              await onQuery(
                payload.subarray(start, payload.indexOf(0, start)).toString()
              )
              socket.resume()
            }
            if (tag === 'X') {
              socket.end()
              return
            } else if (tag === 'Q') {
              socket.write(
                Buffer.concat([
                  pgRowDesc('version', 25),
                  pgDataRow(version),
                  pgCmdComplete('SELECT 1'),
                  pgReady()
                ])
              )
            } else if (tag === 'P') {
              socket.write(pgFrame('1', Buffer.alloc(0)))
            } else if (tag === 'D') {
              socket.write(
                Buffer.concat([
                  pgFrame('t', Buffer.from([0, 0])),
                  pgRowDesc('version', 25)
                ])
              )
            } else if (tag === 'B') {
              last_param = null
              const p0 = payload.indexOf(0) + 1,
                p1 = payload.indexOf(0, p0) + 1,
                after_stmt = payload.subarray(p1)
              if (after_stmt.length >= 2) {
                const fmt_cnt = after_stmt.readUInt16BE(0),
                  val_off = 2 + fmt_cnt * 2
                if (after_stmt.length >= val_off + 2) {
                  const param_cnt = after_stmt.readUInt16BE(val_off)
                  if (param_cnt > 0 && after_stmt.length >= val_off + 6) {
                    const plen = after_stmt.readInt32BE(val_off + 2)
                    if (plen > 0 && after_stmt.length >= val_off + 6 + plen) {
                      last_param = after_stmt
                        .subarray(val_off + 6, val_off + 6 + plen)
                        .toString('utf8')
                    }
                  }
                }
              }
              socket.write(pgFrame('2', Buffer.alloc(0)))
            } else if (tag === 'E') {
              socket.write(
                Buffer.concat([
                  pgDataRow(last_param ?? version),
                  pgCmdComplete('SELECT 1')
                ])
              )
            } else if (tag === 'S') {
              socket.write(pgReady())
            }
          }
        })
      })
      srv.listen(0, '127.0.0.1', () =>
        resolve({ server: srv, port: srv.address().port })
      )
    }),
  startMockVkServer = ({ version = '8.1.0', onInfo } = {}) =>
    new Promise((resolve) => {
      const kv = new Map()
      const srv = createServer((socket) => {
        let buf = Buffer.alloc(0)
        socket.on('error', () => {})
        socket.on('data', async (chunk) => {
          buf = Buffer.concat([buf, chunk])
          while (buf.length > 0 && buf[0] === 42) {
            const hdr_end = buf.indexOf('\r\n')
            if (hdr_end < 0) break
            const cnt = Number(buf.subarray(1, hdr_end).toString())
            let cur = buf.subarray(hdr_end + 2),
              incomplete = false
            const args = []
            for (let i = 0; i < cnt; ++i) {
              if (cur.length === 0 || cur[0] !== 36) {
                incomplete = true
                break
              }
              const l_end = cur.indexOf('\r\n')
              if (l_end < 0) {
                incomplete = true
                break
              }
              const blen = Number(cur.subarray(1, l_end).toString()),
                body = cur.subarray(l_end + 2)
              if (body.length < blen + 2) {
                incomplete = true
                break
              }
              args.push(body.subarray(0, blen))
              cur = body.subarray(blen + 2)
            }
            if (incomplete) break
            buf = cur
            const cmd = (args[0] ? args[0].toString('utf8') : '').toUpperCase()
            if (cmd === 'HELLO') {
              socket.write('%1\r\n$6\r\nserver\r\n$6\r\nvalkey\r\n')
            } else if (cmd === 'INFO') {
              if (onInfo) {
                socket.pause()
                await onInfo(args[1]?.toString())
                socket.resume()
              }
              const body =
                '# Server\r\nredis_version:7.2.4\r\nvalkey_version:' +
                version +
                '\r\n'
              socket.write(
                '$' + Buffer.byteLength(body) + '\r\n' + body + '\r\n'
              )
            } else if (cmd === 'PING') {
              socket.write('+PONG\r\n')
            } else if (cmd === 'SET') {
              kv.set(args[1].toString('latin1'), args[2])
              socket.write('+OK\r\n')
            } else if (cmd === 'GET') {
              const v = kv.get(args[1].toString('latin1'))
              if (v === undefined) {
                socket.write('_\r\n')
              } else {
                socket.write(
                  Buffer.concat([
                    Buffer.from(`$${v.length}\r\n`, 'ascii'),
                    v,
                    Buffer.from('\r\n', 'ascii')
                  ])
                )
              }
            } else if (cmd === 'INCR') {
              const key = args[1].toString('latin1'),
                prev = kv.get(key),
                next = Number(prev ? prev.toString('utf8') : '0') + 1
              kv.set(key, Buffer.from(String(next), 'utf8'))
              socket.write(`:${next}\r\n`)
            } else {
              socket.write('+OK\r\n')
            }
          }
        })
      })
      srv.listen(0, '127.0.0.1', () =>
        resolve({ server: srv, port: srv.address().port })
      )
    }),
  closeTcpServer = (srv) =>
    new Promise((resolve) => {
      srv.server.closeAllConnections?.()
      srv.server.close(resolve)
    })
