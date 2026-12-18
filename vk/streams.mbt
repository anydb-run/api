///|
/// Typed Valkey Streams (`XADD` / `XREAD` / `XGROUP` / `XREADGROUP` / `XACK`)
/// and Geospatial (`GEOADD` / `GEODIST` / `GEOPOS` / `GEOSEARCH`) helpers.

///|
/// Entry returned from a Valkey stream with its entry ID and field-value pairs.
#derive(Eq, Debug)
pub struct StreamEntry {
  id : String
  fields : Array[(Bytes, Bytes)]
}

///|
fn parse_stream_entry(resp : @vk_proto.Resp) -> StreamEntry raise VkError {
  match resp {
    Array([id_r, Null]) => { id: decode_resp(id_r), fields: [], }
    Array([id_r, Array(kvs)]) => {
      let id : String = decode_resp(id_r)
      let fields : Array[(Bytes, Bytes)] = []
      let mut i = 0
      while i + 1 < kvs.length() {
        let k : Bytes = decode_resp(kvs[i])
        let v : Bytes = decode_resp(kvs[i + 1])
        fields.push((k, v))
        i += 2
      }
      { id, fields, }
    }
    _ => raise Decode("expected [id, fields] stream entry")
  }
}

///|
fn parse_stream_entries(
  resp : @vk_proto.Resp,
) -> Array[StreamEntry] raise VkError {
  guard resp is Array(items) else {
    raise Decode("expected Array of stream entries")
  }
  let out : Array[StreamEntry] = Array(capacity=items.length())
  for it in items {
    out.push(parse_stream_entry(it))
  }
  out
}

///|
fn parse_xread_reply(
  resp : @vk_proto.Resp,
) -> Map[String, Array[StreamEntry]] raise VkError {
  let out : Map[String, Array[StreamEntry]] = Map([])
  match resp {
    Null => out
    Map(pairs) => {
      for p in pairs {
        let key : String = decode_resp(p.0)
        out[key] = parse_stream_entries(p.1)
      }
      out
    }
    Array(streams) => {
      for s in streams {
        guard s is Array([k_r, entries_r]) else {
          raise Decode("expected [stream, entries] in XREAD reply")
        }
        let key : String = decode_resp(k_r)
        out[key] = parse_stream_entries(entries_r)
      }
      out
    }
    _ => raise Decode("expected Map/Array/Null from XREAD")
  }
}

///|
/// Append an entry to stream `key` (`XADD`) and return the assigned entry ID.
pub async fn[E : Executor] xadd(
  exec : E,
  key : &@vk_proto.ToArg,
  fields : Array[(&@vk_proto.ToArg, Bytes)],
  id~ : String = "*",
  max_len~ : Int64? = None,
  approximate~ : Bool = true,
) -> String raise VkError {
  let args : Array[&@vk_proto.ToArg] = ["XADD", key]
  if max_len is Some(limit) {
    args.push("MAXLEN")
    if approximate {
      args.push("~")
    }
    args.push(limit)
  }
  args.push(id)
  for f in fields {
    args.push(f.0)
    args.push(f.1)
  }
  cmd_as(exec, args)
}

///|
/// Return the number of entries in stream `key` (`XLEN`).
pub async fn[E : Executor] xlen(
  exec : E,
  key : &@vk_proto.ToArg,
) -> Int64 raise VkError {
  cmd_as(exec, ["XLEN", key])
}

///|
/// Delete the specified entry `ids` from stream `key` (`XDEL`) and return the count deleted.
pub async fn[E : Executor] xdel(
  exec : E,
  key : &@vk_proto.ToArg,
  ids : Array[String],
) -> Int64 raise VkError {
  if ids.is_empty() {
    return 0L
  }
  let args : Array[&@vk_proto.ToArg] = ["XDEL", key]
  for id in ids {
    args.push(id)
  }
  cmd_as(exec, args)
}

///|
/// Read entries from stream `key` between `start` and `stop` (`XRANGE`).
pub async fn[E : Executor] xrange(
  exec : E,
  key : &@vk_proto.ToArg,
  start~ : String = "-",
  stop~ : String = "+",
  count~ : Int64? = None,
) -> Array[StreamEntry] raise VkError {
  let args : Array[&@vk_proto.ToArg] = ["XRANGE", key, start, stop]
  if count is Some(c) {
    args.push("COUNT")
    args.push(c)
  }
  parse_stream_entries(exec.cmd(args))
}

///|
/// Read entries from one or more `(stream, id)` pairs (`XREAD`), optionally blocking up to `block_ms`.
pub async fn[E : Executor] xread(
  exec : E,
  streams : Array[(String, String)],
  count~ : Int64? = None,
  block_ms~ : Int64? = None,
) -> Map[String, Array[StreamEntry]] raise VkError {
  if streams.is_empty() {
    return Map([])
  }
  let args : Array[&@vk_proto.ToArg] = ["XREAD"]
  if count is Some(c) {
    args.push("COUNT")
    args.push(c)
  }
  if block_ms is Some(ms) {
    args.push("BLOCK")
    args.push(ms)
  }
  args.push("STREAMS")
  for s in streams {
    args.push(s.0)
  }
  for s in streams {
    args.push(s.1)
  }
  parse_xread_reply(exec.cmd(args))
}

///|
/// Create a consumer group `group` on stream `key` starting at `id` (`XGROUP CREATE`).
pub async fn[E : Executor] xgroup_create(
  exec : E,
  key : &@vk_proto.ToArg,
  group : String,
  id~ : String = "$",
  mkstream~ : Bool = true,
) -> Bool raise VkError {
  let args : Array[&@vk_proto.ToArg] = ["XGROUP", "CREATE", key, group, id]
  if mkstream {
    args.push("MKSTREAM")
  }
  let r : String = cmd_as(exec, args)
  r == "OK"
}

///|
/// Read entries for `consumer` in `group` from one or more `(stream, id)` pairs (`XREADGROUP`).
pub async fn[E : Executor] xreadgroup(
  exec : E,
  group : String,
  consumer : String,
  streams : Array[(String, String)],
  count~ : Int64? = None,
  block_ms~ : Int64? = None,
  noack~ : Bool = false,
) -> Map[String, Array[StreamEntry]] raise VkError {
  if streams.is_empty() {
    return Map([])
  }
  let args : Array[&@vk_proto.ToArg] = ["XREADGROUP", "GROUP", group, consumer]
  if count is Some(c) {
    args.push("COUNT")
    args.push(c)
  }
  if block_ms is Some(ms) {
    args.push("BLOCK")
    args.push(ms)
  }
  if noack {
    args.push("NOACK")
  }
  args.push("STREAMS")
  for s in streams {
    args.push(s.0)
  }
  for s in streams {
    args.push(s.1)
  }
  parse_xread_reply(exec.cmd(args))
}

///|
/// Acknowledge processed entry `ids` for `group` on stream `key` (`XACK`).
pub async fn[E : Executor] xack(
  exec : E,
  key : &@vk_proto.ToArg,
  group : String,
  ids : Array[String],
) -> Int64 raise VkError {
  if ids.is_empty() {
    return 0L
  }
  let args : Array[&@vk_proto.ToArg] = ["XACK", key, group]
  for id in ids {
    args.push(id)
  }
  cmd_as(exec, args)
}

///|
/// Add geospatial `(lon, lat, member)` items to `key` (`GEOADD`).
pub async fn[E : Executor] geoadd(
  exec : E,
  key : &@vk_proto.ToArg,
  items : Array[(Double, Double, &@vk_proto.ToArg)],
) -> Int64 raise VkError {
  if items.is_empty() {
    return 0L
  }
  let args : Array[&@vk_proto.ToArg] = ["GEOADD", key]
  for it in items {
    args.push(it.0)
    args.push(it.1)
    args.push(it.2)
  }
  cmd_as(exec, args)
}

///|
/// Return the distance between `member1` and `member2` in `key` (`GEODIST`).
pub async fn[E : Executor] geodist(
  exec : E,
  key : &@vk_proto.ToArg,
  member1 : &@vk_proto.ToArg,
  member2 : &@vk_proto.ToArg,
  unit~ : String = "m",
) -> Double? raise VkError {
  cmd_as(exec, ["GEODIST", key, member1, member2, unit])
}

///|
/// Return `(lon, lat)` coordinates for each member in `key`, or `None` if absent (`GEOPOS`).
pub async fn[E : Executor] geopos(
  exec : E,
  key : &@vk_proto.ToArg,
  members : Array[&@vk_proto.ToArg],
) -> Array[(Double, Double)?] raise VkError {
  if members.is_empty() {
    return []
  }
  let args : Array[&@vk_proto.ToArg] = ["GEOPOS", key]
  for m in members {
    args.push(m)
  }
  guard exec.cmd(args) is Array(items) else {
    raise Decode("expected Array from GEOPOS")
  }
  let out : Array[(Double, Double)?] = Array(capacity=items.length())
  for it in items {
    match it {
      Null => out.push(None)
      Array([lon_r, lat_r]) =>
        out.push(Some((decode_resp(lon_r), decode_resp(lat_r))))
      _ => raise Decode("expected [lon, lat] or Null in GEOPOS")
    }
  }
  out
}

///|
/// Search `key` by radius around `(lon, lat)` (`GEOSEARCH`) and return matching member names.
pub async fn[E : Executor] geosearch(
  exec : E,
  key : &@vk_proto.ToArg,
  lon~ : Double,
  lat~ : Double,
  radius~ : Double,
  unit~ : String = "km",
  asc~ : Bool = true,
  count~ : Int64? = None,
) -> Array[String] raise VkError {
  let args : Array[&@vk_proto.ToArg] = [
    "GEOSEARCH", key, "FROMLONLAT", lon, lat, "BYRADIUS", radius, unit,
  ]
  if asc {
    args.push("ASC")
  } else {
    args.push("DESC")
  }
  if count is Some(c) {
    args.push("COUNT")
    args.push(c)
  }
  cmd_as(exec, args)
}
