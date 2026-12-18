///|
const MAX_DRAIN_UNREAD_BYTES : Int32 = 65536

///|
const STATUS_EXPECTATION_FAILED : Int32 = 417

///|
async fn handle_one_request(
  service : &@srv.Service,
  req : @srv.Request,
  sink : H1RespSink,
  on_req_start : () -> Unit,
  on_req_end : () -> Unit,
) -> Bool {
  on_req_start()
  defer on_req_end()
  try {
    service.handle(req, sink)
    if !sink.finished && !sink.closed {
      @srv.RespSink::finish(sink)
    }
  } catch {
    err => {
      if !sink.head_sent {
        let status = match err {
          @srv.HttpError::BodyTooLarge(_) => @base.STATUS_PAYLOAD_TOO_LARGE
          @srv.HttpError::BadRequest(_) => @base.STATUS_BAD_REQUEST
          _ => return true
        }
        sink.force_close = true
        @srv.send_empty(sink, status) catch {
          _ => ()
        }
      }
      return true
    }
  }
  false
}

///|
async fn reject_head(
  transport : &@trait.Transport,
  buf : @buf.ByteBuf,
  status : Int32,
  emit_date~ : Bool = false,
) -> Unit {
  let sink = H1RespSink::new(transport, buf, true, false, None, emit_date~)
  @srv.send_empty(sink, status) catch {
    _ => ()
  }
}

///|
async fn serve_conn_loop(
  transport : &@trait.Transport,
  reader : H1Reader,
  write_buf : @buf.ByteBuf,
  peer_ip : String,
  service : &@srv.Service,
  cfg : H1Config,
  is_draining : () -> Bool,
  env : (String) -> String?,
  on_req_start : () -> Unit,
  on_req_end : () -> Unit,
) -> Unit {
  for ;; {
    if is_draining() {
      break
    }
    let head_opt = reader.read_head(cfg) catch {
      err => {
        let status = match err {
          BodyTooLarge(_) => @base.STATUS_PAYLOAD_TOO_LARGE
          HeadTimeout => @base.STATUS_REQUEST_TIMEOUT
          BadRequest(_) => @base.STATUS_BAD_REQUEST
          _ => break
        }
        reject_head(transport, write_buf, status, emit_date=cfg.emit_date)
        break
      }
    }
    let head = match head_opt {
      Some(h) => h
      None => break
    }
    if head.headers.is_early_data() {
      reject_head(
        transport,
        write_buf,
        @base.STATUS_TOO_EARLY,
        emit_date=cfg.emit_date,
      )
      // A close with unread TCP data can reset the connection before the
      // peer sees 425. Never solicit a body after sending a final response.
      if !head.expect_continue &&
        !head.expect_failed &&
        !(head.body_kind is Empty) {
        let rejected = H1BodyReader::new(reader, head.body_kind, cfg, false)
        ignore(
          @exec.with_timeout_opt(250, () => {
            rejected.drain_unread(cfg.max_body_len)
          }),
        )
      }
      break
    }
    if head.expect_failed {
      reject_head(
        transport,
        write_buf,
        STATUS_EXPECTATION_FAILED,
        emit_date=cfg.emit_date,
      )
      break
    }
    let body_reader_opt : H1BodyReader? = if head.body_kind is Empty &&
      !head.expect_continue {
      None
    } else {
      Some(H1BodyReader::new(reader, head.body_kind, cfg, head.expect_continue))
    }
    let req : @srv.Request = {
      meth: head.meth,
      path: head.path,
      query: head.query,
      host: head.host,
      headers: head.headers,
      peer_ip,
      body: match body_reader_opt {
        Some(br) => br as &@srv.BodyReader
        None => empty_body_reader
      },
      attrs: @base.AttrMap(),
      env,
    }
    let draining_now = is_draining()
    let is_head = head.meth is Head
    let sink = H1RespSink::new(
      transport,
      write_buf,
      !head.keep_alive || draining_now,
      is_head,
      body_reader_opt,
      emit_date=cfg.emit_date,
    )
    let fatal_err = handle_one_request(
      service, req, sink, on_req_start, on_req_end,
    )
    write_buf.shrink_if_idle(512, 128)
    if fatal_err ||
      !head.keep_alive ||
      sink.closed ||
      !sink.finished ||
      sink.force_close ||
      is_draining() {
      break
    }
    if body_reader_opt is Some(body_reader) {
      if !body_reader.drain_unread(MAX_DRAIN_UNREAD_BYTES) {
        break
      }
    }
  }
}

///|
/// Serve HTTP/1.1 requests over `transport` until EOF, protocol error, or graceful drain.
pub async fn serve_conn(
  transport : &@trait.Transport,
  peer_ip : String,
  service : &@srv.Service,
  cfg~ : H1Config = H1Config::default(),
  is_draining~ : () -> Bool = () => false,
  drain_cond? : @exec.Cond,
  env~ : (String) -> String? = _ => None,
  on_req_start~ : () -> Unit = () => (),
  on_req_end~ : () -> Unit = () => (),
) -> Unit {
  defer transport.close()
  let reader = H1Reader::new(transport, cfg.read_timeout_ms, is_draining)
  let write_buf = @buf.ByteBuf::ByteBuf(capacity=128)
  match drain_cond {
    None =>
      serve_conn_loop(
        transport, reader, write_buf, peer_ip, service, cfg, is_draining, env, on_req_start,
        on_req_end,
      )
    Some(cond) =>
      @exec.with_task_group(tg => {
        let loop_task = tg.spawn(
          () => {
            serve_conn_loop(
              transport, reader, write_buf, peer_ip, service, cfg, is_draining, env,
              on_req_start, on_req_end,
            )
          },
          allow_failure=true,
        )
        tg.spawn_bg(
          () => {
            while !is_draining() {
              if transport.is_closed() || reader.eof {
                return
              }
              cond.wait()
            }
            if reader.idle_between_reqs && reader.waiting_read {
              loop_task.cancel()
            }
          },
          no_wait=true,
          allow_failure=true,
        )
        loop_task.wait() catch {
          _ => ()
        }
        tg.return_immediately()
      })
  }
}
