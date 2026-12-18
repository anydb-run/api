///|
/// Native cryptographic instructions selected at runtime.
pub fn acceleration() -> String {
  @primitives.acceleration()
}

///|
/// Credential cache owned by a single event loop. Established sessions keep
/// their traffic keys across certificate rotation.
pub type ServerContext

///|
pub extern "c" fn ServerContext::new() -> ServerContext = "tls13_cache"

///|
/// A dynamic listener has no default identity. On a complete ClientHello,
/// handshake() returns NeedCertificate with the normalized DNS name.
pub extern "c" fn ServerContext::sni() -> ServerContext = "tls13_sni_cache"

///|
#borrow(self)
pub extern "c" fn ServerContext::is_dynamic(self : ServerContext) -> Bool = "hio_is_dynamic"

///|
#borrow(host)
extern "c" fn normalize_raw(host : Bytes, len : Int32) -> Bytes = "tls13_normalize_sni"

///|
/// Normalize an ASCII DNS name using the same rules as the TLS server.
pub fn normalize_sni(host : String) -> String? {
  guard host.length() <= 253 else { return None }
  let input = @utf8.encode(host)
  let name = normalize_raw(input, input.length())
  if name.is_empty() {
    None
  } else {
    Some(@utf8.decode_lossy(name))
  }
}

///|
/// A TLS 1.3 record engine with no socket or event-loop dependency.
pub type Session

///|
#owned(cache)
extern "c" fn new_server(cache : ServerContext, h2 : Bool) -> Session = "tls13_new_server"

///|
#borrow(host, sni, ca)
extern "c" fn new_client(
  host : Bytes,
  sni : Bytes,
  ca : @x509.TrustStore,
  verify : Bool,
) -> Session = "tls13_new_client"

///|
fn cstr(s : String) -> Bytes {
  @utf8.encode(s + "\u0000")
}

///|
pub fn ServerContext::accept(
  self : ServerContext,
  cert : String,
  key : String,
  offer_h2~ : Bool = false,
) -> Session? {
  guard self.load_files(cert, key) else { return None }
  self.accept_loaded(offer_h2~)
}

///|
/// Use the shared credentials at ClientHello without touching the filesystem.
pub fn ServerContext::accept_loaded(
  self : ServerContext,
  offer_h2~ : Bool = false,
) -> Session? {
  let s = new_server(self, offer_h2)
  if s.valid() {
    Some(s)
  } else {
    None
  }
}

///|
/// Verify the hostname and certificate chain. A nonempty PEM trust bundle
/// replaces the platform defaults.
pub fn Session::client(
  host : String,
  sni~ : String = host,
  ca_pem~ : String = "",
  trust~ : @x509.TrustStore? = None,
  verify~ : Bool = true,
) -> Session? {
  guard !host.contains("\u0000") &&
    !sni.contains("\u0000") &&
    !ca_pem.contains("\u0000") else {
    return None
  }
  let store = if !verify {
    @x509.empty
  } else {
    match trust {
      Some(t) => {
        guard ca_pem == "" else { return None }
        t
      }
      None => {
        let selection = if ca_pem != "" {
          @x509.TrustStore::from_pem_file(ca_pem)
        } else {
          @x509.TrustStore::system()
        }
        guard selection is Some(t) else { return None }
        t
      }
    }
  }
  let s = new_client(cstr(host), cstr(sni), store, verify)
  if s.valid() {
    Some(s)
  } else {
    None
  }
}

///|
#borrow(s)
extern "c" fn Session::valid(s : Session) -> Bool = "tls13_ok"

///|
#borrow(s)
pub extern "c" fn Session::is_h2(s : Session) -> Bool = "tls13_h2"

///|
#borrow(s, input)
extern "c" fn feed_raw(
  s : Session,
  input : Bytes,
  off : Int32,
  n : Int32,
) -> Bool = "tls13_feed"

///|
pub fn Session::feed(self : Session, wire : BytesView) -> Bool {
  feed_raw(self, wire.data(), wire.start_offset(), wire.length())
}

///|
#borrow(s)
pub extern "c" fn Session::take_output(s : Session) -> Bytes = "tls13_take"

///|
pub(all) enum Progress {
  NeedInput
  NeedOutput
  NeedCertificate(String)
  Connected
  Failed
}

///|
#borrow(s)
extern "c" fn step_raw(s : Session) -> Int32 = "tls13_step"

///|
#borrow(s)
extern "c" fn requested_name(s : Session) -> Bytes = "tls13_requested_name"

///|
/// Resume a pending ClientHello once using the selected loaded credentials.
#borrow(self, ctx)
pub extern "c" fn Session::select_certificate(
  self : Session,
  ctx : ServerContext,
) -> Bool = "tls13_select_certificate"

///|
pub fn Session::handshake(self : Session) -> Progress {
  match step_raw(self) {
    0 => Connected
    1 => NeedInput
    2 => NeedOutput
    3 => NeedCertificate(@utf8.decode_lossy(requested_name(self)))
    _ => Failed
  }
}

///|
#borrow(s, out)
extern "c" fn read_raw(
  s : Session,
  out : FixedArray[Byte],
  cap : Int32,
) -> Int32 = "tls13_read"

///|
/// Positive byte count, 0 on close, -1 for more input, -2 to reply with update_keys(), -3 on failure.
/// The caller must provide room for a complete 16384-byte record.
pub fn Session::read_into(self : Session, out : FixedArray[Byte]) -> Int32 {
  read_raw(self, out, out.length())
}

///|
#borrow(s, bytes)
extern "c" fn write_raw(
  s : Session,
  bytes : Bytes,
  off : Int32,
  n : Int32,
) -> Int32 = "tls13_write"

///|
/// Return the number of bytes accepted. Drain take_output before writing more.
pub fn Session::write(self : Session, b : BytesView) -> Int32 {
  write_raw(self, b.data(), b.start_offset(), b.length())
}

///|
#borrow(s, head, body, tail)
extern "c" fn writev_raw(
  s : Session,
  head : Bytes,
  ho : Int32,
  hn : Int32,
  body : Bytes,
  bo : Int32,
  bn : Int32,
  tail : Bytes,
  to : Int32,
  tn : Int32,
) -> Int32 = "tls13_writev"

///|
/// Seal up to 64 KiB from the concatenated views without joining them.
/// Drain take_output before submitting the remaining suffix.
pub fn Session::writev(
  self : Session,
  head : BytesView,
  body : BytesView,
  tail : BytesView,
) -> Int32 {
  writev_raw(
    self,
    head.data(),
    head.start_offset(),
    head.length(),
    body.data(),
    body.start_offset(),
    body.length(),
    tail.data(),
    tail.start_offset(),
    tail.length(),
  )
}

///|
/// Install application keys only after the last handshake flight is flushed.
/// Bit 0 indicates TX, bit 1 RX. The caller retains ownership of the fd.
#borrow(s)
pub extern "c" fn Session::offload(s : Session, fd : Int32) -> Int32 = "tls13_offload"

///|
#borrow(s)
pub extern "c" fn Session::close(s : Session) -> Unit = "tls13_close"

///|
#borrow(cert, key, name)
extern "c" fn test_cert(cert : Bytes, key : Bytes, name : Bytes) -> Bool = "tls13_cert"

///|
pub fn generate_test_cert(cert : String, key : String, name : String) -> Bool {
  !cert.contains("\u0000") &&
  !key.contains("\u0000") &&
  !name.contains("\u0000") &&
  name.length() <= 253 &&
  name != "" &&
  test_cert(cstr(cert), cstr(key), cstr(name))
}

///|
/// Read at most the outstanding bytes of one handshake record on Linux.
/// Returns 1 for progress, 0 for would-block, -1 for failure, -2 elsewhere.
#borrow(s)
pub extern "c" fn Session::recv_handshake(s : Session, fd : Int32) -> Int32 = "tls13_recv_handshake"

///|
/// Link and select the native backend once before creating sessions.
fn init {
  ignore(@primitives.acceleration())
  // Ensure single-pass linkers include the chain verifier even in server-only binaries.
  ignore(@x509.max_chain_length)
}

///|
/// True only after a successful X25519MLKEM768 handshake.
#borrow(s)
pub extern "c" fn Session::is_hybrid(s : Session) -> Bool = "tls13_hybrid"

///|
/// True for a peer-requested reply or when approaching the TX record limit.
#borrow(s)
pub extern "c" fn Session::needs_update(s : Session) -> Bool = "tls13_needs_update"

///|
#borrow(s)
extern "c" fn update_raw(s : Session, request : Bool) -> Int32 = "tls13_update"

///|
/// Rotate the write secret. Flush take_output() before the next software
/// write. Returns 1 on success, 0 when kTLS needs writability, -1 on error.
pub fn Session::update_keys(
  self : Session,
  request_peer~ : Bool = false,
) -> Int32 {
  update_raw(self, request_peer)
}

///|
/// KernelUnknown means kTLS is active but the kernel did not supply
/// per-socket diagnostics. Device denotes NIC record offload.
#derive(Eq, Debug)
pub(all) enum RecordPath {
  UserSpace
  KernelSoftware
  Device
  KernelUnknown
}

///|
#derive(Eq, Debug)
pub(all) struct RecordPaths {
  tx : RecordPath
  rx : RecordPath
}

///|
#borrow(s)
extern "c" fn record_paths_raw(s : Session) -> Int32 = "tls13_record_paths"

///|
fn record_path(code : Int32) -> RecordPath {
  match code {
    0 => UserSpace
    1 => KernelSoftware
    2 => Device
    _ => KernelUnknown
  }
}

///|
/// Snapshot the active session. On Linux this queries this socket's
/// kTLS configuration on demand. Avoid calling it for every record.
pub fn Session::record_paths(self : Session) -> RecordPaths? {
  let bits = record_paths_raw(self)
  if bits < 0 {
    None
  } else {
    Some({ tx: record_path(bits.land(3)), rx: record_path(bits >> 2), })
  }
}
