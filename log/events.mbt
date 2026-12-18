///|
fn is_slow(scope : String, duration_ms : Double) -> Bool {
  let thr = slow_threshold_ms(scope)
  thr > 0.0 && duration_ms >= thr
}

///|
/// Emit a structured `[http]` log record for a completed HTTP request.
pub fn log_http(
  meth~ : String,
  path~ : String,
  query~ : String = "",
  status~ : Int32,
  peer_ip~ : String = "",
  duration_ms~ : Double,
) -> Unit {
  let slow = status < 400 && is_slow("http", duration_ms)
  let level = if status >= 500 {
    Error
  } else if status >= 400 || slow {
    Warn
  } else {
    Info
  }
  if !is_scope_enabled("http", level) {
    return
  }
  let fields : Array[Field] = [str("method", meth), str("path", path)]
  if !query.is_empty() {
    fields.push(str("query", truncate(query)))
  }
  fields.push(int("status", status))
  fields.push(bool("ok", status < 400))
  if !peer_ip.is_empty() {
    fields.push(str("ip", peer_ip))
  }
  fields.push(ms(duration_ms))
  if slow {
    fields.push(bool("slow", true))
  }
  emit(level, "http", fields)
}

///|
/// Emit a structured `[rpc]` log record for an executed `hix` RPC call.
pub fn log_rpc(
  meth~ : String = "PUT",
  path~ : String,
  func_name~ : String,
  func_id~ : UInt32,
  call_id~ : UInt32,
  args~ : String = "",
  state~ : String,
  state_code~ : Int32,
  ok~ : Bool,
  err~ : String = "",
  peer_ip~ : String = "",
  duration_ms~ : Double,
) -> Unit {
  let slow = ok && is_slow("rpc", duration_ms)
  let level = if !ok {
    if state_code == 14 || state_code == 103 || state_code == 104 {
      Error
    } else {
      Warn
    }
  } else if slow {
    Warn
  } else {
    Info
  }
  if !is_scope_enabled("rpc", level) {
    return
  }
  let fn_label = if func_name.is_empty() { "#\{func_id}" } else { func_name }
  let fields : Array[Field] = [
    str("method", meth),
    str("path", path),
    str("fn", fn_label),
    uint("id", call_id),
  ]
  if !args.is_empty() {
    fields.push(str("args", truncate(args)))
  }
  fields.push(str("state", state))
  fields.push(int("code", state_code))
  fields.push(bool("ok", ok))
  if !err.is_empty() {
    fields.push(str("err", truncate(err)))
  }
  if !peer_ip.is_empty() {
    fields.push(str("ip", peer_ip))
  }
  fields.push(ms(duration_ms))
  if slow {
    fields.push(bool("slow", true))
  }
  emit(level, "rpc", fields)
}

///|
/// Emit a structured `[pg]` log record for a PostgreSQL query execution.
pub fn log_pg(
  host~ : String = "",
  db~ : String = "",
  sql~ : String,
  params~ : String = "",
  ok~ : Bool,
  err~ : String = "",
  duration_ms~ : Double,
) -> Unit {
  let slow = ok && is_slow("pg", duration_ms)
  let level = if !ok { Error } else if slow { Warn } else { Info }
  if !is_scope_enabled("pg", level) {
    return
  }
  let fields : Array[Field] = []
  if !host.is_empty() {
    fields.push(str("host", host))
  }
  if !db.is_empty() {
    fields.push(str("db", db))
  }
  fields.push(str("sql", truncate(sql)))
  if !params.is_empty() {
    fields.push(str("params", truncate(params)))
  }
  fields.push(bool("ok", ok))
  if !err.is_empty() {
    fields.push(str("err", truncate(err)))
  }
  fields.push(ms(duration_ms))
  if slow {
    fields.push(bool("slow", true))
  }
  emit(level, "pg", fields)
}

///|
/// Emit a structured `[vk]` log record for a Valkey command or pipeline execution.
pub fn log_vk(
  host~ : String = "",
  cmd~ : String,
  args~ : String = "",
  ok~ : Bool,
  err~ : String = "",
  duration_ms~ : Double,
) -> Unit {
  let slow = ok && is_slow("vk", duration_ms)
  let level = if !ok { Error } else if slow { Warn } else { Info }
  if !is_scope_enabled("vk", level) {
    return
  }
  let fields : Array[Field] = []
  if !host.is_empty() {
    fields.push(str("host", host))
  }
  fields.push(str("cmd", cmd))
  if !args.is_empty() {
    fields.push(str("args", truncate(args)))
  }
  fields.push(bool("ok", ok))
  if !err.is_empty() {
    fields.push(str("err", truncate(err)))
  }
  fields.push(ms(duration_ms))
  if slow {
    fields.push(bool("slow", true))
  }
  emit(level, "vk", fields)
}
