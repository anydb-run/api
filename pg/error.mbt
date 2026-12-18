///|
/// Errors raised by PostgreSQL client, pool, and peer operations.
#derive(Eq, Debug)
pub(all) suberror PgError {
  Transport(String)
  Protocol(String)
  Auth(String)
  Server(@pg_proto.ServerError)
  Decode(String)
  Timeout
  Closed
}

///|
/// Return the human-readable error message.
pub fn PgError::message(self : PgError) -> String {
  match self {
    Transport(msg) | Protocol(msg) | Auth(msg) | Decode(msg) => msg
    Server(err) => err.message
    Timeout => "PostgreSQL operation timed out"
    Closed => "PostgreSQL connection closed"
  }
}

///|
/// Return true only for connection/transport loss errors where failover to
/// another healthy peer is appropriate.
pub fn PgError::is_transport(self : PgError) -> Bool {
  match self {
    Transport(_) | Closed => true
    Protocol(_) | Auth(_) | Server(_) | Decode(_) | Timeout => false
  }
}

///|
fn is_pg_failover_err(err : Error) -> Bool {
  match err {
    Transport(_) | Closed => true
    Server(e) => e.code == "57P01" || e.code == "57P02" || e.code == "57P03"
    _ => false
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
fn as_pg_error(err : Error) -> PgError {
  match err {
    Transport(m) => Transport(m)
    Protocol(m) => Protocol(m)
    Auth(m) => Auth(m)
    Server(e) => Server(e)
    Decode(m) => Decode(m)
    Timeout => Timeout
    Closed => Closed
    @pg_proto.ProtoError(m) => Protocol(m)
    @peer.PeerClosed => Closed
    @peer.NoAvailablePeer(m) => Transport(m)
    @peer.InvalidPeerConfig(m) => Protocol(m)
    other =>
      match @conn.classify_error(other) {
        Closed => Closed
        Timeout => Timeout
        Transport(m) => Transport(m)
        Other => Transport(other.to_string())
      }
  }
}
