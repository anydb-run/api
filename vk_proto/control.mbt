///|
/// Valkey command guard (matching `i18n/rs/valkey/src/control.js`), preventing
/// pooled/routed connections from executing raw transaction/session/pubsub control commands.

///|
let subscribe_cmds : @hashset.HashSet[String] = build_set([
  "SUBSCRIBE", "UNSUBSCRIBE", "PSUBSCRIBE", "PUNSUBSCRIBE", "SSUBSCRIBE", "SUNSUBSCRIBE",
])

///|
let tx_cmds : @hashset.HashSet[String] = build_set(["MULTI", "EXEC", "DISCARD"])

///|
let control_cmds : @hashset.HashSet[String] = build_set([
  "MULTI", "EXEC", "DISCARD", "WATCH", "UNWATCH", "SUBSCRIBE", "UNSUBSCRIBE", "PSUBSCRIBE",
  "PUNSUBSCRIBE", "SSUBSCRIBE", "SUNSUBSCRIBE",
])

///|
let session_cmds : @hashset.HashSet[String] = build_set([
  "AUTH", "SELECT", "HELLO", "ASKING", "READONLY", "READWRITE", "QUIT", "MONITOR",
  "RESET",
])

///|
let client_state_subcmds : @hashset.HashSet[String] = build_set([
  "TRACKING", "CACHING", "CAPA", "IMPORT-SOURCE", "SETNAME", "SETINFO", "NO-EVICT",
  "NO-TOUCH", "REPLY",
])

///|
/// Return `true` if `args` is a connection/session/transaction-control command
/// that should use `with_tx` / `tx_batch` or a dedicated connection instead of `cmd`.
pub fn is_control_cmd(args : ArrayView[Arg]) -> Bool {
  is_control_named(cmd_name(args), args)
}

///|
/// Like `is_control_cmd`, with `name` precomputed by `cmd_name(args)`.
pub fn is_control_named(name : String, args : ArrayView[Arg]) -> Bool {
  if control_cmds.contains(name) || session_cmds.contains(name) {
    return true
  }
  if name == "CLIENT" && args.length() >= 2 {
    if arg_text_upper(args[1]) is Some(sub) {
      return client_state_subcmds.contains(sub)
    }
  }
  false
}

///|
/// Return `true` for `(P|S)SUBSCRIBE` / `(P|S)UNSUBSCRIBE` (which switch the
/// connection into push mode) and raw `MULTI` / `EXEC` / `DISCARD` (which must
/// go through a transaction API). These are unsafe even on a dedicated
/// request/response connection.
pub fn is_pubsub_or_tx_cmd(args : ArrayView[Arg]) -> Bool {
  let name = cmd_name(args)
  subscribe_cmds.contains(name) || tx_cmds.contains(name)
}

///|
/// Return `true` if any command in a pipeline is a control/session command.
pub fn is_pipeline_control_cmd(commands : ArrayView[Array[Arg]]) -> Bool {
  for cmd in commands {
    if is_control_cmd(cmd) {
      return true
    }
  }
  false
}
