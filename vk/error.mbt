///|
/// Error raised by Valkey client, cluster, sentinel, and Pub/Sub operations.
#derive(Eq, Debug)
pub(all) suberror VkError {
  Transport(String)
  Protocol(String)
  Server(String)
  Decode(String)
  Timeout
  Closed
}

///|
/// Return a human-readable description of this `VkError`.
pub fn VkError::message(self : VkError) -> String {
  match self {
    Transport(msg) | Protocol(msg) | Server(msg) | Decode(msg) => msg
    Timeout => "Valkey operation timed out"
    Closed => "Valkey connection closed"
  }
}

///|
/// Return true only for connection/transport loss errors where failover to
/// another healthy peer is appropriate.
pub fn VkError::is_transport(self : VkError) -> Bool {
  match self {
    Transport(_) | Closed => true
    Protocol(_) | Server(_) | Decode(_) | Timeout => false
  }
}

///|
/// Map `err` to a `VkError` when it is a known client/runtime error;
/// `None` for foreign (e.g. user-raised) errors.
fn known_vk_error(err : Error) -> VkError? {
  match err {
    Transport(m) => Some(Transport(m))
    Protocol(m) => Some(Protocol(m))
    Server(m) => Some(Server(m))
    Decode(m) => Some(Decode(m))
    Timeout => Some(Timeout)
    Closed => Some(Closed)
    @vk_proto.RespError(m) => Some(Decode(m))
    @peer.PeerClosed => Some(Closed)
    @peer.NoAvailablePeer(m) | @peer.InvalidPeerConfig(m) => Some(Transport(m))
    _ =>
      match @conn.classify_error(err) {
        Closed => Some(Closed)
        Timeout => Some(Timeout)
        Transport(m) => Some(Transport(m))
        Other => None
      }
  }
}

///|
async fn[X] with_optional_timeout(ms : Int32, f : async () -> X) -> X {
  if ms > 0 {
    @exec.with_timeout(ms, f)
  } else {
    f()
  }
}

///|
fn as_vk_error(err : Error) -> VkError {
  match known_vk_error(err) {
    Some(e) => e
    None => Transport(err.to_string())
  }
}

///|
/// `run_with_retry` predicate: true only for known transport/connection loss.
fn is_transport_error(err : Error) -> Bool {
  known_vk_error(err) is Some(e) && e.is_transport()
}
