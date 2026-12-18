///|
test "peer validation rejects duplicates" {
  let mut failed = false
  try {
    let _ = PeerSet([Peer("127.0.0.1", 5432), Peer("127.0.0.1", 5432)])
  } catch {
    InvalidPeerConfig(_) => failed = true
    err => raise err
  }
  assert_true(failed)
}
