///|
/// Valkey Sentinel HA client with `GET-MASTER-ADDR-BY-NAME` / `REPLICAS` discovery,
/// 1-RTT pipelined `ROLE` verification, `SingleFlight` reconnect coalescing, and
/// `READONLY` stale-primary invalidation without mutating command replay.

///|
/// Target server role discovered via Valkey Sentinel.
#derive(Eq, Debug)
pub(all) enum SentinelRole {
  Primary
  Replica
}

///|
/// Configuration for Sentinel-backed Valkey discovery and connection management.
pub struct SentinelConfig {
  sentinels : Array[@peer.Peer]
  master_name : String
  role : SentinelRole
  sentinel_username : String?
  sentinel_password : String?
  fallback_to_primary : Bool
  /// Per-node connection template (`host` and `port` are replaced per discovered node).
  node : Config
}

///|
/// Construct a `SentinelConfig` targeting `master_name` via the given `sentinels`.
pub fn SentinelConfig::SentinelConfig(
  sentinels : Array[@peer.Peer],
  master_name~ : String,
  role~ : SentinelRole = Primary,
  sentinel_username~ : String? = None,
  sentinel_password~ : String? = None,
  fallback_to_primary~ : Bool = false,
  node~ : Config = Config::default(),
) -> SentinelConfig {
  {
    sentinels,
    master_name,
    role,
    sentinel_username,
    sentinel_password,
    fallback_to_primary,
    node,
  }
}

///|
fn SentinelConfig::for_sentinel(
  self : SentinelConfig,
  p : @peer.Peer,
) -> Config {
  {
    ..self.node,
    host: p.host,
    port: p.port,
    username: self.sentinel_username,
    password: self.sentinel_password,
    database: None,
    client_name: None,
  }
}

///|
fn SentinelConfig::for_data_node(
  self : SentinelConfig,
  host : String,
  port : Int32,
) -> Config {
  { ..self.node, host, port, }
}

///|
/// Sentinel-managed Valkey client with automatic topology discovery and role verification.
pub struct Sentinel {
  priv conf : SentinelConfig
  priv pool : @conn.Pool[Client]
  priv resolve_flight : @singleflight.Flight[String]
  priv mut active_node : String?
  priv mut sentinel_cursor : Int32
  priv mut replica_cursor : Int32
  priv close_cond : @exec.Cond
}

///|
fn parse_replica_info_map(info : @vk_proto.Resp) -> (String, Int32, Bool)? {
  let fields : Map[String, String] = Map([])
  match info {
    Map(pairs) =>
      for p in pairs {
        if (p.0.as_text(), p.1.as_text()) is (Some(k), Some(v)) {
          fields[k] = v
        }
      }
    Array(items) => {
      let mut i = 0
      while i + 1 < items.length() {
        if (items[i].as_text(), items[i + 1].as_text()) is (Some(k), Some(v)) {
          fields[k] = v
        }
        i += 2
      }
    }
    _ => return None
  }
  let host = fields.get("ip").unwrap_or("")
  let port_s = fields.get("port").unwrap_or("")
  if host == "" || port_s == "" {
    return None
  }
  let port = @string.parse_int(port_s) catch { _ => return None }
  let flags = fields.get("flags").unwrap_or("")
  let link_status = fields.get("master-link-status").unwrap_or("ok")
  let healthy = !flags.contains("s_down") &&
    !flags.contains("o_down") &&
    !flags.contains("disconnected") &&
    link_status == "ok"
  Some((host, port, healthy))
}

///|
fn check_role_resp(resp : @vk_proto.Resp, expected : SentinelRole) -> Bool {
  match resp {
    Array(parts) if !parts.is_empty() => {
      let actual = parts[0].as_text().unwrap_or("")
      match expected {
        Primary => actual == "master"
        Replica => actual == "slave" || actual == "replica"
      }
    }
    _ => false
  }
}

///|
async fn Sentinel::dial_verified(
  self : Sentinel,
  host : String,
  port : Int32,
  expected_role : SentinelRole,
) -> String raise VkError {
  let addr = format_addr(host, port)
  let c = self.pool.acquire(addr, () => {
    let (client, role_reply) = Client::connect_extra(
      self.conf.for_data_node(host, port),
      extra_cmd=Some([Text("ROLE")]),
    )
    match role_reply {
      Some(r) =>
        if r.error_message() is Some(msg) {
          if !msg.to_lower().contains("unknown command") {
            client.close()
            raise Server(msg)
          }
        } else if !check_role_resp(r, expected_role) {
          client.close()
          raise Transport("sentinel node role verification mismatch: " + addr)
        }
      None => {
        client.close()
        raise Protocol(
          "missing ROLE verification reply from sentinel target: " + addr,
        )
      }
    }
    client
  }) catch {
    err => raise as_vk_error(err)
  }
  ignore(c)
  addr
}

///|
/// Ask sentinel `sc` for the current primary and dial + verify it.
/// Returns `None` when the sentinel does not know the primary.
async fn Sentinel::dial_reported_primary(
  self : Sentinel,
  sc : Client,
) -> String? raise VkError {
  let r = sc.pipe.send_single(
    [
      Text("SENTINEL"),
      Text("GET-MASTER-ADDR-BY-NAME"),
      Text(self.conf.master_name),
    ],
    bypass_tx_gate=true,
  )
  guard r is Array([h_r, p_r]) else { return None }
  let host : String = decode_resp(h_r)
  let port_s : String = decode_resp(p_r)
  let port = @string.parse_int(port_s) catch {
    _ => raise Protocol("invalid port from Sentinel")
  }
  Some(self.dial_verified(host, port, Primary))
}

///|
async fn Sentinel::discover_via(
  self : Sentinel,
  sc : Client,
  last_err : Ref[VkError?],
) -> String raise VkError {
  match self.conf.role {
    Primary =>
      match self.dial_reported_primary(sc) {
        Some(addr) => addr
        None =>
          raise Protocol("unexpected SENTINEL GET-MASTER-ADDR-BY-NAME reply")
      }
    Replica => {
      let r = sc.pipe.send_single(
        [Text("SENTINEL"), Text("REPLICAS"), Text(self.conf.master_name)],
        bypass_tx_gate=true,
      )
      guard r is Array(list) else {
        raise Protocol("unexpected SENTINEL REPLICAS reply")
      }
      let healthy_reps : Array[(String, Int32)] = []
      for item in list {
        if parse_replica_info_map(item) is Some((host, port, true)) {
          healthy_reps.push((host, port))
        }
      }
      if !healthy_reps.is_empty() {
        let start = (self.replica_cursor & 0x7fff_ffff) % healthy_reps.length()
        self.replica_cursor += 1
        for r_step in 0..<healthy_reps.length() {
          let (host, port) = healthy_reps[(start + r_step) %
            healthy_reps.length()]
          try {
            return self.dial_verified(host, port, Replica)
          } catch {
            e => last_err.val = Some(as_vk_error(e))
          }
        }
      }
      if self.conf.fallback_to_primary &&
        self.dial_reported_primary(sc) is Some(addr) {
        return addr
      }
      raise Transport(
        "no healthy replica discovered for " + self.conf.master_name,
      )
    }
  }
}

///|
async fn Sentinel::discover_and_connect(
  self : Sentinel,
) -> String raise VkError {
  if self.pool.is_closed() {
    raise Closed
  }
  self.resolve_flight.run(() => {
    if self.active_node is Some(cur) && self.pool.get_if_live(cur) is Some(_) {
      return cur
    }
    self.active_node = None
    let last_err : Ref[VkError?] = { val: None, }
    let s_count = self.conf.sentinels.length()
    for step in 0..<s_count {
      let s_idx = (self.sentinel_cursor + step) % s_count
      let sentinel_peer = self.conf.sentinels[s_idx]
      try {
        let sc = Client::connect(self.conf.for_sentinel(sentinel_peer))
        defer sc.close()
        let addr = self.discover_via(sc, last_err)
        self.active_node = Some(addr)
        self.sentinel_cursor = s_idx
        return addr
      } catch {
        err => last_err.val = Some(as_vk_error(err))
      }
    }
    match last_err.val {
      Some(e) => raise e
      None => raise Transport("no Sentinel endpoints configured")
    }
  }) catch {
    err => raise as_vk_error(err)
  }
}

///|
async fn Sentinel::acquire_active(
  self : Sentinel,
) -> (String, Client) raise VkError {
  if self.pool.is_closed() {
    raise Closed
  }
  for _ in 0..<2 {
    if self.active_node is Some(addr) {
      if self.pool.get_if_live(addr) is Some(c) {
        return (addr, c)
      }
      self.invalidate_active(addr)
    }
    let addr = self.discover_and_connect()
    if self.pool.get_if_live(addr) is Some(c) {
      return (addr, c)
    }
    self.invalidate_active(addr)
  }
  raise Transport("failed to acquire live Sentinel target connection")
}

///|
fn Sentinel::invalidate_active(self : Sentinel, addr : String) -> Unit {
  if self.active_node is Some(cur) && cur == addr {
    self.active_node = None
  }
  self.pool.invalidate(addr)
}

///|
/// Connect to Valkey through Sentinel discovery and verify the active node's `ROLE`.
pub async fn Sentinel::connect(conf : SentinelConfig) -> Sentinel raise VkError {
  if conf.sentinels.is_empty() {
    raise Protocol("SentinelConfig requires at least one sentinel")
  }
  let pool : @conn.Pool[Client] = Pool(
    is_closed=(c : Client) => c.is_closed(),
    close_conn=(c : Client) => c.close(),
    closed_error=() => Closed,
  )
  let client : Sentinel = {
    conf,
    pool,
    resolve_flight: Flight(),
    active_node: None,
    sentinel_cursor: 0,
    replica_cursor: 0,
    close_cond: Cond(),
  }
  errdefer client.close()
  let _ = client.discover_and_connect()
  client
}

///|
/// Connect a temporary `Sentinel`, run `f`, and ensure `close()` runs.
pub async fn[T] with_sentinel(
  conf : SentinelConfig,
  f : async (Sentinel) -> T,
) -> T {
  let client = Sentinel::connect(conf)
  defer client.close()
  f(client)
}

///|
/// Force Sentinel topology rediscovery and switch to the new endpoint.
pub async fn Sentinel::refresh(self : Sentinel) -> Unit raise VkError {
  if self.active_node is Some(old) {
    self.invalidate_active(old)
  }
  let _ = self.discover_and_connect()
}

///|
/// Return the address of the currently active discovered Valkey node, if connected.
pub fn Sentinel::active_addr(self : Sentinel) -> String? {
  self.active_node
}

///|
/// Return whether this `Sentinel` client has been closed.
pub fn Sentinel::is_closed(self : Sentinel) -> Bool {
  self.pool.is_closed()
}

///|
/// Close the `Sentinel` client and all pooled connections.
pub fn Sentinel::close(self : Sentinel) -> Unit {
  self.active_node = None
  self.pool.close_all()
  self.close_cond.broadcast()
}

///|
fn is_readonly_server_err(err : VkError) -> Bool {
  match err {
    Server(msg) => msg.contains("READONLY")
    _ => false
  }
}

///|
/// Drop the cached target after a transport loss or a `READONLY` reply
/// (the node was demoted). Returns whether it was dropped.
fn Sentinel::invalidate_if_stale(
  self : Sentinel,
  addr : String,
  err : VkError,
) -> Bool {
  if err.is_transport() || is_readonly_server_err(err) {
    self.invalidate_active(addr)
    true
  } else {
    false
  }
}

///|
/// Run `f` on the active target; on transport loss or `READONLY`,
/// invalidate it and retry once on a fresh target when `retry`.
async fn[T] Sentinel::run_on_active(
  self : Sentinel,
  retry~ : Bool,
  f : async (Client) -> T,
) -> T raise VkError {
  let mut attempt = 0
  for ;; {
    let (addr, c) = self.acquire_active()
    let vk_err = try {
      return f(c)
    } catch {
      err => as_vk_error(err)
    }
    if self.invalidate_if_stale(addr, vk_err) && retry && attempt == 0 {
      attempt += 1
      continue
    }
    raise vk_err
  }
}

///|
/// Execute `f` inside an exclusive `MULTI ... EXEC` transaction on the active target node.
pub async fn Sentinel::with_tx(
  self : Sentinel,
  f : async (Tx) -> Unit,
) -> Array[@vk_proto.Resp]? {
  let (addr, c) = self.acquire_active()
  c.with_tx(f) catch {
    err =>
      match known_vk_error(err) {
        Some(vk_err) => {
          ignore(self.invalidate_if_stale(addr, vk_err))
          raise vk_err
        }
        None => raise err
      }
  }
}

///|
/// Execute an atomic `MULTI ... EXEC` batch in 1 RTT on the active target node.
pub async fn Sentinel::tx_batch(
  self : Sentinel,
  commands : Array[Array[&@vk_proto.ToArg]],
) -> Array[@vk_proto.Resp]? raise VkError {
  if commands.is_empty() {
    return Some([])
  }
  let raw = commands.map(to_raw_args)
  if @vk_proto.is_pipeline_control_cmd(raw) {
    raise Protocol(
      "session/transaction control commands are disallowed inside tx_batch",
    )
  }
  self.run_on_active(retry=false, c => c.tx_batch_raw(raw))
}

///|
pub impl Executor for Sentinel with fn cmd(self, args) {
  let raw = to_raw_args(args)
  if @vk_proto.is_control_cmd(raw) {
    raise Protocol(
      "use with_tx(), tx_batch(), or dedicated Client for transaction/session control commands",
    )
  }
  self.run_on_active(retry=@vk_proto.is_readonly(raw), c => {
    c.pipe.send_single(raw, bypass_tx_gate=false)
  })
}

///|
pub impl Executor for Sentinel with fn pipeline(self, commands) {
  if commands.is_empty() {
    return []
  }
  let raw = commands.map(to_raw_args)
  if @vk_proto.is_pipeline_control_cmd(raw) {
    raise Protocol(
      "use with_tx(), tx_batch(), or dedicated Client for transaction/session control commands",
    )
  }
  let retry = @vk_proto.is_pipeline_readonly(raw)
  let mut attempt = 0
  for ;; {
    let (addr, c) = self.acquire_active()
    try {
      let replies = c.pipe.send_batch(raw, bypass_tx_gate=false)
      let mut saw_readonly = false
      for r in replies {
        if r.error_message() is Some(msg) && msg.contains("READONLY") {
          saw_readonly = true
          break
        }
      }
      if saw_readonly {
        self.invalidate_active(addr)
        if retry && attempt == 0 {
          attempt += 1
          continue
        }
      }
      return replies
    } catch {
      err => {
        let vk_err = as_vk_error(err)
        if self.invalidate_if_stale(addr, vk_err) && retry && attempt == 0 {
          attempt += 1
          continue
        }
        raise vk_err
      }
    }
  }
}

///|
/// Subscribe to Sentinel `+switch-master` notifications to proactively clear
/// cached addresses upon failover. Runs until `close()`.
pub async fn Sentinel::watch_failover(
  self : Sentinel,
  on_switch~ : ((String, String) -> Unit)? = None,
) -> Unit noraise {
  let mut delay_ms = 200
  while !self.is_closed() {
    let mut long_lived = false
    for s_peer in self.conf.sentinels {
      if self.is_closed() {
        return
      }
      let started_at = @time.recent_ms()
      try {
        let sub = PubSub::connect(
          self.conf.for_sentinel(s_peer),
          auto_reconnect=false,
        )
        defer sub.close()
        sub.subscribe(["+switch-master"])
        while !self.is_closed() {
          let msg = @exec.race([
            () => sub.next_message(),
            () => {
              while !self.is_closed() {
                self.close_cond.wait()
              }
              raise Closed
            },
          ])
          if @time.recent_ms() - started_at >= 1000L {
            long_lived = true
            delay_ms = 200
          }
          let payload = msg.payload_text()
          let parts = payload
            .split(" ")
            .filter(p => p != "")
            .map(p => p.to_owned())
            .collect()
          if parts.length() >= 5 && parts[0] == self.conf.master_name {
            let old_port = @string.parse_int(parts[2]) catch { _ => 6379 }
            let new_port = @string.parse_int(parts[4]) catch { _ => 6379 }
            let old_addr = format_addr(parts[1], old_port)
            let new_addr = format_addr(parts[3], new_port)
            self.invalidate_active(old_addr)
            if self.conf.role is Replica {
              self.invalidate_active(new_addr)
            }
            if on_switch is Some(cb) {
              cb(old_addr, new_addr)
            }
          }
        }
      } catch {
        err => if self.is_closed() { return } else { ignore(err) }
      }
      if @time.recent_ms() - started_at >= 1000L {
        long_lived = true
        delay_ms = 200
      }
    }
    if !long_lived && !self.is_closed() {
      ignore(
        @exec.with_timeout_opt(delay_ms, () => self.close_cond.wait()) catch {
          _ => None
        },
      )
      if delay_ms < 2000 {
        delay_ms = if delay_ms * 2 > 2000 { 2000 } else { delay_ms * 2 }
      }
    }
  }
}

///|
pub extend Sentinel with Executor::{cmd, pipeline}
