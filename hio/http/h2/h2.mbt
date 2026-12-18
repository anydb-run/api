///|
async fn Writer::settings(
  self : Writer,
  data : BytesView,
  streams : Map[Int32, Stream],
) -> Unit {
  guard data.length() % 6 == 0 else { fail("settings size") }
  for i = 0; i < data.length(); i = i + 6 {
    let k = (data[i].to_int() << 8) | data[i + 1].to_int()
    let v = u32(data, i + 2)
    match k {
      2 => if v != 0 && v != 1 { fail("enable push") }
      4 => {
        guard v >= 0 else { fail("invalid window") }
        for s in streams.values() {
          let delta = v - self.initial
          guard delta <= 0 || s.window <= 0x7fffffff - delta else {
            fail("window overflow")
          }
          s.window += delta
        }
        self.initial = v
        self.credit.broadcast()
      }
      5 => if v < 16384 || v > 16777215 { fail("max frame size") }
      _ => ()
    }
  }
  self.frame(4, 1, 0, b"")
}

///|
/// Serve one ALPN-selected TLS connection on the current worker.
pub async fn serve_conn(
  transport : &@trait.Transport,
  peer : String,
  service : &@srv.Service,
  cfg : @mux.Limits,
  drain : @sys.DrainTracker,
  env : (String) -> String?,
) -> Unit {
  defer transport.close()
  let reader = Reader::{ transport, buf: b"", pos: 0, }
  let writer = Writer::new(transport, write_timeout_ms=cfg.write_timeout_ms)
  let decoder = @mux.Decoder::new(h3=false)
  let streams : Map[Int32, Stream] = Map([])
  let timeout = cfg.head_timeout_ms
  @mux.with_read_timeout(timeout, () => {
    guard reader.take(24).equal_to_bytes(b"PRI * HTTP/2.0\r\n\r\nSM\r\n\r\n") else {
      fail("HTTP/2 preface")
    }
    writer.frame(4, 0, 0, b"\x00\x03\x00\x00\x00\x40")
    guard reader.frame() is (4, flags, 0, settings) && (flags & 1) == 0 else {
      fail("expected SETTINGS")
    }
    writer.settings(settings, streams)
  })
  let mut high = 0
  let mut uncredited = 0
  let budget = @mux.BodyBudget::new(cfg.max_body_len)
  @exec.with_task_group(tg => {
    while !drain.is_draining() {
      let (kind, flags, id, data) = reader.next_frame(
        cfg.read_timeout_ms,
        streams,
      )
      let last = (flags & 1) != 0
      match kind {
        4 => {
          guard id == 0 && (!last || data.is_empty()) else {
            fail("bad SETTINGS")
          }
          if !last {
            writer.settings(data, streams)
          }
          continue
        }
        6 => {
          guard id == 0 && data.length() == 8 else { fail("bad PING") }
          if !last {
            writer.frame(6, 1, 0, data)
          }
          continue
        }
        7 => break
        8 => {
          guard data.length() == 4 else { fail("bad WINDOW_UPDATE") }
          let inc = u32(data, 0) & 0x7fffffff
          guard inc > 0 else { fail("zero window update") }
          if id == 0 {
            guard writer.window <= 0x7fffffff - inc else {
              fail("window overflow")
            }
            let blocked = writer.window <= 0
            writer.window += inc
            if blocked {
              writer.credit.broadcast()
            }
          } else if streams.get(id) is Some(s) {
            guard s.window <= 0x7fffffff - inc else { fail("window overflow") }
            let blocked = s.window <= 0
            s.window += inc
            if blocked && s.window > 0 {
              writer.credit.broadcast()
            }
          }
          continue
        }
        3 => {
          guard id > 0 && id <= high && data.length() == 4 else {
            fail("bad RST")
          }
          if streams.get(id) is Some(s) {
            s.reset = true
            writer.credit.broadcast()
            s.ready.signal()
            streams.remove(id)
          }
          continue
        }
        1 => {
          guard id > high && id % 2 == 1 && streams.length() < 64 else {
            fail("stream limit or order")
          }
          high = id
          let first = payload(data, flags, true)
          let section : BytesView = if (flags & 4) != 0 {
            first
          } else {
            guard first.length() <= cfg.max_head_len else {
              fail("header limit")
            }
            let block = Buffer(capacity=first.length())
            block.write_bytesview(first)
            @mux.with_read_timeout(timeout, () => {
              for _ in 0..<32 {
                guard reader.frame() is (9, f, sid, more) &&
                  sid == id &&
                  more.length() <= cfg.max_head_len - block.length() else {
                  fail("invalid CONTINUATION")
                }
                block.write_bytesview(more)
                if (f & 4) != 0 {
                  return
                }
              }
              fail("too many fragments")
            })
            block.to_bytes()[:]
          }
          let fields = decoder.decode(
            section,
            cfg.max_head_len,
            cfg.max_header_cnt,
          )
          let req = match @mux.read_head(fields, peer, env, h3=false) {
            Ok(request) => Some(request)
            Err(reply) => {
              writer.frame(1, 5, id, reply) // END_HEADERS | END_STREAM
              if last {
                continue
              }
              None
            }
          }
          let s = Stream::new(writer, last, req is None)
          streams[id] = s
          guard req is Some(request) else { continue }
          tg.spawn_bg(
            () => {
              if s.reset {
                return
              }
              drain.on_req_start()
              defer drain.on_req_end()
              @mux.dispatch(
                service,
                request,
                budget,
                h3=false,
                empty=last,
                pull=() => s.pull(writer, id, cfg.read_timeout_ms),
                send=(h, b, end) => writer.send(s, id, h, b, end),
              ) catch {
                _ =>
                  if !s.reset {
                    s.reset = true
                    writer.frame(3, 0, id, word(2))
                  }
              }
              s.replied = true
              s.body.reset()
              if s.ended || s.reset {
                streams.remove(id)
              } else {
                s.refund(writer, id)
              }
            },
            allow_failure=true,
          )
        }
        0 => {
          guard id > 0 && id <= high && id % 2 == 1 else {
            fail("invalid DATA stream")
          }
          // Account for padding and DATA already in flight at reset, even
          // when this stream no longer has a reader.
          uncredited += data.length()
          guard uncredited <= 65535 else { fail("connection window") }
          if uncredited >= 32768 {
            writer.frame(8, 0, 0, word(uncredited))
            uncredited = 0
          }
          guard streams.get(id) is Some(s) else { continue }
          guard !s.ended else { fail("DATA after END_STREAM") }
          s.receive(writer, id, flags, data, cfg.max_body_len)
          if s.reset || (s.ended && s.replied) {
            streams.remove(id)
          }
        }
        5 | 9 => fail("unexpected frame")
        _ => continue
      }
    }
    tg.return_immediately()
  })
}
