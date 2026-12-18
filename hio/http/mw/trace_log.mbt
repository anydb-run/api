///|
/// Request trace summary emitted by `TraceLog`.
#derive(Eq, Debug)
pub(all) struct TraceRecord {
  meth : String
  path : String
  query : String
  status : Int32
  peer_ip : String
  duration_ms : Double
}

///|
priv enum TraceMode {
  Noop
  Callback((TraceRecord) -> Unit)
  Logger
}

///|
/// Middleware capturing HTTP method, path, query, response status, resolved IP, and duration.
pub struct TraceLog {
  priv mode : TraceMode
}

///|
/// Create a `TraceLog` middleware invoking `on_log` after each request completes (no-op when omitted).
pub fn TraceLog::TraceLog(on_log? : (TraceRecord) -> Unit) -> TraceLog {
  match on_log {
    Some(f) => { mode: Callback(f), }
    None => { mode: Noop, }
  }
}

///|
/// Create a `TraceLog` middleware that emits `[http]` structured logs to `anydb/api/log`
/// with 1-decimal millisecond precision (`ms`) when logging is enabled.
pub fn TraceLog::with_log() -> TraceLog {
  { mode: Logger, }
}

///|
pub impl @srv.Layer for TraceLog with fn wrap(self, next) {
  match self.mode {
    Noop => next
    Callback(log_fn) =>
      @srv.FnService((req, sink) => {
        let start = @time.mono_us()
        let status : Ref[Int32] = { val: 0, }
        let ts = @srv.HeadHookSink(sink, (st, _) => status.val = st)
        defer {
          let elapsed = @log.us_to_ms(@time.mono_us() - start)
          let final_status = if status.val == 0 {
            @base.STATUS_NO_CONTENT
          } else {
            status.val
          }
          log_fn({
            meth: req.meth.to_string(),
            path: req.path,
            query: req.query,
            status: final_status,
            peer_ip: real_ip_of(req),
            duration_ms: elapsed,
          })
        }
        next.handle(req, ts)
      })
    Logger =>
      @srv.FnService((req, sink) => {
        if !@log.is_scope_enabled("http", Error) {
          next.handle(req, sink)
          return
        }
        let start = @time.mono_us()
        let status : Ref[Int32] = { val: 0, }
        let ts = @srv.HeadHookSink(sink, (st, _) => status.val = st)
        defer {
          let elapsed = @log.us_to_ms(@time.mono_us() - start)
          let final_status = if status.val == 0 {
            @base.STATUS_NO_CONTENT
          } else {
            status.val
          }
          @log.log_http(
            meth=req.meth.to_string(),
            path=req.path,
            query=req.query,
            status=final_status,
            peer_ip=real_ip_of(req),
            duration_ms=elapsed,
          )
        }
        next.handle(req, ts)
      })
  }
}

///|
pub extend TraceLog with @srv.Layer::{wrap}
