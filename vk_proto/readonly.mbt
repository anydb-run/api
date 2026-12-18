///|
/// Valkey read-only command classifier (ported from Valkey 9.2.2 `readonly.js`)
/// used by `PeerClient` to decide whether a command or pipeline is safe to
/// automatically retry on another peer after a socket loss.

///|
fn ascii_upper(s : String) -> String {
  let n = s.length()
  let mut has_lower = false
  for i in 0..<n {
    let cu = s.unsafe_get(i).to_int()
    if cu >= 0x61 && cu <= 0x7A {
      has_lower = true
      break
    }
  }
  if !has_lower {
    return s
  }
  let sb = StringBuilder(capacity=n)
  for ch in s {
    if ch >= 'a' && ch <= 'z' {
      sb.write_char((ch.to_int() - 32).unsafe_to_char())
    } else {
      sb.write_char(ch)
    }
  }
  sb.to_string()
}

///|
/// Extract an ASCII-uppercased command or subcommand token from `arg`, if textual.
pub fn arg_text_upper(arg : Arg) -> String? {
  match arg {
    Text(s) => Some(ascii_upper(s))
    Bytes(b) => Some(ascii_upper(@utf8.decode_lossy(b)))
    _ => None
  }
}

///|
let readonly_containers : Array[String] = [
  "ACL", "CLIENT", "CLUSTER", "CONFIG", "MEMORY", "OBJECT", "PUBSUB", "SCRIPT", "XINFO",
]

///|
let readonly_commands : Array[String] = [
  "ACL LIST", "ACL USERS", "ACL WHOAMI", "BITCOUNT", "BITFIELD_RO", "BITPOS", "CLIENT ID",
  "CLIENT INFO", "CLIENT LIST", "CLUSTER SLOTS", "CLUSTER SHARDS", "CLUSTER INFO",
  "CLUSTER NODES", "CLUSTERSCAN", "CONFIG GET", "DBSIZE", "DUMP", "ECHO", "EVALSHA_RO",
  "EVAL_RO", "EXISTS", "EXPIRETIME", "FCALL_RO", "GEODIST", "GEOHASH", "GEOPOS",
  "GEORADIUSBYMEMBER_RO", "GEORADIUS_RO", "GEOSEARCH", "GET", "GETBIT", "GETRANGE",
  "HEXISTS", "HEXPIRETIME", "HGET", "HGETALL", "HKEYS", "HLEN", "HMGET", "HPEXPIRETIME",
  "HPTTL", "HRANDFIELD", "HSCAN", "HSTRLEN", "HTTL", "HVALS", "INFO", "KEYS", "LCS",
  "LINDEX", "LLEN", "LOLWUT", "LPOS", "LRANGE", "MEMORY USAGE", "MGET", "OBJECT ENCODING",
  "OBJECT FREQ", "OBJECT IDLETIME", "OBJECT REFCOUNT", "PEXPIRETIME", "PFCOUNT",
  "PHGET", "PHGETALL", "PHMGET", "PHPATHCOUNT", "PHPATHEXISTS", "PHPATHSCAN", "PHPREFIXES",
  "PHSCAN", "PING", "PTTL", "PUBSUB CHANNELS", "PUBSUB NUMPAT", "PUBSUB NUMSUB",
  "RANDOMKEY", "SCAN", "SCARD", "SCRIPT EXISTS", "SDIFF", "SINTER", "SINTERCARD",
  "SISMEMBER", "SMEMBERS", "SMISMEMBER", "SORT_RO", "SRANDMEMBER", "SSCAN", "STRLEN",
  "SUBSTR", "SUNION", "TIME", "TOUCH", "TTL", "TYPE", "XINFO CONSUMERS", "XINFO GROUPS",
  "XINFO STREAM", "XLEN", "XPENDING", "XRANGE", "XREAD", "XREVRANGE", "ZCARD", "ZCOUNT",
  "ZDIFF", "ZINTER", "ZINTERCARD", "ZLEXCOUNT", "ZMSCORE", "ZRANDMEMBER", "ZRANGE",
  "ZRANGEBYLEX", "ZRANGEBYSCORE", "ZRANK", "ZREVRANGE", "ZREVRANGEBYLEX", "ZREVRANGEBYSCORE",
  "ZREVRANK", "ZSCAN", "ZSCORE", "ZUNION",
]

///|
fn build_set(items : Array[String]) -> @hashset.HashSet[String] {
  @hashset.HashSet::from_array(items)
}

///|
let container_set : @hashset.HashSet[String] = build_set(readonly_containers)

///|
let readonly_set : @hashset.HashSet[String] = build_set(readonly_commands)

///|
/// Upper-cased command name of `args` (`""` when absent or not textual).
/// Compute it once and pass it to the `*_named` classifiers.
pub fn cmd_name(args : ArrayView[Arg]) -> String {
  if args.is_empty() {
    return ""
  }
  arg_text_upper(args[0]).unwrap_or("")
}

///|
/// Return whether the Valkey command in `args` is safe to retry as read-only.
pub fn is_readonly(args : ArrayView[Arg]) -> Bool {
  is_readonly_named(cmd_name(args), args)
}

///|
/// Like `is_readonly`, with `name` precomputed by `cmd_name(args)`.
pub fn is_readonly_named(name : String, args : ArrayView[Arg]) -> Bool {
  if readonly_set.contains(name) {
    return true
  }
  if container_set.contains(name) && args.length() >= 2 {
    if arg_text_upper(args[1]) is Some(sub) {
      return readonly_set.contains(name + " " + sub)
    }
  }
  false
}

///|
/// Return whether every command in a non-empty pipeline is read-only.
pub fn is_pipeline_readonly(commands : ArrayView[Array[Arg]]) -> Bool {
  if commands.is_empty() {
    return false
  }
  for cmd in commands {
    if !is_readonly(cmd) {
      return false
    }
  }
  true
}
