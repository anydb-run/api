///|
test "headers may contain padding and a priority prefix" {
  assert_eq(payload(b"\x02abcdeheader00", 40, true).to_owned(), b"header")
  assert_true((Some(payload(b"\x05a", 8, false)) catch { _ => None }) is None)
  assert_true((Some(payload(b"", 32, true)) catch { _ => None }) is None)
  assert_eq(u32(word(0x7fffffff), 0), 0x7fffffff)
}

///|
test "read DATA and WINDOW_UPDATE across every header and body split" {
  @exec.run_with_driver(@mock.MockDriver::new(), () => {
    let wire = b"\x00\x00\x03\x00\x01\x00\x00\x00\x03a\x00\xff\x00\x00\x04\x08\x00\x00\x00\x00\x00\x00\x01\x02\x03"
    for cut in 0..<=wire.length() {
      let (tx, rx) = @mock.mock_pipe()
      defer tx.close()
      defer rx.close()
      if cut > 0 {
        tx.write(wire[:cut])
      }
      if cut < wire.length() {
        tx.write(wire[cut:])
      }
      let reader = Reader::{ transport: rx, buf: b"", pos: 0, }
      let (kind, flags, stream, data) = reader.frame()
      assert_eq((kind, flags, stream), (0, 1, 3))
      let (kind2, _, stream2, window) = reader.frame()
      assert_eq((kind2, stream2), (8, 0))
      assert_eq(u32(window, 0), 0x10203)
      assert_eq(data.to_owned(), b"a\x00\xff")
      assert_true(reader.take(0).is_empty())
    }
  })
}

///|
test "duplex DATA flows before END_STREAM alongside a second request" {
  @exec.run_with_driver(@mock.MockDriver::new(), () => {
    let (client, server) = @mock.mock_pipe()
    defer client.close()
    let limits : @mux.Limits = {
      max_head_len: 1024,
      max_header_cnt: 10,
      max_body_len: 65536,
      head_timeout_ms: 500,
      read_timeout_ms: 500,
      write_timeout_ms: 500,
    }
    let drain = @sys.DrainTracker()
    let app = @srv.FnService((req, sink) => {
      sink.send_head(200, req.headers)
      while req.body.read_chunk() is Some(chunk) {
        if !sink.write_chunk(chunk) {
          break
        }
      }
    })
    @exec.with_task_group(tg => {
      tg.spawn_bg(() => serve_conn(server, "::1", app, limits, drain, _ => None))
      let reader = Reader::{ transport: client, buf: b"", pos: 0, }
      client.write(
        b"PRI * HTTP/2.0\r\n\r\nSM\r\n\r\n\x00\x00\x00\x04\x00\x00\x00\x00\x00",
      )
      let headers = b"\x83\x87\x84\x01\x01x"
      let tx = Writer::new(client)
      tx.frame(1, 4, 1, headers)
      tx.frame(0, 8, 1, b"\x01a\x00\xff0")
      for (sid, payload) in [(1, b"a\x00\xff"), (3, b"b"), (1, b"c")] {
        if sid == 3 {
          tx.frame(1, 4, 3, headers)
          tx.frame(0, 1, 3, b"b")
        } else if payload == b"c" {
          tx.frame(0, 1, 1, b"c")
        }
        for ;; {
          let (kind, flags, id, data) = reader.frame()
          assert_true(kind != 3)
          if kind == 0 && flags == 0 {
            assert_eq(id, sid)
            assert_eq(data.to_owned(), payload)
            break
          }
        }
      }
      tx.frame(7, 0, 0, b"\x00\x00\x00\x00\x00\x00\x00\x00")
    })
    assert_eq(drain.in_flight_reqs(), 0)
  })
}

///|
test "only the consuming stream regains credit, including padding" {
  @exec.run_with_driver(@mock.MockDriver::new(), () => {
    let (server, client) = @mock.mock_pipe()
    defer server.close()
    defer client.close()
    let writer = Writer::new(server)
    let slow = Stream::new(writer, false, false)
    let fast = Stream::new(writer, false, false)
    let block = Bytes::make(16384, b'\xff')
    for (id, s) in [(1, slow), (3, fast)] {
      s.receive(writer, id, 0, block, 65536)
      s.receive(writer, id, 0, block, 65536)
    }
    assert_eq(slow.receive_window, 32767)
    assert_eq(fast.receive_window, 32767)
    assert_true(fast.pull(writer, 3, 0) is Some(data) && data.length() == 32768)
    let reader = Reader::{ transport: client, buf: b"", pos: 0, }
    let (kind, _, sid, incr) = reader.frame()
    assert_eq((kind, sid, u32(incr, 0)), (8, 3, 32768))
    assert_eq(fast.receive_window, 65535)
    assert_eq(slow.receive_window, 32767)
    slow.receive(writer, 1, 8, b"\x02a00", 65536)
    let (_, _, id, pad) = reader.frame()
    assert_eq((id, u32(pad, 0)), (1, 3))
    assert_true(slow.pull(writer, 1, 0) is Some(data) && data.length() == 32769)
    assert_eq(slow.receive_window, 65535)
  })
}

///|
test "a blocked response times out independently while the reader services another stream" {
  @exec.run_with_driver(@mock.MockDriver::new(), () => {
    let (client, server) = @mock.mock_pipe()
    defer client.close()
    let limits : @mux.Limits = {
      max_head_len: 1024,
      max_header_cnt: 10,
      max_body_len: 65536,
      head_timeout_ms: 500,
      read_timeout_ms: 2,
      write_timeout_ms: 5,
    }
    let app = @srv.FnService((req, sink) => {
      sink.send_head(200, req.headers)
      ignore(sink.write_chunk(b"ok"))
    })
    let drain = @sys.DrainTracker()
    @exec.with_task_group(tg => {
      tg.spawn_bg(() => serve_conn(server, "::1", app, limits, drain, _ => None))
      let reader = Reader::{ transport: client, buf: b"", pos: 0, }
      let tx = Writer::new(client)
      client.write(b"PRI * HTTP/2.0\r\n\r\nSM\r\n\r\n")
      tx.frame(4, 0, 0, b"\x00\x04\x00\x00\x00\x00") // initial window zero
      let headers = b"\x83\x87\x84\x01\x01x"
      tx.frame(1, 5, 1, headers)
      tx.frame(1, 5, 3, headers)
      tx.frame(8, 0, 3, word(2))
      let mut progress = false
      for ;; {
        let (kind, flags, id, data) = reader.frame()
        if kind == 0 && flags == 0 {
          assert_eq((id, data.to_owned()), (3, b"ok"))
          progress = true
        }
        if kind == 3 {
          assert_true(progress)
          assert_eq((id, u32(data, 0)), (1, 8))
          break
        }
      }
      tx.frame(6, 0, 0, b"12345678")
      guard reader.frame() is (6, 1, 0, pong) else { fail("missing PING ACK") }
      assert_eq(pong.to_owned(), b"12345678")
      tx.frame(7, 0, 0, b"\x00\x00\x00\x00\x00\x00\x00\x00")
    })
    assert_eq(drain.in_flight_reqs(), 0)
  })
}

///|
test "an active response does not exempt a partial incoming frame from its deadline" {
  @exec.run_with_driver(@mock.MockDriver::new(), () => {
    let (client, server) = @mock.mock_pipe()
    defer client.close()
    defer server.close()
    let reader = Reader::{ transport: server, buf: b"", pos: 0, }
    let streams = Map([(1, Stream::new(Writer::new(server), true, false))])
    client.write(b"\x00\x00\x04\x08\x00\x00\x00\x00\x01\x00")
    let expired = try {
      ignore(reader.next_frame(2, streams))
      false
    } catch {
      @exec.TimeoutError => true
      err => raise err
    }
    assert_true(expired)
  })
}
