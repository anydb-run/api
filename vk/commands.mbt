///|
/// Ergonomic typed command helpers working across `Client`, `PeerClient`, `Tx`,
/// `Cluster`, and `Sentinel` via `Executor`.
/// Keys, fields, values, and members accept any `@vk_proto.ToArg` (`String`,
/// `Bytes`, `BytesView`, integers, etc.), and value-returning commands decode
/// into any `T : @vk_proto.FromResp` (`String`, `Bytes`, etc.).

///|
fn[T : @vk_proto.FromResp] decode_resp(
  resp : @vk_proto.Resp,
) -> T raise VkError {
  T::from_resp(resp) catch {
    RespError(msg) => raise Decode(msg)
  }
}

///|
fn build_set_args(
  key : &@vk_proto.ToArg,
  value : &@vk_proto.ToArg,
  ex~ : Int64? = None,
  px~ : Int64? = None,
  nx~ : Bool = false,
  xx~ : Bool = false,
  keep_ttl~ : Bool = false,
  get~ : Bool = false,
) -> Array[&@vk_proto.ToArg] {
  let args : Array[&@vk_proto.ToArg] = Array(capacity=9)
  args.push("SET")
  args.push(key)
  args.push(value)
  if ex is Some(sec) {
    args.push("EX")
    args.push(sec)
  }
  if px is Some(ms) {
    args.push("PX")
    args.push(ms)
  }
  if nx {
    args.push("NX")
  }
  if xx {
    args.push("XX")
  }
  if keep_ttl {
    args.push("KEEPTTL")
  }
  if get {
    args.push("GET")
  }
  args
}

///|
fn build_scan_args(
  cursor : &@vk_proto.ToArg,
  pattern~ : &@vk_proto.ToArg? = None,
  count~ : Int64? = None,
  key_type~ : String? = None,
) -> Array[&@vk_proto.ToArg] {
  let args : Array[&@vk_proto.ToArg] = Array(capacity=8)
  args.push("SCAN")
  args.push(cursor)
  if pattern is Some(pat) {
    args.push("MATCH")
    args.push(pat)
  }
  if count is Some(c) {
    args.push("COUNT")
    args.push(c)
  }
  if key_type is Some(t) {
    args.push("TYPE")
    args.push(t)
  }
  args
}

///|
fn build_sub_scan_args(
  cmd : String,
  key : &@vk_proto.ToArg,
  cursor : &@vk_proto.ToArg,
  pattern~ : &@vk_proto.ToArg? = None,
  count~ : Int64? = None,
) -> Array[&@vk_proto.ToArg] {
  let args : Array[&@vk_proto.ToArg] = Array(capacity=7)
  args.push(cmd)
  args.push(key)
  args.push(cursor)
  if pattern is Some(pat) {
    args.push("MATCH")
    args.push(pat)
  }
  if count is Some(c) {
    args.push("COUNT")
    args.push(c)
  }
  args
}

///|
/// Execute a command on `exec` and decode the reply into `T`.
pub async fn[E : Executor, T : @vk_proto.FromResp] cmd_as(
  exec : E,
  args : Array[&@vk_proto.ToArg],
) -> T raise VkError {
  decode_resp(exec.cmd(args))
}

///|
async fn[E : Executor, A : @vk_proto.ToArg, R : @vk_proto.FromResp] cmd_list(
  exec : E,
  op : String,
  items : ArrayView[A],
  empty~ : R,
) -> R raise VkError {
  if items.is_empty() {
    return empty
  }
  let args : Array[&@vk_proto.ToArg] = Array(capacity=1 + items.length())
  args.push(op)
  for item in items {
    args.push(item)
  }
  cmd_as(exec, args)
}

///|
async fn[E : Executor, A : @vk_proto.ToArg, R : @vk_proto.FromResp] cmd_keyed_list(
  exec : E,
  op : String,
  key : &@vk_proto.ToArg,
  items : ArrayView[A],
  empty~ : R,
) -> R raise VkError {
  if items.is_empty() {
    return empty
  }
  let args : Array[&@vk_proto.ToArg] = Array(capacity=2 + items.length())
  args.push(op)
  args.push(key)
  for item in items {
    args.push(item)
  }
  cmd_as(exec, args)
}

///|
async fn[E : Executor, V : @vk_proto.ToArg] cmd_lpush(
  exec : E,
  op : String,
  key : &@vk_proto.ToArg,
  values : ArrayView[V],
) -> Int64 raise VkError {
  if values.is_empty() {
    return cmd_as(exec, ["LLEN", key])
  }
  cmd_keyed_list(exec, op, key, values, empty=0L)
}

///|
fn[T : @vk_proto.FromResp] decode_scored_pairs(
  resp : @vk_proto.Resp,
) -> Array[(T, Double)] raise VkError {
  let out : Array[(T, Double)] = []
  match resp {
    Array(items) => {
      let mut i = 0
      while i < items.length() {
        match items[i] {
          Array([m_r, s_r]) => out.push((decode_resp(m_r), decode_resp(s_r)))
          _ =>
            if i + 1 < items.length() {
              out.push((decode_resp(items[i]), decode_resp(items[i + 1])))
              i += 2
              continue
            } else {
              raise Decode("odd element count in ZRANGE WITHSCORES")
            }
        }
        i += 1
      }
    }
    _ => raise Decode("expected Array from ZRANGE WITHSCORES")
  }
  out
}

///|
fn[C : @vk_proto.FromResp, V : @vk_proto.FromResp] parse_scan_reply(
  resp : @vk_proto.Resp,
  cmd : String,
) -> (C, V) raise VkError {
  guard resp is Array([cursor_r, items_r]) else {
    raise Decode("expected [cursor, items] from \{cmd}")
  }
  (decode_resp(cursor_r), decode_resp(items_r))
}

///|
fn[C : @vk_proto.FromResp, T : @vk_proto.FromResp] parse_zscan_reply(
  resp : @vk_proto.Resp,
) -> (C, Array[(T, Double)]) raise VkError {
  guard resp is Array([cursor_r, Array(items)]) else {
    raise Decode("expected [cursor, items] from ZSCAN")
  }
  let next_cursor : C = decode_resp(cursor_r)
  let pairs : Array[(T, Double)] = []
  let mut i = 0
  while i + 1 < items.length() {
    pairs.push((decode_resp(items[i]), decode_resp(items[i + 1])))
    i += 2
  }
  (next_cursor, pairs)
}

///|
async fn[C : Eq, T] collect_scan_array(
  initial : C,
  step : async (C) -> (C, Array[T]) raise VkError,
) -> Array[T] raise VkError {
  let out : Array[T] = []
  let mut cursor = initial
  for ;; {
    let (next, batch) = step(cursor)
    for item in batch {
      out.push(item)
    }
    if next == initial {
      break
    }
    cursor = next
  }
  out
}

///|
async fn[C : Eq, K : Hash + Eq, V] collect_scan_map(
  initial : C,
  step : async (C) -> (C, Map[K, V]) raise VkError,
) -> Map[K, V] raise VkError {
  let out : Map[K, V] = Map([])
  let mut cursor = initial
  for ;; {
    let (next, batch) = step(cursor)
    for k, v in batch {
      out[k] = v
    }
    if next == initial {
      break
    }
    cursor = next
  }
  out
}

///|
/// Send `PING` and return the server reply (typically `"PONG"`).
pub async fn[E : Executor] ping(exec : E) -> String raise VkError {
  cmd_as(exec, ["PING"])
}

///|
/// Send `ECHO` with `msg` and return the echoed string.
pub async fn[E : Executor] echo(
  exec : E,
  msg : &@vk_proto.ToArg,
) -> String raise VkError {
  cmd_as(exec, ["ECHO", msg])
}

///|
/// Read the server version from INFO server, preferring Valkey's own version
/// over the Redis compatibility version.
pub async fn[E : Executor] server_version(exec : E) -> String raise VkError {
  parse_server_version(info(exec, section=Some("server")))
}

///|
fn parse_server_version(raw : String) -> String raise VkError {
  let mut redis = None
  for line in raw.split("\n") {
    if line.strip_prefix("valkey_version:") is Some(v) && !v.trim().is_empty() {
      return v.trim().to_owned()
    }
    if line.strip_prefix("redis_version:") is Some(v) && !v.trim().is_empty() {
      redis = Some(v.trim().to_owned())
    }
  }
  guard redis is Some(version) else {
    raise Decode("missing version in INFO server")
  }
  version
}

///|
/// Fetch server information and statistics (`INFO`), optionally restricted to `section`.
pub async fn[E : Executor] info(
  exec : E,
  section~ : String? = None,
) -> String raise VkError {
  match section {
    Some(s) => cmd_as(exec, ["INFO", s])
    None => cmd_as(exec, ["INFO"])
  }
}

///|
/// Return the number of keys in the currently selected database (`DBSIZE`).
pub async fn[E : Executor] dbsize(exec : E) -> Int64 raise VkError {
  cmd_as(exec, ["DBSIZE"])
}

///|
/// Get the value of `key` decoded as `T` (`String`, `Bytes`, etc.) (`GET`).
pub async fn[E : Executor, T : @vk_proto.FromResp] get(
  exec : E,
  key : &@vk_proto.ToArg,
) -> T? raise VkError {
  cmd_as(exec, ["GET", key])
}

///|
/// Set `key` to `value` with optional expiry and condition flags (`SET`).
pub async fn[E : Executor, T : @vk_proto.FromResp] set(
  exec : E,
  key : &@vk_proto.ToArg,
  value : &@vk_proto.ToArg,
  ex~ : Int64? = None,
  px~ : Int64? = None,
  nx~ : Bool = false,
  xx~ : Bool = false,
  keep_ttl~ : Bool = false,
  get~ : Bool = false,
) -> T? raise VkError {
  let args = build_set_args(key, value, ex~, px~, nx~, xx~, keep_ttl~, get~)
  cmd_as(exec, args)
}

///|
/// Set `key` to `value` and return whether the server replied `OK` (`SET`).
pub async fn[E : Executor] set_ok(
  exec : E,
  key : &@vk_proto.ToArg,
  value : &@vk_proto.ToArg,
  ex~ : Int64? = None,
  px~ : Int64? = None,
  nx~ : Bool = false,
  xx~ : Bool = false,
  keep_ttl~ : Bool = false,
) -> Bool raise VkError {
  let res : Bytes? = set(exec, key, value, ex~, px~, nx~, xx~, keep_ttl~)
  res is Some(b"OK")
}

///|
/// Set `key` to `value` only if it does not already exist (`SETNX`).
pub async fn[E : Executor] setnx(
  exec : E,
  key : &@vk_proto.ToArg,
  value : &@vk_proto.ToArg,
) -> Bool raise VkError {
  cmd_as(exec, ["SETNX", key, value])
}

///|
/// Get values for multiple `keys` (`MGET`).
pub async fn[E : Executor, K : @vk_proto.ToArg, T : @vk_proto.FromResp] mget(
  exec : E,
  keys : ArrayView[K],
) -> Array[T?] raise VkError {
  cmd_list(exec, "MGET", keys, empty=[])
}

///|
/// Atomically set multiple `(key, value)` pairs (`MSET`).
pub async fn[E : Executor, K : @vk_proto.ToArg, V : @vk_proto.ToArg] mset(
  exec : E,
  pairs : ArrayView[(K, V)],
) -> Bool raise VkError {
  if pairs.is_empty() {
    return true
  }
  let args : Array[&@vk_proto.ToArg] = Array(capacity=1 + pairs.length() * 2)
  args.push("MSET")
  for pair in pairs {
    args.push(pair.0)
    args.push(pair.1)
  }
  let r : String = cmd_as(exec, args)
  r == "OK"
}

///|
/// Append `value` to `key` and return the resulting byte length (`APPEND`).
pub async fn[E : Executor] append(
  exec : E,
  key : &@vk_proto.ToArg,
  value : &@vk_proto.ToArg,
) -> Int64 raise VkError {
  cmd_as(exec, ["APPEND", key, value])
}

///|
/// Return the byte length of the string value stored at `key` (`STRLEN`).
pub async fn[E : Executor] strlen(
  exec : E,
  key : &@vk_proto.ToArg,
) -> Int64 raise VkError {
  cmd_as(exec, ["STRLEN", key])
}

///|
/// Increment the integer stored at `key` by 1 (`INCR`).
pub async fn[E : Executor] incr(
  exec : E,
  key : &@vk_proto.ToArg,
) -> Int64 raise VkError {
  cmd_as(exec, ["INCR", key])
}

///|
/// Increment the integer stored at `key` by `delta` (`INCRBY`).
pub async fn[E : Executor] incrby(
  exec : E,
  key : &@vk_proto.ToArg,
  delta : Int64,
) -> Int64 raise VkError {
  cmd_as(exec, ["INCRBY", key, delta])
}

///|
/// Decrement the integer stored at `key` by 1 (`DECR`).
pub async fn[E : Executor] decr(
  exec : E,
  key : &@vk_proto.ToArg,
) -> Int64 raise VkError {
  cmd_as(exec, ["DECR", key])
}

///|
/// Decrement the integer stored at `key` by `delta` (`DECRBY`).
pub async fn[E : Executor] decrby(
  exec : E,
  key : &@vk_proto.ToArg,
  delta : Int64,
) -> Int64 raise VkError {
  cmd_as(exec, ["DECRBY", key, delta])
}

///|
/// Get and delete `key`, returning its value decoded as `T` (`GETDEL`).
pub async fn[E : Executor, T : @vk_proto.FromResp] getdel(
  exec : E,
  key : &@vk_proto.ToArg,
) -> T? raise VkError {
  cmd_as(exec, ["GETDEL", key])
}

///|
/// Delete one or more `keys` and return the count removed (`DEL`).
pub async fn[E : Executor, K : @vk_proto.ToArg] del(
  exec : E,
  keys : ArrayView[K],
) -> Int64 raise VkError {
  cmd_list(exec, "DEL", keys, empty=0L)
}

///|
/// Delete a single `key`, returning `true` if it existed (`DEL`).
pub async fn[E : Executor] del_one(
  exec : E,
  key : &@vk_proto.ToArg,
) -> Bool raise VkError {
  let n : Int64 = cmd_as(exec, ["DEL", key])
  n > 0L
}

///|
/// Asynchronously unlink one or more `keys` and return the count removed (`UNLINK`).
pub async fn[E : Executor, K : @vk_proto.ToArg] unlink(
  exec : E,
  keys : ArrayView[K],
) -> Int64 raise VkError {
  cmd_list(exec, "UNLINK", keys, empty=0L)
}

///|
/// Count how many of `keys` exist (`EXISTS`).
pub async fn[E : Executor, K : @vk_proto.ToArg] exists(
  exec : E,
  keys : ArrayView[K],
) -> Int64 raise VkError {
  cmd_list(exec, "EXISTS", keys, empty=0L)
}

///|
/// Set a timeout in `seconds` on `key` (`EXPIRE`).
pub async fn[E : Executor] expire(
  exec : E,
  key : &@vk_proto.ToArg,
  seconds : Int64,
) -> Bool raise VkError {
  cmd_as(exec, ["EXPIRE", key, seconds])
}

///|
/// Set a timeout in milliseconds `ms` on `key` (`PEXPIRE`).
pub async fn[E : Executor] pexpire(
  exec : E,
  key : &@vk_proto.ToArg,
  ms : Int64,
) -> Bool raise VkError {
  cmd_as(exec, ["PEXPIRE", key, ms])
}

///|
/// Return the remaining time to live of `key` in seconds (`TTL`).
pub async fn[E : Executor] ttl(
  exec : E,
  key : &@vk_proto.ToArg,
) -> Int64 raise VkError {
  cmd_as(exec, ["TTL", key])
}

///|
/// Return the remaining time to live of `key` in milliseconds (`PTTL`).
pub async fn[E : Executor] pttl(
  exec : E,
  key : &@vk_proto.ToArg,
) -> Int64 raise VkError {
  cmd_as(exec, ["PTTL", key])
}

///|
/// Remove any existing expiration timeout from `key` (`PERSIST`).
pub async fn[E : Executor] persist(
  exec : E,
  key : &@vk_proto.ToArg,
) -> Bool raise VkError {
  cmd_as(exec, ["PERSIST", key])
}

///|
/// Return the Valkey data type name stored at `key` (`TYPE`).
pub async fn[E : Executor] key_type(
  exec : E,
  key : &@vk_proto.ToArg,
) -> String raise VkError {
  cmd_as(exec, ["TYPE", key])
}

///|
/// Rename `key` to `new_key` (`RENAME`).
pub async fn[E : Executor] rename(
  exec : E,
  key : &@vk_proto.ToArg,
  new_key : &@vk_proto.ToArg,
) -> Bool raise VkError {
  cmd_as(exec, ["RENAME", key, new_key])
}

///|
/// Incrementally iterate keys in the database (`SCAN`).
pub async fn[E : Executor, T : @vk_proto.FromResp] scan(
  exec : E,
  cursor : &@vk_proto.ToArg,
  pattern~ : &@vk_proto.ToArg? = None,
  count~ : Int64? = None,
  key_type~ : String? = None,
) -> (String, Array[T]) raise VkError {
  let args = build_scan_args(cursor, pattern~, count~, key_type~)
  parse_scan_reply(exec.cmd(args), "SCAN")
}

///|
/// Iterate `SCAN` until cursor `"0"` and collect all matching keys as `T`.
pub async fn[E : Executor, T : @vk_proto.FromResp] scan_all(
  exec : E,
  pattern~ : &@vk_proto.ToArg? = None,
  count~ : Int64? = None,
  key_type~ : String? = None,
) -> Array[T] raise VkError {
  collect_scan_array("0", cursor => {
    scan(exec, cursor, pattern~, count~, key_type~)
  })
}

///|
/// Get the value of `field` in hash `key` decoded as `T` (`HGET`).
pub async fn[E : Executor, T : @vk_proto.FromResp] hget(
  exec : E,
  key : &@vk_proto.ToArg,
  field : &@vk_proto.ToArg,
) -> T? raise VkError {
  cmd_as(exec, ["HGET", key, field])
}

///|
/// Set multiple `(field, value)` entries in hash `key` (`HSET`).
pub async fn[E : Executor, F : @vk_proto.ToArg, V : @vk_proto.ToArg] hset(
  exec : E,
  key : &@vk_proto.ToArg,
  fields : ArrayView[(F, V)],
) -> Int64 raise VkError {
  if fields.is_empty() {
    return 0L
  }
  let args : Array[&@vk_proto.ToArg] = Array(capacity=2 + fields.length() * 2)
  args.push("HSET")
  args.push(key)
  for pair in fields {
    args.push(pair.0)
    args.push(pair.1)
  }
  cmd_as(exec, args)
}

///|
/// Set a single `field` in hash `key`, returning `true` if newly added (`HSET`).
pub async fn[E : Executor] hset_one(
  exec : E,
  key : &@vk_proto.ToArg,
  field : &@vk_proto.ToArg,
  value : &@vk_proto.ToArg,
) -> Bool raise VkError {
  let n : Int64 = cmd_as(exec, ["HSET", key, field, value])
  n > 0L
}

///|
/// Remove `fields` from hash `key` and return the count deleted (`HDEL`).
pub async fn[E : Executor, F : @vk_proto.ToArg] hdel(
  exec : E,
  key : &@vk_proto.ToArg,
  fields : ArrayView[F],
) -> Int64 raise VkError {
  cmd_keyed_list(exec, "HDEL", key, fields, empty=0L)
}

///|
/// Return whether `field` exists in hash `key` (`HEXISTS`).
pub async fn[E : Executor] hexists(
  exec : E,
  key : &@vk_proto.ToArg,
  field : &@vk_proto.ToArg,
) -> Bool raise VkError {
  cmd_as(exec, ["HEXISTS", key, field])
}

///|
/// Return all field-value pairs stored in hash `key` (`HGETALL`).
pub async fn[
  E : Executor,
  K : @vk_proto.FromResp + Hash + Eq,
  V : @vk_proto.FromResp,
] hgetall(
  exec : E,
  key : &@vk_proto.ToArg,
) -> Map[K, V] raise VkError {
  cmd_as(exec, ["HGETALL", key])
}

///|
/// Return all field names in hash `key` (`HKEYS`).
pub async fn[E : Executor, T : @vk_proto.FromResp] hkeys(
  exec : E,
  key : &@vk_proto.ToArg,
) -> Array[T] raise VkError {
  cmd_as(exec, ["HKEYS", key])
}

///|
/// Return all values in hash `key` (`HVALS`).
pub async fn[E : Executor, T : @vk_proto.FromResp] hvals(
  exec : E,
  key : &@vk_proto.ToArg,
) -> Array[T] raise VkError {
  cmd_as(exec, ["HVALS", key])
}

///|
/// Return the number of fields in hash `key` (`HLEN`).
pub async fn[E : Executor] hlen(
  exec : E,
  key : &@vk_proto.ToArg,
) -> Int64 raise VkError {
  cmd_as(exec, ["HLEN", key])
}

///|
/// Increment the integer value of `field` in hash `key` by `delta` (`HINCRBY`).
pub async fn[E : Executor] hincrby(
  exec : E,
  key : &@vk_proto.ToArg,
  field : &@vk_proto.ToArg,
  delta : Int64,
) -> Int64 raise VkError {
  cmd_as(exec, ["HINCRBY", key, field, delta])
}

///|
/// Get values for multiple `fields` in hash `key` (`HMGET`).
pub async fn[E : Executor, F : @vk_proto.ToArg, T : @vk_proto.FromResp] hmget(
  exec : E,
  key : &@vk_proto.ToArg,
  fields : ArrayView[F],
) -> Array[T?] raise VkError {
  cmd_keyed_list(exec, "HMGET", key, fields, empty=[])
}

///|
/// Incrementally scan field-value pairs in hash `key` (`HSCAN`).
pub async fn[
  E : Executor,
  K : @vk_proto.FromResp + Hash + Eq,
  V : @vk_proto.FromResp,
] hscan(
  exec : E,
  key : &@vk_proto.ToArg,
  cursor : &@vk_proto.ToArg,
  pattern~ : &@vk_proto.ToArg? = None,
  count~ : Int64? = None,
) -> (String, Map[K, V]) raise VkError {
  let args = build_sub_scan_args("HSCAN", key, cursor, pattern~, count~)
  parse_scan_reply(exec.cmd(args), "HSCAN")
}

///|
/// Iterate all hash fields of `key` across `HSCAN` cursors until `"0"`.
pub async fn[
  E : Executor,
  K : @vk_proto.FromResp + Hash + Eq,
  V : @vk_proto.FromResp,
] hscan_all(
  exec : E,
  key : &@vk_proto.ToArg,
  pattern~ : &@vk_proto.ToArg? = None,
  count~ : Int64? = None,
) -> Map[K, V] raise VkError {
  collect_scan_map("0", cursor => hscan(exec, key, cursor, pattern~, count~))
}

///|
/// Prepend `values` to the head of list `key` (`LPUSH`).
pub async fn[E : Executor, V : @vk_proto.ToArg] lpush(
  exec : E,
  key : &@vk_proto.ToArg,
  values : ArrayView[V],
) -> Int64 raise VkError {
  cmd_lpush(exec, "LPUSH", key, values)
}

///|
/// Append `values` to the tail of list `key` (`RPUSH`).
pub async fn[E : Executor, V : @vk_proto.ToArg] rpush(
  exec : E,
  key : &@vk_proto.ToArg,
  values : ArrayView[V],
) -> Int64 raise VkError {
  cmd_lpush(exec, "RPUSH", key, values)
}

///|
/// Pop and return the first element of list `key` (`LPOP`).
pub async fn[E : Executor, T : @vk_proto.FromResp] lpop(
  exec : E,
  key : &@vk_proto.ToArg,
) -> T? raise VkError {
  cmd_as(exec, ["LPOP", key])
}

///|
/// Pop and return the last element of list `key` (`RPOP`).
pub async fn[E : Executor, T : @vk_proto.FromResp] rpop(
  exec : E,
  key : &@vk_proto.ToArg,
) -> T? raise VkError {
  cmd_as(exec, ["RPOP", key])
}

///|
/// Return the length of list `key` (`LLEN`).
pub async fn[E : Executor] llen(
  exec : E,
  key : &@vk_proto.ToArg,
) -> Int64 raise VkError {
  cmd_as(exec, ["LLEN", key])
}

///|
/// Return elements from list `key` in `[start, stop]` (`LRANGE`).
pub async fn[E : Executor, T : @vk_proto.FromResp] lrange(
  exec : E,
  key : &@vk_proto.ToArg,
  start : Int64,
  stop : Int64,
) -> Array[T] raise VkError {
  cmd_as(exec, ["LRANGE", key, start, stop])
}

///|
/// Trim list `key` to elements within `[start, stop]` (`LTRIM`).
pub async fn[E : Executor] ltrim(
  exec : E,
  key : &@vk_proto.ToArg,
  start : Int64,
  stop : Int64,
) -> Bool raise VkError {
  cmd_as(exec, ["LTRIM", key, start, stop])
}

///|
/// Return the element at `index` in list `key` (`LINDEX`).
pub async fn[E : Executor, T : @vk_proto.FromResp] lindex(
  exec : E,
  key : &@vk_proto.ToArg,
  index : Int64,
) -> T? raise VkError {
  cmd_as(exec, ["LINDEX", key, index])
}

///|
/// Add `members` to set `key` and return the count added (`SADD`).
pub async fn[E : Executor, M : @vk_proto.ToArg] sadd(
  exec : E,
  key : &@vk_proto.ToArg,
  members : ArrayView[M],
) -> Int64 raise VkError {
  cmd_keyed_list(exec, "SADD", key, members, empty=0L)
}

///|
/// Remove `members` from set `key` and return the count removed (`SREM`).
pub async fn[E : Executor, M : @vk_proto.ToArg] srem(
  exec : E,
  key : &@vk_proto.ToArg,
  members : ArrayView[M],
) -> Int64 raise VkError {
  cmd_keyed_list(exec, "SREM", key, members, empty=0L)
}

///|
/// Return all members of set `key` (`SMEMBERS`).
pub async fn[E : Executor, T : @vk_proto.FromResp] smembers(
  exec : E,
  key : &@vk_proto.ToArg,
) -> Array[T] raise VkError {
  cmd_as(exec, ["SMEMBERS", key])
}

///|
/// Return whether `elem` is a member of set `key` (`SISMEMBER`).
pub async fn[E : Executor] sismember(
  exec : E,
  key : &@vk_proto.ToArg,
  elem : &@vk_proto.ToArg,
) -> Bool raise VkError {
  cmd_as(exec, ["SISMEMBER", key, elem])
}

///|
/// Return the number of members in set `key` (`SCARD`).
pub async fn[E : Executor] scard(
  exec : E,
  key : &@vk_proto.ToArg,
) -> Int64 raise VkError {
  cmd_as(exec, ["SCARD", key])
}

///|
/// Remove and return a random member from set `key` (`SPOP`).
pub async fn[E : Executor, T : @vk_proto.FromResp] spop(
  exec : E,
  key : &@vk_proto.ToArg,
) -> T? raise VkError {
  cmd_as(exec, ["SPOP", key])
}

///|
/// Incrementally scan members of set `key` (`SSCAN`).
pub async fn[E : Executor, T : @vk_proto.FromResp] sscan(
  exec : E,
  key : &@vk_proto.ToArg,
  cursor : &@vk_proto.ToArg,
  pattern~ : &@vk_proto.ToArg? = None,
  count~ : Int64? = None,
) -> (String, Array[T]) raise VkError {
  let args = build_sub_scan_args("SSCAN", key, cursor, pattern~, count~)
  parse_scan_reply(exec.cmd(args), "SSCAN")
}

///|
/// Iterate all set members of `key` across `SSCAN` cursors until `"0"`.
pub async fn[E : Executor, T : @vk_proto.FromResp] sscan_all(
  exec : E,
  key : &@vk_proto.ToArg,
  pattern~ : &@vk_proto.ToArg? = None,
  count~ : Int64? = None,
) -> Array[T] raise VkError {
  collect_scan_array("0", cursor => sscan(exec, key, cursor, pattern~, count~))
}

///|
/// Add `(score, member)` pairs to sorted set `key` (`ZADD`).
pub async fn[E : Executor, M : @vk_proto.ToArg] zadd(
  exec : E,
  key : &@vk_proto.ToArg,
  items : ArrayView[(Double, M)],
) -> Int64 raise VkError {
  if items.is_empty() {
    return 0L
  }
  let args : Array[&@vk_proto.ToArg] = Array(capacity=2 + items.length() * 2)
  args.push("ZADD")
  args.push(key)
  for pair in items {
    args.push(pair.0)
    args.push(pair.1)
  }
  cmd_as(exec, args)
}

///|
/// Remove `members` from sorted set `key` and return the count removed (`ZREM`).
pub async fn[E : Executor, M : @vk_proto.ToArg] zrem(
  exec : E,
  key : &@vk_proto.ToArg,
  members : ArrayView[M],
) -> Int64 raise VkError {
  cmd_keyed_list(exec, "ZREM", key, members, empty=0L)
}

///|
/// Return the score of `elem` in sorted set `key`, or `None` if absent (`ZSCORE`).
pub async fn[E : Executor] zscore(
  exec : E,
  key : &@vk_proto.ToArg,
  elem : &@vk_proto.ToArg,
) -> Double? raise VkError {
  cmd_as(exec, ["ZSCORE", key, elem])
}

///|
/// Return the cardinality of sorted set `key` (`ZCARD`).
pub async fn[E : Executor] zcard(
  exec : E,
  key : &@vk_proto.ToArg,
) -> Int64 raise VkError {
  cmd_as(exec, ["ZCARD", key])
}

///|
/// Return the 0-based ascending rank of `elem` in sorted set `key`, or `None` (`ZRANK`).
pub async fn[E : Executor] zrank(
  exec : E,
  key : &@vk_proto.ToArg,
  elem : &@vk_proto.ToArg,
) -> Int64? raise VkError {
  cmd_as(exec, ["ZRANK", key, elem])
}

///|
/// Increment the score of `elem` in sorted set `key` by `delta` (`ZINCRBY`).
pub async fn[E : Executor] zincrby(
  exec : E,
  key : &@vk_proto.ToArg,
  delta : Double,
  elem : &@vk_proto.ToArg,
) -> Double raise VkError {
  cmd_as(exec, ["ZINCRBY", key, delta, elem])
}

///|
/// Return members from sorted set `key` in `[start, stop]` ordered ascending (`ZRANGE`).
pub async fn[E : Executor, T : @vk_proto.FromResp] zrange(
  exec : E,
  key : &@vk_proto.ToArg,
  start : Int64,
  stop : Int64,
) -> Array[T] raise VkError {
  cmd_as(exec, ["ZRANGE", key, start, stop])
}

///|
/// Return `(member, score)` pairs from sorted set `key` in `[start, stop]` (`ZRANGE ... WITHSCORES`).
pub async fn[E : Executor, T : @vk_proto.FromResp] zrange_with_scores(
  exec : E,
  key : &@vk_proto.ToArg,
  start : Int64,
  stop : Int64,
) -> Array[(T, Double)] raise VkError {
  decode_scored_pairs(exec.cmd(["ZRANGE", key, start, stop, "WITHSCORES"]))
}

///|
/// Return members from sorted set `key` in `[start, stop]` ordered descending (`ZREVRANGE`).
pub async fn[E : Executor, T : @vk_proto.FromResp] zrevrange(
  exec : E,
  key : &@vk_proto.ToArg,
  start : Int64,
  stop : Int64,
) -> Array[T] raise VkError {
  cmd_as(exec, ["ZREVRANGE", key, start, stop])
}

///|
/// Count members in sorted set `key` with scores between `min` and `max` (`ZCOUNT`).
pub async fn[E : Executor] zcount(
  exec : E,
  key : &@vk_proto.ToArg,
  min : &@vk_proto.ToArg,
  max : &@vk_proto.ToArg,
) -> Int64 raise VkError {
  cmd_as(exec, ["ZCOUNT", key, min, max])
}

///|
/// Incrementally scan `(member, score)` pairs of sorted set `key` (`ZSCAN`).
pub async fn[E : Executor, T : @vk_proto.FromResp] zscan(
  exec : E,
  key : &@vk_proto.ToArg,
  cursor : &@vk_proto.ToArg,
  pattern~ : &@vk_proto.ToArg? = None,
  count~ : Int64? = None,
) -> (String, Array[(T, Double)]) raise VkError {
  let args = build_sub_scan_args("ZSCAN", key, cursor, pattern~, count~)
  parse_zscan_reply(exec.cmd(args))
}

///|
/// Iterate all scored members of sorted set `key` across `ZSCAN` cursors until `"0"`.
pub async fn[E : Executor, T : @vk_proto.FromResp] zscan_all(
  exec : E,
  key : &@vk_proto.ToArg,
  pattern~ : &@vk_proto.ToArg? = None,
  count~ : Int64? = None,
) -> Array[(T, Double)] raise VkError {
  collect_scan_array("0", cursor => zscan(exec, key, cursor, pattern~, count~))
}

///|
fn build_eval_args(
  cmd : String,
  script_or_sha : String,
  keys : Array[&@vk_proto.ToArg],
  args : Array[&@vk_proto.ToArg],
) -> Array[&@vk_proto.ToArg] {
  let out : Array[&@vk_proto.ToArg] = [cmd, script_or_sha, keys.length()]
  for k in keys {
    out.push(k)
  }
  for a in args {
    out.push(a)
  }
  out
}

///|
/// Evaluate a Lua script on the server (`EVAL`).
pub async fn[E : Executor] eval_script(
  exec : E,
  script : String,
  keys~ : Array[&@vk_proto.ToArg] = [],
  args~ : Array[&@vk_proto.ToArg] = [],
) -> @vk_proto.Resp raise VkError {
  exec.cmd(build_eval_args("EVAL", script, keys, args))
}

///|
/// Evaluate a cached Lua script by its SHA-1 digest (`EVALSHA`).
pub async fn[E : Executor] evalsha(
  exec : E,
  sha1 : String,
  keys~ : Array[&@vk_proto.ToArg] = [],
  args~ : Array[&@vk_proto.ToArg] = [],
) -> @vk_proto.Resp raise VkError {
  exec.cmd(build_eval_args("EVALSHA", sha1, keys, args))
}

///|
/// Evaluate a read-only Lua script (`EVAL_RO`), routable to replicas.
pub async fn[E : Executor] eval_ro(
  exec : E,
  script : String,
  keys~ : Array[&@vk_proto.ToArg] = [],
  args~ : Array[&@vk_proto.ToArg] = [],
) -> @vk_proto.Resp raise VkError {
  exec.cmd(build_eval_args("EVAL_RO", script, keys, args))
}

///|
/// Evaluate a cached read-only Lua script by SHA-1 (`EVALSHA_RO`), routable to replicas.
pub async fn[E : Executor] evalsha_ro(
  exec : E,
  sha1 : String,
  keys~ : Array[&@vk_proto.ToArg] = [],
  args~ : Array[&@vk_proto.ToArg] = [],
) -> @vk_proto.Resp raise VkError {
  exec.cmd(build_eval_args("EVALSHA_RO", sha1, keys, args))
}

///|
/// Load a Lua script into the server script cache and return its SHA-1 digest (`SCRIPT LOAD`).
pub async fn[E : Executor] script_load(
  exec : E,
  script : String,
) -> String raise VkError {
  cmd_as(exec, ["SCRIPT", "LOAD", script])
}

///|
/// Cached Lua script helper: computes SHA-1 locally and uses `EVALSHA` (1 RTT warm),
/// falling back to `EVAL` on `NOSCRIPT` (1 RTT cold, Cluster-shard safe).
pub struct Script {
  priv source : String
  priv sha1 : String
}

///|
/// Create a `Script` from Lua `source`, precomputing its SHA-1 digest locally.
pub fn Script::Script(source : String) -> Script {
  { source, sha1: @crypto.sha1_hex(@utf8.encode(source)), }
}

///|
/// Run the script via `EVALSHA` (or `EVALSHA_RO` when `read_only=true`), falling back to `EVAL` on `NOSCRIPT`.
pub async fn[E : Executor] Script::invoke(
  self : Script,
  exec : E,
  keys~ : Array[&@vk_proto.ToArg] = [],
  args~ : Array[&@vk_proto.ToArg] = [],
  read_only~ : Bool = false,
) -> @vk_proto.Resp raise VkError {
  try {
    return if read_only {
      evalsha_ro(exec, self.sha1, keys~, args~)
    } else {
      evalsha(exec, self.sha1, keys~, args~)
    }
  } catch {
    Server(msg) if msg.has_prefix("NOSCRIPT") => ()
    err => raise err
  }
  if read_only {
    eval_ro(exec, self.source, keys~, args~)
  } else {
    eval_script(exec, self.source, keys~, args~)
  }
}
