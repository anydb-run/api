///|
/// Errors raised by peer parsing, selection, and connection management.
#derive(Eq, Debug)
pub(all) suberror PeerError {
  InvalidPeerConfig(String)
  NoAvailablePeer(String)
  PeerClosed
}

///|
/// Format the error as a human-readable message.
pub fn PeerError::message(self : PeerError) -> String {
  match self {
    InvalidPeerConfig(msg) | NoAvailablePeer(msg) => msg
    PeerClosed => "peer manager closed"
  }
}
