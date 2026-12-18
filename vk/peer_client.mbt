///|
/// High-availability symmetric-peer Valkey client with automatic failover retry
/// on read-only commands and all-readonly pipelines.

///|
/// High-availability client managing symmetric Valkey peers with read-only failover retry.
pub struct PeerClient {
  priv mgr : @peer.PeerManager[Client]
}

///|
/// Connect to the configured Valkey peers and return a `PeerClient`.
pub async fn PeerClient::connect(conf : PeerConfig) -> PeerClient raise VkError {
  let peer_conf = @peer.PeerConfig(
    conf.peers,
    balance=conf.balance,
    base_cooldown_ms=conf.base_cooldown_ms,
    max_cooldown_ms=conf.max_cooldown_ms,
    connect_timeout_ms=conf.node.connect_timeout_ms,
    hedge_ms=conf.hedge_ms,
  )
  let mgr = @peer.PeerManager::connect(
    peer_conf,
    is_closed=(c : Client) => c.is_closed(),
    close_conn=(c : Client) => c.close(),
    p => Client::connect(conf.for_peer(p)),
  ) catch {
    err => raise as_vk_error(err)
  }
  { mgr, }
}

///|
/// Connect a temporary `PeerClient`, execute `f`, and ensure `close()` runs.
pub async fn[T] with_peer(conf : PeerConfig, f : async (PeerClient) -> T) -> T {
  let client = PeerClient::connect(conf)
  defer client.close()
  f(client)
}

///|
/// Run a callback with a Valkey or Redis URL, including multi-host URLs.
/// The peer client is closed on both success and failure.
pub async fn[T] with_url(url : StringView, f : async (PeerClient) -> T) -> T {
  with_peer(PeerConfig::from_url(url), f)
}

///|
/// Return the currently active peer, if one is connected.
pub fn PeerClient::active_peer(self : PeerClient) -> @peer.Peer? {
  self.mgr.active_peer()
}

///|
/// Return whether this `PeerClient` has been permanently closed.
pub fn PeerClient::is_closed(self : PeerClient) -> Bool {
  self.mgr.is_closed()
}

///|
/// Force reconnection to a healthy peer.
pub async fn PeerClient::reconnect(self : PeerClient) -> Unit raise VkError {
  self.mgr.reconnect() catch {
    err => raise as_vk_error(err)
  }
}

///|
/// Close the peer manager and any underlying peer connection.
pub fn PeerClient::close(self : PeerClient) -> Unit {
  self.mgr.close()
}

///|
/// Execute `f` inside an exclusive `MULTI ... EXEC` transaction on the active peer.
pub async fn PeerClient::with_tx(
  self : PeerClient,
  f : async (Tx) -> Unit,
) -> Array[@vk_proto.Resp]? {
  self.mgr.run_with_retry(retry=false, is_transport_error, c => c.with_tx(f)) catch {
    @peer.PeerClosed
    | @peer.NoAvailablePeer(_)
    | @peer.InvalidPeerConfig(_) as e => raise as_vk_error(e)
    err => raise err
  }
}

///|
/// Execute an atomic `MULTI ... EXEC` batch in 1 RTT on the active peer.
pub async fn PeerClient::tx_batch(
  self : PeerClient,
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
  self.mgr.run_with_retry(retry=false, is_transport_error, c => {
    c.tx_batch_raw(raw)
  }) catch {
    err => raise as_vk_error(err)
  }
}

///|
pub impl Executor for PeerClient with fn cmd(self, args) {
  let raw = to_raw_args(args)
  if @vk_proto.is_control_cmd(raw) {
    raise Protocol(
      "use with_tx(), tx_batch(), or dedicated Client for transaction/session control commands",
    )
  }
  let retry = @vk_proto.is_readonly(raw)
  self.mgr.run_with_retry(retry~, is_transport_error, c => {
    c.pipe.send_single(raw, bypass_tx_gate=false)
  }) catch {
    err => raise as_vk_error(err)
  }
}

///|
pub impl Executor for PeerClient with fn pipeline(self, commands) {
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
  self.mgr.run_with_retry(retry~, is_transport_error, c => {
    c.pipe.send_batch(raw, bypass_tx_gate=false)
  }) catch {
    err => raise as_vk_error(err)
  }
}

///|
pub extend PeerClient with Executor::{cmd, pipeline}
