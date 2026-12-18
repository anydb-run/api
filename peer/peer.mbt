///|
/// Peer selection strategy within a priority tier.
#derive(Eq, Debug)
pub(all) enum Balance {
  Order
  Random
  RoundRobin
}

///|
/// Peer endpoint descriptor with host, port, weight, and priority tier.
#derive(Eq, Debug)
pub(all) struct Peer {
  host : String
  port : Int32
  weight : Int32
  priority : Int32
}

///|
/// Create a `Peer` descriptor.
pub fn Peer::Peer(
  host : String,
  port : Int32,
  weight~ : Int32 = 1,
  priority~ : Int32 = 0,
) -> Peer {
  { host, port, weight, priority, }
}

///|
/// Parse `"host"`, `"host:port"`, or `"[ipv6]:port"` into a `Peer`.
pub fn Peer::parse(
  raw : StringView,
  default_port~ : Int32,
  weight~ : Int32 = 1,
  priority~ : Int32 = 0,
) -> Peer raise PeerError {
  let hp = @uri.HostPort::parse(raw, default_port~) catch {
    err => raise InvalidPeerConfig(err.message())
  }
  let port = match hp.port {
    Some(p) => p
    None => default_port
  }
  { host: hp.host, port, weight, priority, }
}

///|
/// Parse multiple `"host"`, `"host:port"`, or `"[ipv6]:port"` strings into `Peer`s.
pub fn Peer::parse_many(
  raws : ArrayView[String],
  default_port~ : Int32,
  weight~ : Int32 = 1,
  priority~ : Int32 = 0,
) -> Array[Peer] raise PeerError {
  let out : Array[Peer] = Array(capacity=raws.length())
  for raw in raws {
    out.push(Peer::parse(raw, default_port~, weight~, priority~))
  }
  out
}

///|
/// Configuration for `PeerManager` failover, load balancing, and hedged dialing.
#derive(Eq, Debug)
pub(all) struct PeerConfig {
  peers : Array[Peer]
  balance : Balance
  base_cooldown_ms : Int32
  max_cooldown_ms : Int32
  connect_timeout_ms : Int32
  hedge_ms : Int32
}

///|
/// Create a `PeerConfig` from a list of peers and optional tuning parameters.
pub fn PeerConfig::PeerConfig(
  peers : Array[Peer],
  balance~ : Balance = Order,
  base_cooldown_ms~ : Int32 = 1000,
  max_cooldown_ms~ : Int32 = 30000,
  connect_timeout_ms~ : Int32 = 5000,
  hedge_ms~ : Int32 = 0,
) -> PeerConfig {
  {
    peers,
    balance,
    base_cooldown_ms,
    max_cooldown_ms,
    connect_timeout_ms,
    hedge_ms,
  }
}
