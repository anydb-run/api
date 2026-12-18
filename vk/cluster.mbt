///|
/// Valkey Cluster client with O(1) `FixedArray[Int32]` 16384-slot routing,
/// `SingleFlight` topology refresh, `MOVED`/`ASK` redirect handling, and
/// parallel scatter-gather helpers (`mget`, `pipeline_by_key`).

///|

///|
const REPLICA_GROUP_STALE : Int32 = -2

///|
/// Controls whether read-only cluster commands route to primaries or replicas.
#derive(Eq, Debug)
pub(all) enum ClusterReadMode {
  PrimaryOnly
  PreferReplica
  ReplicaOnly
}

///|
/// Connection, routing, and retry configuration for a `Cluster` client.
pub struct ClusterConfig {
  seeds : Array[@peer.Peer]
  max_redirections : Int32
  read_mode : ClusterReadMode
  on_redirect : ((Bool, Int32, String) -> Unit)?
  /// Per-node connection template (`host`, `port`, and `database=None` are applied per node).
  node : Config
}

///|
/// Construct a `ClusterConfig` from seed endpoints and optional routing/TLS settings.
pub fn ClusterConfig::ClusterConfig(
  seeds : Array[@peer.Peer],
  node~ : Config = Config::default(),
  max_redirections~ : Int32 = 5,
  read_mode~ : ClusterReadMode = PrimaryOnly,
  on_redirect~ : ((Bool, Int32, String) -> Unit)? = None,
) -> ClusterConfig {
  { seeds, max_redirections, read_mode, on_redirect, node, }
}

///|
fn ClusterConfig::for_node(
  self : ClusterConfig,
  host : String,
  port : Int32,
) -> Config {
  { ..self.node, host, port, database: None, }
}

///|
priv struct ClusterNode {
  host : String
  port : Int32
  addr : String
}

///|
/// Valkey Cluster client with slot-table routing, redirect handling, and per-node pipelining.
pub struct Cluster {
  priv conf : ClusterConfig
  priv pool : @conn.Pool[Client]
  priv slots : FixedArray[Int32]
  priv slot_replica_group : FixedArray[Int32]
  priv mut replica_groups : Array[Array[Int32]]
  priv mut nodes : Array[ClusterNode]
  priv mut node_index : Map[String, Int32]
  priv refresh_flight : @singleflight.Flight[Unit]
  priv mut rr_cursor : Int32
}

///|
fn add_cluster_node(
  nodes : Array[ClusterNode],
  node_index : Map[String, Int32],
  host : String,
  port : Int32,
) -> Int32 {
  let addr = format_addr(host, port)
  if node_index.get(addr) is Some(idx) {
    return idx
  }
  let idx = nodes.length()
  nodes.push({ host, port, addr, })
  node_index[addr] = idx
  idx
}

///|
fn Cluster::ensure_node(self : Cluster, host : String, port : Int32) -> Int32 {
  add_cluster_node(self.nodes, self.node_index, host, port)
}

///|
fn parse_node_endpoint(
  node_info : @vk_proto.Resp,
  fallback_host : String,
) -> (String, Int32)? {
  guard node_info is Array(parts) && parts.length() >= 2 else { return None }
  let raw_host = parts[0].as_text().unwrap_or("")
  let host = if raw_host == "" || raw_host == "?" {
    fallback_host
  } else {
    raw_host
  }
  guard parts[1].as_int() is Some(port_i64) else { return None }
  Some((host, port_i64.to_int()))
}

///|
fn parse_slot_entry(
  item : @vk_proto.Resp,
  fallback_host : String,
) -> (Int32, Int32, String, Int32, Array[(String, Int32)])? {
  guard item is Array(parts) && parts.length() >= 3 else { return None }
  guard parts[0].as_int() is Some(start_s) else { return None }
  guard parts[1].as_int() is Some(end_s) else { return None }
  guard parse_node_endpoint(parts[2], fallback_host) is Some((host, port)) else {
    return None
  }
  let replicas : Array[(String, Int32)] = []
  for i in 3..<parts.length() {
    if parse_node_endpoint(parts[i], fallback_host) is Some((rh, rp)) && rp > 0 {
      replicas.push((rh, rp))
    }
  }
  Some((start_s.to_int(), end_s.to_int(), host, port, replicas))
}

///|
fn Cluster::apply_slots_resp(
  self : Cluster,
  resp : @vk_proto.Resp,
  fallback_host : String,
) -> Unit raise VkError {
  guard resp is Array(ranges) else {
    raise Protocol("expected Array from CLUSTER SLOTS")
  }
  let new_nodes : Array[ClusterNode] = []
  let new_node_index : Map[String, Int32] = Map([])
  let new_slots = FixedArray::make(@vk_proto.SLOT_COUNT, -1)
  let new_slot_rep = FixedArray::make(@vk_proto.SLOT_COUNT, -1)
  let new_rep_groups : Array[Array[Int32]] = []
  let mut mapped_any = false
  for entry in ranges {
    if parse_slot_entry(entry, fallback_host)
      is Some((s, e, host, port, replicas)) {
      if port > 0 {
        let node_idx = add_cluster_node(new_nodes, new_node_index, host, port)
        let mut group_idx : Int32 = -1
        if !replicas.is_empty() {
          let rep_ids : Array[Int32] = Array(capacity=replicas.length())
          for r in replicas {
            rep_ids.push(add_cluster_node(new_nodes, new_node_index, r.0, r.1))
          }
          group_idx = new_rep_groups.length()
          new_rep_groups.push(rep_ids)
        }
        let lo = if s < 0 { 0 } else { s }
        let hi = if e >= @vk_proto.SLOT_COUNT {
          @vk_proto.SLOT_COUNT - 1
        } else {
          e
        }
        let mut slot = lo
        while slot <= hi {
          new_slots[slot] = node_idx
          new_slot_rep[slot] = group_idx
          slot += 1
        }
        mapped_any = true
      }
    }
  }
  if !mapped_any {
    raise Protocol("CLUSTER SLOTS returned empty slot table")
  }
  for old in self.nodes {
    if !new_node_index.contains(old.addr) {
      self.invalidate_node(old.addr)
    }
  }
  self.nodes = new_nodes
  self.node_index = new_node_index
  self.slots.unsafe_blit(0, new_slots, 0, @vk_proto.SLOT_COUNT)
  self.slot_replica_group.unsafe_blit(0, new_slot_rep, 0, @vk_proto.SLOT_COUNT)
  self.replica_groups = new_rep_groups
}

///|
fn Cluster::invalidate_node(self : Cluster, addr : String) -> Unit {
  self.pool.invalidate(addr)
  self.pool.invalidate(addr + "|ro")
}

///|
async fn Cluster::open_node(
  self : Cluster,
  host : String,
  port : Int32,
  as_replica~ : Bool = false,
) -> Client raise VkError {
  let addr = format_addr(host, port)
  let pool_key = if as_replica { addr + "|ro" } else { addr }
  let extra_cmd : Array[@vk_proto.Arg]? = if as_replica {
    Some([Text("READONLY")])
  } else {
    None
  }
  self.pool.acquire(pool_key, () => {
    let (client, extra_reply) = Client::connect_extra(
      self.conf.for_node(host, port),
      extra_cmd~,
    )
    if extra_reply is Some(r) && r.error_message() is Some(msg) {
      client.close()
      raise Server(msg)
    }
    client
  }) catch {
    err => raise as_vk_error(err)
  }
}

///|
/// Refresh the 16384-slot map via `CLUSTER SLOTS`, coalesced with `SingleFlight`.
pub async fn Cluster::refresh_slots(self : Cluster) -> Unit raise VkError {
  if self.pool.is_closed() {
    raise Closed
  }
  self.refresh_flight.run(() => {
    let seen : Map[String, Bool] = Map([])
    let live_candidates : Array[(String, Int32, String)] = []
    let cold_candidates : Array[(String, Int32, String)] = []
    for n in self.nodes {
      if !seen.contains(n.addr) {
        seen[n.addr] = true
        if self.pool.get_if_live(n.addr) is Some(_) {
          live_candidates.push((n.host, n.port, n.addr))
        } else {
          cold_candidates.push((n.host, n.port, n.addr))
        }
      }
    }
    for s in self.conf.seeds {
      let addr = format_addr(s.host, s.port)
      if !seen.contains(addr) {
        seen[addr] = true
        if self.pool.get_if_live(addr) is Some(_) {
          live_candidates.push((s.host, s.port, addr))
        } else {
          cold_candidates.push((s.host, s.port, addr))
        }
      }
    }
    let candidates : Array[(String, Int32, String)] = Array(
      capacity=live_candidates.length() + cold_candidates.length(),
    )
    for c in live_candidates {
      candidates.push(c)
    }
    for c in cold_candidates {
      candidates.push(c)
    }
    let mut last_err : VkError? = None
    for cand in candidates {
      let (host, port, addr) = cand
      try {
        let client = self.open_node(host, port)
        let resp = client.pipe.send_single(
          [Text("CLUSTER"), Text("SLOTS")],
          bypass_tx_gate=true,
        )
        self.apply_slots_resp(resp, host)
        return
      } catch {
        err => {
          let vk_err = as_vk_error(err)
          if vk_err.is_transport() {
            self.invalidate_node(addr)
          }
          last_err = Some(vk_err)
        }
      }
    }
    match last_err {
      Some(e) => raise e
      None => raise Transport("no cluster seed addresses configured")
    }
  }) catch {
    err => raise as_vk_error(err)
  }
}

///|
/// Connect to a Valkey Cluster by bootstrapping `CLUSTER SLOTS` from `conf.seeds`.
pub async fn Cluster::connect(conf : ClusterConfig) -> Cluster raise VkError {
  if conf.seeds.is_empty() {
    raise Protocol("ClusterConfig requires at least one seed")
  }
  let pool : @conn.Pool[Client] = Pool(
    is_closed=(c : Client) => c.is_closed(),
    close_conn=(c : Client) => c.close(),
    closed_error=() => Closed,
  )
  let client : Cluster = {
    conf,
    pool,
    slots: FixedArray::make(@vk_proto.SLOT_COUNT, -1),
    slot_replica_group: FixedArray::make(@vk_proto.SLOT_COUNT, -1),
    replica_groups: [],
    nodes: [],
    node_index: Map([]),
    refresh_flight: Flight(),
    rr_cursor: 0,
  }
  errdefer client.close()
  client.refresh_slots()
  client
}

///|
/// Connect a temporary `Cluster`, run `f`, and ensure `close()` runs.
pub async fn[T] with_cluster(
  conf : ClusterConfig,
  f : async (Cluster) -> T,
) -> T {
  let client = Cluster::connect(conf)
  defer client.close()
  f(client)
}

///|
/// Return whether this `Cluster` client has been closed.
pub fn Cluster::is_closed(self : Cluster) -> Bool {
  self.pool.is_closed()
}

///|
/// Close the cluster client and all pooled node connections.
pub fn Cluster::close(self : Cluster) -> Unit {
  self.pool.close_all()
}

///|
/// Return the number of distinct cluster nodes currently known in the topology table.
pub fn Cluster::node_count(self : Cluster) -> Int32 {
  self.nodes.length()
}

///|
/// Look up the cached cluster node `(host, port)` responsible for `slot`.
pub fn Cluster::slot_node(self : Cluster, slot : Int32) -> (String, Int32)? {
  if slot < 0 || slot >= @vk_proto.SLOT_COUNT {
    return None
  }
  let idx = self.slots[slot]
  if idx >= 0 && idx < self.nodes.length() {
    let n = self.nodes[idx]
    Some((n.host, n.port))
  } else {
    None
  }
}

///|
fn Cluster::pick_node_for_slot(
  self : Cluster,
  slot : Int32,
  read_only~ : Bool = false,
) -> (ClusterNode, Bool) raise VkError {
  if read_only &&
    (self.conf.read_mode is PreferReplica || self.conf.read_mode is ReplicaOnly) {
    if slot >= 0 && slot < @vk_proto.SLOT_COUNT {
      let g_idx = self.slot_replica_group[slot]
      if g_idx >= 0 && g_idx < self.replica_groups.length() {
        let reps = self.replica_groups[g_idx]
        if !reps.is_empty() {
          let r_pos = (self.rr_cursor & 0x7fff_ffff) % reps.length()
          self.rr_cursor += 1
          let n_idx = reps[r_pos]
          if n_idx >= 0 && n_idx < self.nodes.length() {
            return (self.nodes[n_idx], true)
          }
        }
      }
    }
    if self.conf.read_mode is ReplicaOnly {
      raise Transport("no replica available for cluster slot \{slot}")
    }
  }
  if slot >= 0 && slot < @vk_proto.SLOT_COUNT {
    let idx = self.slots[slot]
    if idx >= 0 && idx < self.nodes.length() {
      return (self.nodes[idx], false)
    }
  }
  if !self.nodes.is_empty() {
    let i = (self.rr_cursor & 0x7fff_ffff) % self.nodes.length()
    self.rr_cursor += 1
    return (self.nodes[i], false)
  }
  let seed = self.conf.seeds[0]
  (
    {
      host: seed.host,
      port: seed.port,
      addr: format_addr(seed.host, seed.port),
    },
    false,
  )
}

///|
fn parse_cluster_redirect(msg : String) -> (Bool, Int32, String, Int32)? {
  let (is_ask, rest) = if msg.strip_prefix("MOVED ") is Some(r) {
    (false, r)
  } else if msg.strip_prefix("ASK ") is Some(r) {
    (true, r)
  } else {
    return None
  }
  guard rest.find(" ") is Some(sp) else { return None }
  let slot = @string.parse_int(rest[:sp].to_owned()) catch { _ => return None }
  let host_port = rest[sp + 1:].to_owned()
  let peer = @peer.Peer::parse(host_port, default_port=6379) catch {
    _ => return None
  }
  Some((is_ask, slot, peer.host, peer.port))
}

///|
fn Cluster::update_slot_owner(
  self : Cluster,
  r_slot : Int32,
  r_idx : Int32,
) -> Unit {
  if r_slot >= 0 && r_slot < @vk_proto.SLOT_COUNT && self.slots[r_slot] != r_idx {
    self.slots[r_slot] = r_idx
    self.slot_replica_group[r_slot] = REPLICA_GROUP_STALE
  }
}

///|
async fn Cluster::ensure_replica_fresh_for_slot(
  self : Cluster,
  slot : Int32,
  read_only : Bool,
) -> Unit noraise {
  if read_only &&
    (self.conf.read_mode is PreferReplica || self.conf.read_mode is ReplicaOnly) &&
    slot >= 0 &&
    slot < @vk_proto.SLOT_COUNT &&
    self.slot_replica_group[slot] == REPLICA_GROUP_STALE {
    self.refresh_slots_quietly()
  }
}

///|
async fn Cluster::refresh_slots_quietly(self : Cluster) -> Unit noraise {
  ignore(self.refresh_slots() catch { _ => () })
}

///|
fn Cluster::max_hops(self : Cluster) -> Int32 {
  if self.conf.max_redirections <= 0 {
    1
  } else {
    self.conf.max_redirections
  }
}

///|
/// Record a `MOVED`/`ASK` redirect (updating the slot owner for `MOVED`),
/// fire `on_redirect`, and return the target node.
fn Cluster::note_redirect(
  self : Cluster,
  is_ask : Bool,
  r_slot : Int32,
  r_host : String,
  r_port : Int32,
) -> ClusterNode {
  let r_idx = self.ensure_node(r_host, r_port)
  if !is_ask {
    self.update_slot_owner(r_slot, r_idx)
  }
  let node = self.nodes[r_idx]
  if self.conf.on_redirect is Some(hook) {
    hook(is_ask, r_slot, node.addr)
  }
  node
}

///|
/// A node connection was lost: drop it and refresh the slot map (topology
/// probably changed), ignoring refresh failures.
async fn Cluster::on_node_lost(self : Cluster, addr : String) -> Unit noraise {
  self.invalidate_node(addr)
  self.refresh_slots_quietly()
}

///|
fn parse_arg_positive_int(arg : @vk_proto.Arg) -> Int32 {
  match arg {
    Int(n) => n.to_int()
    Text(s) => @string.parse_int(s) catch { _ => 0 }
    Bytes(b) => @buf.parse_ascii_int64(b).unwrap_or(0L).to_int()
    _ => 0
  }
}

///|
/// First key argument of `raw`, given its upper-cased command `name`.
fn extract_route_key_arg(
  name : String,
  raw : Array[@vk_proto.Arg],
) -> @vk_proto.Arg? {
  let n = raw.length()
  let idx = match name {
    "EVAL" | "EVALSHA" | "EVAL_RO" | "EVALSHA_RO" | "FCALL" | "FCALL_RO" =>
      if n >= 4 && parse_arg_positive_int(raw[2]) > 0 {
        3
      } else {
        -1
      }
    // `<cmd> <subcommand|op> key ..` and `<cmd> numkeys key ..`
    "XGROUP"
    | "XINFO"
    | "BITOP"
    | "OBJECT"
    | "MEMORY"
    | "ZUNION"
    | "ZINTER"
    | "ZDIFF"
    | "ZINTERCARD"
    | "SINTERCARD"
    | "LMPOP"
    | "ZMPOP" => 2
    // `<cmd> timeout numkeys key ..`
    "BLMPOP" | "BZMPOP" => 3
    "XREAD" | "XREADGROUP" => {
      let mut found = -1
      for i in 1..<(n - 1) {
        if @vk_proto.arg_text_upper(raw[i]) is Some("STREAMS") {
          found = i + 1
          break
        }
      }
      found
    }
    _ => 1
  }
  if idx >= 1 && idx < n {
    Some(raw[idx])
  } else {
    None
  }
}

///|
const CLUSTER_CONTROL_MSG : String = "session/transaction control commands are disallowed on Cluster"

///|
/// A routed cluster command: caller position, hash slot, args, read-only flag.
priv struct ClusterItem {
  orig_idx : Int32
  slot : Int32
  raw : Array[@vk_proto.Arg]
  ro : Bool
}

///|
/// Classify `raw` once (control guard, read-only flag and, unless `key_slot`
/// is given, the routing slot from its key argument).
fn prepare_item(
  orig_idx : Int32,
  raw : Array[@vk_proto.Arg],
  key_slot : Int32?,
) -> ClusterItem raise VkError {
  let name = @vk_proto.cmd_name(raw)
  if @vk_proto.is_control_named(name, raw) {
    raise Protocol(CLUSTER_CONTROL_MSG)
  }
  let slot = match key_slot {
    Some(s) => s
    None =>
      match extract_route_key_arg(name, raw) {
        Some(k) => @vk_proto.key_slot_arg(k)
        None => 0
      }
  }
  { orig_idx, slot, raw, ro: @vk_proto.is_readonly_named(name, raw), }
}

///|
async fn Cluster::send_single_slot(
  self : Cluster,
  raw : Array[@vk_proto.Arg],
  slot : Int32,
  can_replay~ : Bool,
  prefer_replica~ : Bool = true,
) -> @vk_proto.Resp raise VkError {
  if self.pool.is_closed() {
    raise Closed
  }
  let ro = prefer_replica && can_replay
  self.ensure_replica_fresh_for_slot(slot, ro)
  let (init_node, init_rep) = self.pick_node_for_slot(slot, read_only=ro)
  let mut node = init_node
  let mut is_replica = init_rep
  let mut use_asking = false
  let max_hops = self.max_hops()
  let mut attempt = 0
  let mut refreshed = false
  while attempt <= max_hops {
    let res : Result[@vk_proto.Resp, VkError] = try {
      let client = self.open_node(node.host, node.port, as_replica=is_replica)
      let resp = if use_asking {
        let replies = client.pipe.send_batch(
          [[Text("ASKING")], raw],
          bypass_tx_gate=false,
        )
        if replies[0].error_message() is Some(msg) {
          raise Server(msg)
        }
        let r = replies[1]
        if r.error_message() is Some(msg) {
          raise Server(msg)
        }
        r
      } else {
        client.pipe.send_single(raw, bypass_tx_gate=false)
      }
      Ok(resp)
    } catch {
      err => Err(as_vk_error(err))
    }
    match res {
      Ok(r) => return r
      Err(Server(msg)) =>
        match parse_cluster_redirect(msg) {
          Some((is_ask, r_slot, r_host, r_port)) => {
            node = self.note_redirect(is_ask, r_slot, r_host, r_port)
            use_asking = is_ask
            is_replica = false
            attempt += 1
          }
          None => raise Server(msg)
        }
      Err(err) => {
        guard err.is_transport() else { raise err }
        if is_replica && self.conf.read_mode is PreferReplica {
          // Fall back cleanly to primary on replica failure.
          self.invalidate_node(node.addr)
          let (p_node, _) = self.pick_node_for_slot(slot, read_only=false)
          node = p_node
          is_replica = false
          use_asking = false
          attempt += 1
          continue
        }
        if refreshed {
          self.invalidate_node(node.addr)
          raise err
        }
        // Always refresh the slot map after a lost node, but only replay
        // commands that are safe to execute twice.
        refreshed = true
        self.on_node_lost(node.addr)
        guard can_replay else { raise err }
        let (next_n, next_rep) = self.pick_node_for_slot(slot, read_only=ro)
        node = next_n
        is_replica = next_rep
        use_asking = false
        attempt += 1
      }
    }
  }
  raise Protocol("exceeded maximum Valkey Cluster redirections")
}

///|
async fn Cluster::send_single_slot_inline(
  self : Cluster,
  item : ClusterItem,
  slot : Int32,
) -> @vk_proto.Resp raise VkError {
  self.send_single_slot(
    item.raw,
    slot,
    can_replay=item.ro,
    prefer_replica=false,
  ) catch {
    Server(msg) => Error(msg)
    err => raise err
  }
}

///|
/// Execute an atomic 1-RTT `MULTI ... EXEC` batch routed to the primary owner
/// of `key`'s hash slot (handling `MOVED` and `[ASKING, MULTI, ..., EXEC]` redirects).
pub async fn Cluster::tx_batch_for_key(
  self : Cluster,
  key : &@vk_proto.ToArg,
  commands : Array[Array[&@vk_proto.ToArg]],
) -> Array[@vk_proto.Resp]? raise VkError {
  if commands.is_empty() {
    return Some([])
  }
  if self.pool.is_closed() {
    raise Closed
  }
  let raw_cmds = commands.map(to_raw_args)
  if @vk_proto.is_pipeline_control_cmd(raw_cmds) {
    raise Protocol(
      "session/transaction control commands are disallowed inside tx_batch_for_key",
    )
  }
  let slot = @vk_proto.key_slot_arg(key.to_arg())
  let (init_node, _) = self.pick_node_for_slot(slot, read_only=false)
  let mut node = init_node
  let mut use_asking = false
  let max_hops = self.max_hops()
  let mut attempt = 0
  while attempt <= max_hops {
    let res : Result[Array[@vk_proto.Resp]?, VkError] = try {
      let client = self.open_node(node.host, node.port, as_replica=false)
      let batch = tx_batch_commands(raw_cmds, asking=use_asking)
      let replies = client.pipe.conn.with_exclusive(() => {
        client.pipe.send_batch(batch, bypass_tx_gate=true)
      }) catch {
        err => raise as_vk_error(err)
      }
      let offset = if use_asking {
        if replies[0].error_message() is Some(m) {
          raise Server(m)
        }
        1
      } else {
        0
      }
      Ok(parse_exec_batch(replies, offset, raw_cmds.length()))
    } catch {
      err => Err(as_vk_error(err))
    }
    match res {
      Ok(out) => return out
      Err(Server(msg)) =>
        match parse_cluster_redirect(msg) {
          Some((is_ask, r_slot, r_host, r_port)) => {
            node = self.note_redirect(is_ask, r_slot, r_host, r_port)
            use_asking = is_ask
            attempt += 1
          }
          None => raise Server(msg)
        }
      Err(err) => {
        // Never replay a transaction; just repair routing for the next call.
        if err.is_transport() {
          self.on_node_lost(node.addr)
        }
        raise err
      }
    }
  }
  raise Protocol("exceeded maximum Valkey Cluster redirections")
}

///|
/// Execute `args` routed explicitly by `key`'s hash slot.
pub async fn Cluster::cmd_for_key(
  self : Cluster,
  key : String,
  args : Array[&@vk_proto.ToArg],
) -> @vk_proto.Resp raise VkError {
  let item = prepare_item(0, to_raw_args(args), Some(@vk_proto.key_slot(key)))
  self.send_single_slot(item.raw, item.slot, can_replay=item.ro)
}

///|
/// Execute `args` routed explicitly by raw binary `key`'s hash slot.
pub async fn Cluster::cmd_for_key_bytes(
  self : Cluster,
  key : BytesView,
  args : Array[&@vk_proto.ToArg],
) -> @vk_proto.Resp raise VkError {
  let item = prepare_item(
    0,
    to_raw_args(args),
    Some(@vk_proto.key_slot_bytes(key)),
  )
  self.send_single_slot(item.raw, item.slot, can_replay=item.ro)
}

///|
pub impl Executor for Cluster with fn cmd(self, args) {
  let item = prepare_item(0, to_raw_args(args), None)
  self.send_single_slot(item.raw, item.slot, can_replay=item.ro)
}

///|
priv struct RedirectItem {
  item : ClusterItem
  is_ask : Bool
  slot : Int32
  node : ClusterNode
}

///|
async fn Cluster::dispatch_grouped_batches(
  self : Cluster,
  out : Array[@vk_proto.Resp],
  items : Array[ClusterItem],
  allow_replica~ : Bool,
  allow_fallback~ : Bool,
) -> Array[RedirectItem] raise VkError {
  if allow_replica &&
    (self.conf.read_mode is PreferReplica || self.conf.read_mode is ReplicaOnly) {
    for item in items {
      if item.ro &&
        item.slot >= 0 &&
        item.slot < @vk_proto.SLOT_COUNT &&
        self.slot_replica_group[item.slot] == REPLICA_GROUP_STALE {
        self.refresh_slots_quietly()
        break
      }
    }
  }
  let grouped : Map[String, (ClusterNode, Bool, Array[ClusterItem])] = Map([])
  let group_order : Array[String] = []
  for item in items {
    let (node, is_rep) = self.pick_node_for_slot(
      item.slot,
      read_only=allow_replica && item.ro,
    )
    let g_key = if is_rep { node.addr + "|ro" } else { node.addr }
    match grouped.get(g_key) {
      Some((_, _, bucket)) => bucket.push(item)
      None => {
        grouped[g_key] = (node, is_rep, [item])
        group_order.push(g_key)
      }
    }
  }
  let per_group_redirects = @exec.map_concurrent(group_order, async fn(
    g_key,
  ) -> Array[RedirectItem] {
    let (node, is_rep, bucket) = grouped[g_key]
    let batch : Array[Array[@vk_proto.Arg]] = bucket.map(e => e.raw)
    let send_res : Result[Array[@vk_proto.Resp], VkError] = try {
      let client = self.open_node(node.host, node.port, as_replica=is_rep)
      Ok(client.pipe.send_batch(batch, bypass_tx_gate=false))
    } catch {
      err => Err(as_vk_error(err))
    }
    let replies = match send_res {
      Ok(rs) => rs
      Err(vk_err) => {
        if vk_err.is_transport() {
          if allow_fallback && is_rep && self.conf.read_mode is PreferReplica {
            self.invalidate_node(node.addr)
            return self.dispatch_grouped_batches(
              out,
              bucket,
              allow_replica=false,
              allow_fallback=true,
            )
          }
          if !allow_fallback {
            self.invalidate_node(node.addr)
            raise vk_err
          }
          // Always refresh after a lost node; only replay read-only batches.
          self.on_node_lost(node.addr)
          if bucket.iter().all(item => item.ro) {
            return self.dispatch_grouped_batches(
              out,
              bucket,
              allow_replica~,
              allow_fallback=false,
            )
          }
        }
        raise vk_err
      }
    }
    let local_redirects : Array[RedirectItem] = []
    for j in 0..<bucket.length() {
      let item = bucket[j]
      let reply = replies[j]
      if reply.error_message() is Some(msg) &&
        parse_cluster_redirect(msg) is Some((is_ask, r_slot, r_host, r_port)) {
        let r_node = self.note_redirect(is_ask, r_slot, r_host, r_port)
        local_redirects.push({ item, is_ask, slot: r_slot, node: r_node, })
      } else {
        out[item.orig_idx] = reply
      }
    }
    local_redirects
  }) catch {
    err => raise as_vk_error(err)
  }
  let redirects : Array[RedirectItem] = []
  for r_list in per_group_redirects {
    for r in r_list {
      redirects.push(r)
    }
  }
  redirects
}

///|
async fn Cluster::pipeline_items(
  self : Cluster,
  items : Array[ClusterItem],
) -> Array[@vk_proto.Resp] raise VkError {
  if items.is_empty() {
    return []
  }
  if self.pool.is_closed() {
    raise Closed
  }
  let out : Array[@vk_proto.Resp] = Array::make(items.length(), Null)
  let redirects = self.dispatch_grouped_batches(
    out,
    items,
    allow_replica=true,
    allow_fallback=true,
  )
  let r_groups : Map[String, (ClusterNode, Array[RedirectItem])] = Map([])
  let r_order : Array[String] = []
  for r in redirects {
    match r_groups.get(r.node.addr) {
      Some((_, bucket)) => bucket.push(r)
      None => {
        r_groups[r.node.addr] = (r.node, [r])
        r_order.push(r.node.addr)
      }
    }
  }
  if !r_order.is_empty() {
    let _ = @exec.map_concurrent(r_order, async fn(addr) -> Unit {
      let (node, bucket) = r_groups[addr]
      let batch : Array[Array[@vk_proto.Arg]] = Array(
        capacity=bucket.length() * 2,
      )
      for r in bucket {
        if r.is_ask {
          batch.push([Text("ASKING")])
        }
        batch.push(r.item.raw)
      }
      let replies : Array[@vk_proto.Resp] = try {
        let client = self.open_node(node.host, node.port, as_replica=false)
        client.pipe.send_batch(batch, bypass_tx_gate=false)
      } catch {
        err => {
          let vk_err = as_vk_error(err)
          if vk_err.is_transport() {
            self.on_node_lost(addr)
          }
          raise vk_err
        }
      }
      let mut r_off = 0
      for r in bucket {
        if r.is_ask {
          r_off += 1
        }
        let reply = replies[r_off]
        r_off += 1
        out[r.item.orig_idx] = if reply.error_message() is Some(msg) &&
          parse_cluster_redirect(msg) is Some(_) {
          self.send_single_slot_inline(r.item, r.slot)
        } else {
          reply
        }
      }
    }) catch {
      err => raise as_vk_error(err)
    }
  }
  out
}

///|
fn prepare_items(
  entries : Array[(Int32?, Array[@vk_proto.Arg])],
) -> Array[ClusterItem] raise VkError {
  let items : Array[ClusterItem] = Array(capacity=entries.length())
  for i, e in entries {
    items.push(prepare_item(i, e.1, e.0))
  }
  items
}

///|
/// Execute a list of `(key, command)` items concurrently, coalescing commands
/// that land on the same Valkey Cluster node into one pipeline per node while
/// transparently handling per-item `MOVED`/`ASK` redirects and restoring caller order.
pub async fn Cluster::pipeline_by_key(
  self : Cluster,
  items : Array[(String, Array[&@vk_proto.ToArg])],
) -> Array[@vk_proto.Resp] raise VkError {
  self.pipeline_items(
    prepare_items(
      items.map(it => (Some(@vk_proto.key_slot(it.0)), to_raw_args(it.1))),
    ),
  )
}

///|
/// Binary-key variant of `pipeline_by_key`.
pub async fn Cluster::pipeline_by_key_bytes(
  self : Cluster,
  items : Array[(Bytes, Array[&@vk_proto.ToArg])],
) -> Array[@vk_proto.Resp] raise VkError {
  self.pipeline_items(
    prepare_items(
      items.map(it => (Some(@vk_proto.key_slot_bytes(it.0)), to_raw_args(it.1))),
    ),
  )
}

///|
async fn Cluster::mget_raw(
  self : Cluster,
  keys : Array[@vk_proto.Arg],
) -> Array[@vk_proto.Resp] raise VkError {
  if keys.is_empty() {
    return []
  }
  let items : Array[ClusterItem] = Array(capacity=keys.length())
  for i, k in keys {
    items.push({
      orig_idx: i,
      slot: @vk_proto.key_slot_arg(k),
      raw: [Text("GET"), k],
      ro: true,
    })
  }
  self.pipeline_items(items)
}

///|
/// Execute an `MGET` across arbitrary hash slots in parallel by pipelining `GET`
/// per cluster owner node in 1 RTT (avoiding `CROSSSLOT` errors) and restoring caller key order.
pub async fn Cluster::mget(
  self : Cluster,
  keys : Array[String],
) -> Array[String?] raise VkError {
  let raw_res = self.mget_raw(keys.map(k => Text(k)))
  let out : Array[String?] = Array(capacity=raw_res.length())
  for r in raw_res {
    if r.error_message() is Some(msg) {
      raise Server(msg)
    }
    out.push(decode_resp(r))
  }
  out
}

///|
/// Binary-key and binary-value variant of `mget`.
pub async fn Cluster::mget_bytes(
  self : Cluster,
  keys : Array[Bytes],
) -> Array[Bytes?] raise VkError {
  let raw_res = self.mget_raw(keys.map(k => Bytes(k)))
  let out : Array[Bytes?] = Array(capacity=raw_res.length())
  for r in raw_res {
    if r.error_message() is Some(msg) {
      raise Server(msg)
    }
    out.push(decode_resp(r))
  }
  out
}

///|
pub impl Executor for Cluster with fn pipeline(self, commands) {
  self.pipeline_items(prepare_items(commands.map(c => (None, to_raw_args(c)))))
}

///|
pub extend Cluster with Executor::{cmd, pipeline}
