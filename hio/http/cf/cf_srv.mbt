///|
priv struct RouterHolder {
  mut service : &@srv.Service?
  mut factory : (() -> &@srv.Service)?
}

///|
let holder : RouterHolder = { service: None, factory: None, }

///|
/// Register a fixed HTTP `Service` (typically a `@srv.Router`) for Cloudflare Workers requests.
pub fn set_router(service : &@srv.Service) -> Unit {
  @cf_rt.register_http_abort_hook(http_abort)
  holder.service = Some(service)
}

///|
/// Register a lazy initializer producing the Worker HTTP `Service` on first request.
pub fn set_router_factory(factory : () -> &@srv.Service) -> Unit {
  @cf_rt.register_http_abort_hook(http_abort)
  holder.factory = Some(factory)
}

///|
fn get_router() -> &@srv.Service? {
  match holder.service {
    Some(svc) => Some(svc)
    None =>
      match holder.factory {
        Some(mk) => {
          let svc = mk()
          holder.service = Some(svc)
          Some(svc)
        }
        None => None
      }
  }
}

///|
fn parse_headers_wire(wire : String) -> @base.Headers {
  let headers = @base.Headers()
  let len = wire.length()
  let mut pos = 0
  while pos < len {
    let mut nl = pos
    let mut nul = -1
    while nl < len {
      let c = wire.unsafe_get(nl).to_int()
      if c == 10 {
        break
      }
      if c == 0 && nul < 0 {
        nul = nl
      }
      nl += 1
    }
    if nul > pos && nul < nl {
      headers.append(wire[pos:nul].to_owned(), wire[nul + 1:nl].to_owned())
    }
    pos = nl + 1
  }
  headers
}

///|
fn write_clean_wire_part(sb : StringBuilder, s : String) -> Unit {
  if !@base.has_ctl_or_crlf(s) {
    sb.write_string(s)
    return
  }
  for ch in s {
    let c = ch.to_int()
    if (c < 32 && c != 9) || c == 127 {
      continue
    }
    sb.write_char(ch)
  }
}

///|
fn headers_to_wire(
  headers : @base.Headers,
  extra_content_len~ : Int32? = None,
) -> String {
  if headers.length() == 0 && extra_content_len is None {
    return ""
  }
  let sb = StringBuilder()
  for pair in headers.entries() {
    if !@base.is_token(pair.0) {
      continue
    }
    write_clean_wire_part(sb, pair.0)
    sb.write_char('\u0000')
    write_clean_wire_part(sb, pair.1)
    sb.write_char('\n')
  }
  if extra_content_len is Some(len) {
    sb.write_string("Content-Length\u0000")
    sb.write_string(len.to_string())
    sb.write_char('\n')
  }
  sb.to_string()
}

///|
priv struct CfOut {
  send_head : (Int32, Int32, String) -> Unit
  send_chunk : (Int32, BytesView) -> Unit
  send_end : (Int32) -> Unit
  send_full : (Int32, Int32, String, BytesView) -> Unit
  send_err : (Int32, String) -> Unit
}

///|
let live_cf_out : CfOut = {
  send_head: (id, status, hdr) => @cf_rt.http_send_head(id, status, hdr),
  send_chunk: (id, chunk) => @cf_rt.http_send_chunk(id, chunk),
  send_end: id => @cf_rt.http_end(id),
  send_full: (id, status, hdr, body) => {
    @cf_rt.http_send_full(id, status, hdr, body)
  },
  send_err: (id, msg) => @cf_rt.http_err(id, msg),
}

///|
priv struct CfRespSink {
  req_id : Int32
  is_head : Bool
  out : CfOut
  mut head_sent : Bool
  mut finished : Bool
  mut aborted : Bool
  mut cancel_fn : () -> Unit
}

///|
impl @srv.RespSink for CfRespSink with fn send_head(self, status, headers) {
  if self.aborted {
    raise @srv.HttpError::Closed
  }
  if self.head_sent {
    return
  }
  self.head_sent = true
  (self.out.send_head)(self.req_id, status, headers_to_wire(headers))
}

///|
impl @srv.RespSink for CfRespSink with fn write_chunk(self, chunk) {
  if self.aborted || self.finished {
    return false
  }
  if !self.head_sent {
    @srv.RespSink::send_head(self, @base.STATUS_OK, @base.Headers())
  }
  if self.is_head {
    return true
  }
  if chunk.length() > 0 {
    (self.out.send_chunk)(self.req_id, chunk)
  }
  true
}

///|
impl @srv.RespSink for CfRespSink with fn finish(self) {
  if self.aborted || self.finished {
    return
  }
  self.finished = true
  if !self.head_sent {
    self.head_sent = true
    (self.out.send_full)(self.req_id, @base.STATUS_NO_CONTENT, "", b""[:])
    return
  }
  (self.out.send_end)(self.req_id)
}

///|
impl @srv.RespSink for CfRespSink with fn send_full(self, status, headers, body) {
  if self.aborted {
    raise @srv.HttpError::Closed
  }
  if self.finished {
    return
  }
  if self.head_sent {
    if !self.is_head && body.length() > 0 && !@base.is_bodyless_status(status) {
      let _ = @srv.RespSink::write_chunk(self, body)
    }
    @srv.RespSink::finish(self)
    return
  }
  self.head_sent = true
  self.finished = true
  let bodyless = @base.is_bodyless_status(status)
  let suppress_body = self.is_head || bodyless
  let extra_content_len = if !bodyless &&
    !headers.has("content-length") &&
    !headers.has("transfer-encoding") {
    Some(body.length())
  } else {
    None
  }
  (self.out.send_full)(
    self.req_id,
    status,
    headers_to_wire(headers, extra_content_len~),
    if suppress_body {
      b""[:]
    } else {
      body
    },
  )
}

///|
impl @srv.RespSink for CfRespSink with fn is_closed(self) {
  self.aborted
}

///|
let active_reqs : Map[Int32, CfRespSink] = Map([])

///|
async fn handle_cf_request(
  svc : &@srv.Service,
  req : @srv.Request,
  sink : CfRespSink,
) -> Unit {
  try {
    if req.headers.is_early_data() {
      @srv.send_empty(sink, @base.STATUS_TOO_EARLY)
      return
    }
    svc.handle(req, sink)
    if !sink.finished && !sink.aborted {
      @srv.RespSink::finish(sink)
    }
  } catch {
    @srv.HttpError::BodyTooLarge(_) as err =>
      if !sink.head_sent && !sink.aborted {
        @srv.send_empty(sink, @base.STATUS_PAYLOAD_TOO_LARGE) catch {
          _ => ()
        }
      } else if !sink.aborted {
        raise err
      }
    @srv.HttpError::BadRequest(_) as err =>
      if !sink.head_sent && !sink.aborted {
        @srv.send_empty(sink, @base.STATUS_BAD_REQUEST) catch {
          _ => ()
        }
      } else if !sink.aborted {
        raise err
      }
    err => raise err
  }
}

///|
/// Entry point invoked by `hio/cf/worker/bridge.js` when a Cloudflare Worker `fetch` arrives.
pub fn http_start(
  req_id : Int32,
  meth_str : String,
  path : String,
  query : String,
  host : String,
  peer_ip : String,
  headers_wire : String,
  body_latin1 : String,
) -> Unit {
  @cf_rt.init_cf_runtime()
  let svc = match get_router() {
    Some(s) => s
    None => {
      @cf_rt.http_err(req_id, "hio/http/cf router not initialized")
      return
    }
  }
  let meth = @base.Method::parse(meth_str)
  let sink : CfRespSink = {
    req_id,
    is_head: meth is @base.Head,
    out: live_cf_out,
    head_sent: false,
    finished: false,
    aborted: false,
    cancel_fn: () => (),
  }
  active_reqs[req_id] = sink
  let req : @srv.Request = {
    meth,
    path,
    query,
    host,
    headers: parse_headers_wire(headers_wire),
    peer_ip,
    body: @srv.BytesBody(@cf_rt.latin1_to_bytes(body_latin1)),
    attrs: @base.AttrMap(),
    env: key => @cf_rt.env_get(req_id, key),
  }
  @exec.spawn_root(
    () => {
      @exec.with_task_group(tg => {
        let task = tg.spawn(
          () => handle_cf_request(svc, req, sink),
          allow_failure=true,
        )
        sink.cancel_fn = () => task.cancel()
        if sink.aborted {
          task.cancel()
        }
        task.wait()
      })
    },
    on_ok=() => active_reqs.remove(req_id),
    on_err=err => {
      active_reqs.remove(req_id)
      if !sink.aborted {
        (sink.out.send_err)(req_id, err.to_string())
      }
    },
  )
}

///|
/// Abort an active Cloudflare Workers HTTP request (wired to `EV_HTTP_ABORT`).
pub fn http_abort(req_id : Int32) -> Unit {
  match active_reqs.get(req_id) {
    Some(sink) => {
      sink.aborted = true
      active_reqs.remove(req_id)
      (sink.cancel_fn)()
      @exec.pump()
    }
    None => ()
  }
}
