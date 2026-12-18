///|
pub type Handle

///|
#owned(cache)
#borrow(host, alpn)
extern "c" fn bind_raw(
  cache : @tls13.ServerContext,
  host : Bytes,
  port : Int32,
  alpn : Bytes,
  max_connections : Int32,
  worker_index : Int32,
  workers : Int32,
) -> Handle = "hio_quic_bind"

///|
/// One shared port on Linux, consecutive dedicated ports elsewhere.
/// Returns -1 when the worker index, count or port range is invalid.
pub extern "c" fn worker_port(
  base : Int32,
  index : Int32,
  workers : Int32,
) -> Int32 = "hio_quic_worker_port"

///|
/// The assigned UDP port, including when binding port zero.
#borrow(h)
pub extern "c" fn Handle::local_port(h : Handle) -> Int32 = "hio_quic_port"

///|
/// POSIX descriptor for readability events. Windows returns -2 for timer polling.
#borrow(h)
pub extern "c" fn Handle::fd(h : Handle) -> Int32 = "hio_quic_fd"

///|
#borrow(h)
pub extern "c" fn Handle::close(h : Handle) -> Unit = "hio_quic_close"

///|
/// Process a bounded batch. Wait for readability or the returned delay
/// in milliseconds, whichever comes first. Negative means closed.
#borrow(h)
pub extern "c" fn Handle::tick(h : Handle) -> Int32 = "hio_quic_tick"

///|
/// Worker-local handle identifier shared by a connection and its streams.
/// Stable across network CID rotation. Zero for listeners and released handles.
#borrow(h)
pub extern "c" fn Handle::connection_id(h : Handle) -> UInt64 = "hio_quic_connection_id"

///|
/// Pop the next accepted connection with progress or closure after tick().
/// Zero means empty. Changes coalesce until consumed. A newly accepted
/// connection must check its initial state before waiting for more events.
#borrow(h)
pub extern "c" fn Handle::next_ready(h : Handle) -> UInt64 = "hio_quic_next_ready"

///|
#borrow(h)
pub extern "c" fn Handle::pending(h : Handle) -> Int32 = "hio_quic_pending"

///|
#borrow(h)
extern "c" fn Handle::child(h : Handle, kind : Int32) -> Handle = "hio_quic_child"

///|
#borrow(h)
extern "c" fn Handle::kind(h : Handle) -> Int32 = "hio_quic_kind"

///|
#borrow(h)
pub extern "c" fn Handle::peer(h : Handle) -> Bytes = "hio_quic_peer"

///|
/// Returns 1 when the peer Finished has been verified, 0 if still pending,
/// or -1 when closed.
#borrow(h)
pub extern "c" fn Handle::handshake(h : Handle) -> Int32 = "hio_quic_handshake"

///|
#borrow(h)
extern "c" fn take_sni_raw(h : Handle) -> Bytes = "hio_quic_take_sni"

///|
/// Claim the pending DNS name once. Drive the listener during resolution,
/// then call resume_handshake or close this connection on failure.
pub fn Handle::take_sni(self : Handle) -> String? {
  let name = take_sni_raw(self)
  if name.is_empty() {
    None
  } else {
    Some(@utf8.decode_lossy(name))
  }
}

///|
/// Sign the retained ClientHello synchronously using a loaded context.
/// Returns false if closed, expired, already resumed, or credentials are invalid.
#borrow(h, context)
pub extern "c" fn Handle::resume_handshake(
  h : Handle,
  context : @tls13.ServerContext,
) -> Bool = "hio_quic_resume"

///|
#borrow(h, dst)
extern "c" fn read_raw(
  h : Handle,
  dst : FixedArray[Byte],
  cap : Int32,
) -> Int32 = "hio_quic_read"

///|
#borrow(h, src)
extern "c" fn write_raw(
  h : Handle,
  src : Bytes,
  off : Int32,
  len : Int32,
) -> Int32 = "hio_quic_write"

///|
/// Nonblocking UDP endpoint. Own all handles on one event loop.
/// Pass port zero for an ephemeral port. The per-listener cap is 1024.
/// A smaller max_connections is enforced before allocating handshake state.
pub fn bind(
  host : String,
  port : Int32,
  cert : String,
  key : String,
  alpn~ : String,
  max_connections~ : Int32 = 1024,
  worker_index~ : Int32 = 0,
  workers~ : Int32 = 1,
  context~ : @tls13.ServerContext = @tls13.ServerContext::new(),
) -> Handle? {
  guard context.load_files(cert, key) else { return None }
  bind_with_context(
    host,
    port,
    context,
    alpn~,
    max_connections~,
    worker_index~,
    workers~,
  )
}

///|
/// The listener shares its worker's loaded TLS context with other endpoints.
/// Reloads apply to subsequent ClientHello messages without rebinding the socket.
pub fn bind_with_context(
  host : String,
  port : Int32,
  context : @tls13.ServerContext,
  alpn~ : String,
  max_connections~ : Int32 = 1024,
  worker_index~ : Int32 = 0,
  workers~ : Int32 = 1,
) -> Handle? {
  guard worker_index >= 0 &&
    worker_index < workers &&
    (workers == 1 || port > 0) &&
    alpn != "" &&
    !alpn.contains("\u0000") &&
    port >= 0 &&
    port <= 65535 &&
    !host.contains("\u0000") else {
    return None
  }
  let h = bind_raw(
    context,
    @utf8.encode(host + "\u0000"),
    port,
    @utf8.encode(alpn + "\u0000"),
    max_connections,
    worker_index,
    workers,
  )
  if h.kind() < 0 {
    None
  } else {
    Some(h)
  }
}

///|
/// Return bytes copied, 0 if pending, -2 on FIN and -1 on failure.
pub fn Handle::read(self : Handle, out : FixedArray[Byte]) -> Int32 {
  read_raw(self, out, out.length())
}

///|
/// Queue up to the available flow credit. An empty view sends FIN.
/// Return 0 for backpressure, -1 for failure, or a positive count.
pub fn Handle::write(self : Handle, data : BytesView) -> Int32 {
  write_raw(self, data.data(), data.start_offset(), data.length())
}

///|
/// Accept a connection, then drive handshake() with listener.tick().
pub fn Handle::accept(self : Handle) -> Handle? {
  let c = self.child(0)
  if c.kind() == 0 {
    Some(c)
  } else {
    None
  }
}

///|
/// Open the server's unidirectional stream. Each connection supports one.
pub fn Handle::open_uni(self : Handle) -> Handle? {
  let s = self.child(1)
  if s.kind() == 2 {
    Some(s)
  } else {
    None
  }
}

///|
/// Accept a peer-initiated readable stream.
pub fn Handle::accept_stream(self : Handle) -> Handle? {
  let s = self.child(2)
  if s.kind() > 0 {
    Some(s)
  } else {
    None
  }
}

///|
/// True for peer unidirectional streams. Bidirectional streams allow replies.
pub fn Handle::is_peer_uni(self : Handle) -> Bool {
  self.kind() == 1
}

///|
/// Confirmed UDP payload size in bytes (including the QUIC header and tag).
/// Returns -1 on a listener or closed handle.
#borrow(h)
pub extern "c" fn Handle::path_mtu(h : Handle) -> Int32 = "hio_quic_mtu"

///|
/// Switch the next packet to a new key phase after peer confirmation.
/// Returns false while the previous change is still awaiting an ACK.
#borrow(h)
pub extern "c" fn Handle::update_keys(h : Handle) -> Bool = "hio_quic_update"
