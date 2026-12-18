///|
pub using @tls13 {type ServerContext, type RecordPath, type RecordPaths}

///|
/// Query live record protection on demand, outside the request hot path.
pub fn TlsClient::record_paths(self : TlsClient) -> RecordPaths? {
  self.handle.record_paths()
}

///|
pub fn ktls_probe() -> Bool {
  @sys.ktls_probe()
}

///|
pub fn generate_test_cert_pem(
  cert_path : String,
  key_path : String,
  common_name~ : String = "localhost",
) -> Bool {
  @tls13.generate_test_cert(cert_path, key_path, common_name)
}

///|
pub struct TlsClient {
  priv handle : @tls13.Session
  priv raw : &@trait.Transport
  priv raw_fd : Int32
  priv status : @trait.KtlsStatus
  priv bits : Int32
  priv mut tx_units : Int32
  priv mut closed : Bool
  priv mut eof : Bool
  priv write_mu : @exec.Mutex
}

///|
pub fn TlsClient::is_h2(self : TlsClient) -> Bool {
  self.handle.is_h2()
}

///|
pub fn TlsClient::is_hybrid(self : TlsClient) -> Bool {
  self.handle.is_hybrid()
}

///|
pub fn TlsClient::ktls_status(self : TlsClient) -> @trait.KtlsStatus {
  self.status
}

///|
async fn wait_read(fd : Int32) -> Unit raise @trait.NetError {
  let _ = @sys.poll_fd(fd, 1) catch {
    err => raise @trait.NetError::IoError(err.message())
  }
}

///|
async fn flush(
  raw : &@trait.Transport,
  s : @tls13.Session,
) -> Unit raise @trait.NetError {
  write_direct(raw, s.take_output())
}

///|
async fn write_direct(
  raw : &@trait.Transport,
  data : BytesView,
) -> Unit raise @trait.NetError {
  let sent = raw.try_writev(b"", data, b"")
  if sent < data.length() {
    raw.write(data[sent:])
  }
}

///|
async fn receive(
  raw : &@trait.Transport,
  s : @tls13.Session,
) -> Bool raise @trait.NetError {
  guard raw.read() is Some(chunk) else { return false }
  guard s.feed(chunk) else {
    raise @trait.NetError::TlsError("TLS record buffer full")
  }
  true
}

///|
async fn negotiate(
  raw : &@trait.Transport,
  session : @tls13.Session?,
  fd : Int32,
  allow : Bool,
  forced : Bool,
  store? : CertStore,
) -> TlsClient raise @trait.NetError {
  guard session is Some(handle) else {
    raise @trait.NetError::TlsError(
      "TLS credentials or session initialization failed",
    )
  }
  errdefer handle.close()
  let eligible = allow && !forced && fd >= 0 && @exec.is_hio_loop_active()
  for ;; {
    match handle.handshake() {
      Connected => break
      Failed =>
        raise @trait.NetError::TlsError(
          "TLS 1.3 handshake or certificate verification failed",
        )
      NeedCertificate(host) => {
        guard store is Some(certs) else {
          raise @trait.NetError::TlsError(
            "unexpected server certificate request",
          )
        }
        let ctx = certs.resolve(host) catch {
          _ => raise @trait.NetError::TlsError("SNI certificate unavailable")
        }
        guard handle.select_certificate(ctx) else {
          raise @trait.NetError::TlsError("SNI certificate selection failed")
        }
      }
      NeedOutput => flush(raw, handle)
      NeedInput =>
        match (if eligible { handle.recv_handshake(fd) } else { -2 }) {
          0 => wait_read(fd)
          1 => ()
          -2 =>
            if !receive(raw, handle) {
              raise @trait.NetError::TlsError("EOF in handshake")
            }
          _ => raise @trait.NetError::TlsError("TLS handshake read failed")
        }
    }
  }
  let bits = if eligible { handle.offload(fd) } else { 0 }
  let status : @trait.KtlsStatus = match bits {
    3 => Offloaded
    2 => SoftwareFallback("ktls-rx-only")
    1 => SoftwareFallback("ktls-tx-only")
    _ =>
      SoftwareFallback(
        if forced {
          "forced-software-tls"
        } else if !allow {
          "ktls-disabled"
        } else if fd < 0 {
          "bio-mem"
        } else if !eligible {
          "no-hio-loop"
        } else {
          "ktls-not-offloaded"
        },
      )
  }
  {
    handle,
    raw,
    raw_fd: fd,
    status,
    bits,
    tx_units: 0,
    closed: false,
    eof: false,
    write_mu: @exec.Mutex::Mutex(),
  }
}

///|
pub async fn wrap_client(
  raw : &@trait.Transport,
  host~ : String,
  config~ : @trait.TlsConfig = @trait.TlsConfig::default(),
  raw_fd~ : Int32 = -1,
) -> TlsClient raise @trait.NetError {
  if raw.is_closed() {
    raise @trait.NetError::Closed
  }
  if config.verify && config.ca_pem_path is Some("") {
    raise @trait.NetError::TlsError("empty CA file path")
  }
  let verify_name = match config.server_name {
    Some(name) if name != "" => name
    _ => host
  }
  let s = @tls13.Session::client(
    verify_name,
    sni=verify_name,
    ca_pem=config.ca_pem_path.unwrap_or(""),
    verify=config.verify,
  )
  negotiate(
    raw,
    s,
    if raw_fd >= 0 {
      raw_fd
    } else {
      raw.ktls_fd()
    },
    config.allow_ktls,
    config.force_software_tls,
  )
}

///|
/// The prepared server path has no dependency on file-based credentials.
pub async fn CertStore::accept(
  self : CertStore,
  raw : &@trait.Transport,
  offer_h2~ : Bool = false,
) -> TlsClient raise @trait.NetError {
  if raw.is_closed() {
    raise @trait.NetError::Closed
  }
  negotiate(
    raw,
    self.context().accept_loaded(offer_h2~),
    raw.ktls_fd(),
    self.cfg.allow_ktls,
    self.cfg.force_software_tls,
    store=self,
  )
}

///|
/// One event loop per worker. read_into and the copy to owned Bytes run
/// synchronously, so no suspended read owns this record-sized buffer.
let record_scratch : FixedArray[Byte] = FixedArray::make(16384, b'\x00')

///|
pub impl @trait.Transport for TlsClient with fn read(self) {
  for ;; {
    if self.closed || self.eof {
      return None
    }
    let n = self.handle.read_into(record_scratch)
    if n > 0 {
      return Some(Bytes::from_array(record_scratch[:n]))
    }
    if n == 0 {
      self.eof = true
      return None
    }
    if n == -2 {
      self.write_mu.acquire()
      defer self.write_mu.release()
      if self.handle.needs_update() {
        self.rotate_locked(false)
      }
      continue
    }
    guard n == -1 else {
      raise @trait.NetError::TlsError("TLS record read failed")
    }
    if self.bits >= 2 {
      wait_read(self.raw_fd)
    } else if !receive(self.raw, self.handle) {
      self.eof = true
      return None
    }
  }
}

///|
pub impl @trait.Transport for TlsClient with fn write(self, data) {
  self.writev(b"", data, b"")
}

///|
pub impl @trait.Transport for TlsClient with fn writev(self, head, data, tail) {
  self.write_mu.acquire()
  defer self.write_mu.release()
  if self.closed {
    raise @trait.NetError::Closed
  }
  for a = head, b = data, c = tail {
    if self.rotation_due() {
      self.rotate_locked(false)
    }
    if a.is_empty() && b.is_empty() && c.is_empty() {
      break
    }
    let n = if self.bits.land(1) != 0 {
      let immediate = self.raw.try_writev(a, b, c)
      let sent = if immediate > 0 {
        immediate
      } else {
        // Wait on the first remaining segment, then gather the suffix.
        let part = if !a.is_empty() { a } else if !b.is_empty() { b } else { c }
        self.raw.write(part)
        part.length()
      }
      self.tx_units += 1 + (sent >> 12)
      sent
    } else {
      let sent = if a.is_empty() && c.is_empty() {
        self.handle.write(b)
      } else {
        self.handle.writev(a, b, c)
      }
      guard sent > 0 else {
        raise @trait.NetError::TlsError("TLS record write failed")
      }
      flush(self.raw, self.handle)
      sent
    }
    if n < a.length() {
      continue a[n:], b, c
    }
    let rest = n - a.length()
    if rest < b.length() {
      continue b"", b[rest:], c
    }
    let tail_pos = rest - b.length()
    if tail_pos >= c.length() {
      break
    }
    continue b"", c[tail_pos:], b""
  }
}

///|
pub impl @trait.Transport for TlsClient with fn start_tls(
  _self,
  host~,
  tls_config~,
) {
  ignore(host)
  ignore(tls_config)
  raise @trait.NetError::TlsError("TLS already active")
}

///|
pub impl @trait.Transport for TlsClient with fn close(self) {
  if !self.closed {
    self.closed = true
    self.handle.close()
    self.raw.close()
  }
}

///|
pub impl @trait.Transport for TlsClient with fn is_closed(self) {
  self.closed
}

///|
pub extend TlsClient with @trait.Transport::{
  read,
  write,
  writev,
  start_tls,
  close,
  is_closed,
}

///|
pub impl @trait.TlsAcceptor for CertStore with fn accept_tls(self, raw) {
  self.accept(raw) as &@trait.Transport
}

///|
pub extend CertStore with @trait.TlsAcceptor::{accept_tls}

///|
/// Generates a temporary self-signed server certificate/key (PEM)
/// under `prefix` and returns `(ServerTls, client_ca_pem_path)` for tests.
pub fn generate_test_server_cfg(
  prefix : String,
  common_name~ : String = "localhost",
) -> (ServerTls, String)? {
  let cert_path = "\{prefix}_cert.pem"
  let key_path = "\{prefix}_key.pem"
  if generate_test_cert_pem(cert_path, key_path, common_name~) {
    Some((ServerTls::files(cert_path, key_path), cert_path))
  } else {
    None
  }
}

///|
async fn TlsClient::rotate_locked(
  self : TlsClient,
  request_peer : Bool,
) -> Unit raise @trait.NetError {
  for ;; {
    match self.handle.update_keys(request_peer~) {
      1 => {
        self.tx_units = 0
        if self.bits.land(1) == 0 {
          flush(self.raw, self.handle)
        }
        return
      }
      0 => {
        let _ = @sys.poll_fd(self.raw_fd, 2) catch {
          err => raise @trait.NetError::IoError(err.message())
        }
      }
      _ => raise @trait.NetError::TlsError("TLS key update failed")
    }
  }
}

///|
/// Rotate local write keys and optionally request a matching peer update.
pub async fn TlsClient::update_keys(
  self : TlsClient,
  request_peer~ : Bool = false,
) -> Unit raise @trait.NetError {
  self.write_mu.acquire()
  defer self.write_mu.release()
  self.rotate_locked(request_peer)
}

///|
/// kTLS owns its record sequence. Charge one unit per write plus one
/// per 4 KiB so both tiny messages and bulk transfers trigger rotation.
fn TlsClient::rotation_due(self : TlsClient) -> Bool {
  self.tx_units >= 2097152 || self.handle.needs_update()
}

///|
/// A successful kTLS TX install makes the socket responsible for record
/// protection. Leave a pending KeyUpdate or a competing writer to write().
pub impl @trait.Transport for TlsClient with fn try_writev(
  self,
  head,
  data,
  tail,
) {
  if self.bits.land(1) == 0 ||
    self.closed ||
    self.rotation_due() ||
    !self.write_mu.try_acquire() {
    return 0
  }
  defer self.write_mu.release()
  let n = self.raw.try_writev(head, data, tail)
  if n > 0 {
    self.tx_units += 1 + (n >> 12)
  }
  n
}
