///|
/// Pure MoonBit deterministic mock implementations of `hio/trait` contracts
/// (`MockPlatform`, `MockDriver`, `MockTopology`, `MockDialer`, `MockListener`,
/// `MockTransport`, `mock_pipe`) running identically across all targets.

///|
/// Deterministic monotonic and wall-clock time source for `MockDriver`.
pub struct MockClock {
  priv mut mono_ns : Int64
  priv mut wall_ms : Int64
}

///|
pub fn MockClock::new(
  mono_ns~ : Int64 = 0L,
  wall_ms~ : Int64 = 1_700_000_000_000L,
) -> MockClock {
  { mono_ns, wall_ms, }
}

///|
pub fn MockClock::advance_ms(self : MockClock, ms : Int64) -> Unit {
  if ms > 0L {
    self.mono_ns += ms * 1_000_000L
    self.wall_ms += ms
  }
}

///|
pub fn MockClock::advance_ns(self : MockClock, ns : Int64) -> Unit {
  if ns > 0L {
    self.mono_ns += ns
    self.wall_ms += ns / 1_000_000L
  }
}

///|
pub impl @trait.Clock for MockClock with fn mono_now_ns(self) {
  self.mono_ns
}

///|
pub impl @trait.Clock for MockClock with fn wall_now_ms(self) {
  self.wall_ms
}

///|
pub extend MockClock with @trait.Clock::{mono_now_ns, wall_now_ms}

///|
/// Deterministic `RemoteWake` handle recording wakeups.
pub struct MockWake {
  priv mut woken : Bool
  priv mut count : Int32
}

///|
pub fn MockWake::new() -> MockWake {
  { woken: false, count: 0, }
}

///|
pub fn MockWake::wake_count(self : MockWake) -> Int32 {
  self.count
}

///|
pub fn MockWake::is_woken(self : MockWake) -> Bool {
  self.woken
}

///|
pub impl @trait.RemoteWake for MockWake with fn wake(self) {
  self.woken = true
  self.count += 1
}

///|
pub extend MockWake with @trait.RemoteWake::{wake}

///|
/// Deterministic `Topology` with configurable CPU list and pinning verification.
pub struct MockTopology {
  priv cpus : Array[@trait.CpuInfo]
  priv mut pinned : Int32?
  priv pin_history : Array[Int32]
}

///|
pub fn MockTopology::default_cpus() -> Array[@trait.CpuInfo] {
  [
    { id: 0, kind: Perf, numa: NumaId(0), smt_group: 0, },
    { id: 1, kind: Perf, numa: NumaId(0), smt_group: 0, },
    { id: 2, kind: Perf, numa: NumaId(0), smt_group: 1, },
    { id: 3, kind: Eff, numa: NumaId(0), smt_group: 2, },
  ]
}

///|
pub fn MockTopology::new(
  cpus~ : Array[@trait.CpuInfo] = MockTopology::default_cpus(),
) -> MockTopology {
  { cpus, pinned: None, pin_history: [], }
}

///|
pub fn MockTopology::pin_history(self : MockTopology) -> ArrayView[Int32] {
  self.pin_history[:]
}

///|
pub impl @trait.Topology for MockTopology with fn allowed_cpus(self) {
  self.cpus[:]
}

///|
pub impl @trait.Topology for MockTopology with fn pin_current(self, cpu) {
  for allowed in self.cpus {
    if allowed.id == cpu.id {
      self.pinned = Some(cpu.id)
      self.pin_history.push(cpu.id)
      return true
    }
  }
  false
}

///|
pub impl @trait.Topology for MockTopology with fn pin_verify(self, cpu_id) {
  self.pinned == Some(cpu_id)
}

///|
pub extend MockTopology with @trait.Topology::{
  allowed_cpus,
  pin_current,
  pin_verify,
}

///|
priv struct ScheduledEvent {
  at_ns : Int64
  cb : () -> Unit
}

///|
/// Deterministic single-threaded `IoDriver` with virtual clock and scheduled events.
pub struct MockDriver {
  priv desc : @trait.PlatformDesc
  priv caps : @trait.Cap
  priv clock : MockClock
  priv wake : MockWake
  priv events : Array[ScheduledEvent]
  priv mut flushes : Int32
  priv mut waits : Int32
  priv mut reclaims : Int32
  priv mut closed : Bool
}

///|
pub fn MockDriver::new(
  desc? : @trait.PlatformDesc,
  cap? : @trait.Cap,
  clock? : MockClock,
) -> MockDriver {
  let d = match desc {
    Some(v) => v
    None =>
      { os_name: "mock", arch: "portable", reactor: Mock, version: "1.0", }
  }
  let c = match cap {
    Some(v) => v
    None => @trait.Cap::new(d.reactor)
  }
  let clk = match clock {
    Some(v) => v
    None => MockClock::new()
  }
  {
    desc: d,
    caps: c,
    clock: clk,
    wake: MockWake::new(),
    events: [],
    flushes: 0,
    waits: 0,
    reclaims: 0,
    closed: false,
  }
}

///|
/// Schedules a deterministic callback `cb` to fire after `delay_ms` milliseconds
/// on this `MockDriver`'s virtual clock.
pub fn MockDriver::schedule_event(
  self : MockDriver,
  delay_ms : Int32,
  cb : () -> Unit,
) -> Unit {
  let d = if delay_ms < 0 { 0L } else { delay_ms.to_int64() }
  self.events.push({ at_ns: self.clock.mono_ns + d * 1_000_000L, cb, })
}

///|
pub fn MockDriver::flush_count(self : MockDriver) -> Int32 {
  self.flushes
}

///|
pub fn MockDriver::wait_count(self : MockDriver) -> Int32 {
  self.waits
}

///|
pub fn MockDriver::reclaim_count(self : MockDriver) -> Int32 {
  self.reclaims
}

///|
pub fn MockDriver::is_closed(self : MockDriver) -> Bool {
  self.closed
}

///|
fn MockDriver::earliest_event_ns(self : MockDriver) -> Int64? {
  if self.events.is_empty() {
    return None
  }
  let mut min_ns = self.events[0].at_ns
  for i in 1..<self.events.length() {
    if self.events[i].at_ns < min_ns {
      min_ns = self.events[i].at_ns
    }
  }
  Some(min_ns)
}

///|
fn MockDriver::fire_due_events(self : MockDriver) -> Int32 {
  let mut fired = 0
  let mut i = 0
  while i < self.events.length() {
    if self.events[i].at_ns <= self.clock.mono_ns {
      let ev = self.events.remove(i)
      (ev.cb)()
      fired += 1
    } else {
      i += 1
    }
  }
  fired
}

///|
pub impl @trait.IoDriver for MockDriver with fn platform_desc(self) {
  self.desc
}

///|
pub impl @trait.IoDriver for MockDriver with fn cap(self) {
  self.caps
}

///|
pub impl @trait.IoDriver for MockDriver with fn flush_submit(self) {
  if self.closed {
    raise @trait.IoError(kind=InvalidInput, code=-9, msg="mock driver closed")
  }
  self.flushes += 1
  self.fire_due_events()
}

///|
pub impl @trait.IoDriver for MockDriver with fn submit_wait(self, timeout_ms) {
  if self.closed {
    raise @trait.IoError(kind=InvalidInput, code=-9, msg="mock driver closed")
  }
  self.waits += 1
  let mut completed = self.fire_due_events()
  if self.wake.woken {
    self.wake.woken = false
    completed += 1
  }
  if completed > 0 || timeout_ms == 0 {
    return completed
  }
  if timeout_ms > 0 {
    let target_ns = self.clock.mono_ns + timeout_ms.to_int64() * 1_000_000L
    match self.earliest_event_ns() {
      Some(ev_ns) if ev_ns <= target_ns => {
        if ev_ns > self.clock.mono_ns {
          self.clock.advance_ns(ev_ns - self.clock.mono_ns)
        }
        completed += self.fire_due_events()
      }
      _ => self.clock.advance_ns(target_ns - self.clock.mono_ns)
    }
    return completed
  }
  // timeout_ms < 0: advance to earliest scheduled event if any
  match self.earliest_event_ns() {
    Some(ev_ns) => {
      if ev_ns > self.clock.mono_ns {
        self.clock.advance_ns(ev_ns - self.clock.mono_ns)
      }
      completed += self.fire_due_events()
      completed
    }
    None =>
      raise @trait.IoError(
        kind=WouldBlock,
        code=-11,
        msg="MockDriver deadlocked: no pending events or timers",
      )
  }
}

///|
pub impl @trait.IoDriver for MockDriver with fn wake_handle(self) {
  self.wake as &@trait.RemoteWake
}

///|
pub impl @trait.IoDriver for MockDriver with fn clock(self) {
  self.clock as &@trait.Clock
}

///|
pub impl @trait.IoDriver for MockDriver with fn reclaim_idle(self) {
  self.reclaims += 1
}

///|
pub impl @trait.IoDriver for MockDriver with fn close(self) {
  self.closed = true
  self.events.clear()
}

///|
pub extend MockDriver with @trait.IoDriver::{
  platform_desc,
  cap,
  flush_submit,
  submit_wait,
  wake_handle,
  clock,
  reclaim_idle,
  close,
}

///|
/// In-memory async duplex transport implementing `@trait.Transport`.
pub struct MockTransport {
  priv rx : @exec.Queue[Bytes?]
  priv tx : @exec.Queue[Bytes?]
  priv mut closed : Bool
  priv mut tls_upgrades : Int32
  priv mut read_err : String?
  priv mut write_err : String?
  priv mut tls_err : String?
}

///|
/// Creates a connected pair of concrete `MockTransport` endpoints.
pub fn mock_pipe_pair() -> (MockTransport, MockTransport) {
  let a_to_b : @exec.Queue[Bytes?] = @exec.Queue()
  let b_to_a : @exec.Queue[Bytes?] = @exec.Queue()
  let a : MockTransport = {
    rx: b_to_a,
    tx: a_to_b,
    closed: false,
    tls_upgrades: 0,
    read_err: None,
    write_err: None,
    tls_err: None,
  }
  let b : MockTransport = {
    rx: a_to_b,
    tx: b_to_a,
    closed: false,
    tls_upgrades: 0,
    read_err: None,
    write_err: None,
    tls_err: None,
  }
  (a, b)
}

///|
/// Creates a connected duplex pipe exposed as `(&@trait.Transport, &@trait.Transport)`.
pub fn mock_pipe() -> (&@trait.Transport, &@trait.Transport) {
  let (a, b) = mock_pipe_pair()
  (a as &@trait.Transport, b as &@trait.Transport)
}

///|
pub fn MockTransport::tls_upgrade_count(self : MockTransport) -> Int32 {
  self.tls_upgrades
}

///|
pub fn MockTransport::inject_read_error(
  self : MockTransport,
  msg : String,
) -> Unit {
  self.read_err = Some(msg)
}

///|
pub fn MockTransport::inject_write_error(
  self : MockTransport,
  msg : String,
) -> Unit {
  self.write_err = Some(msg)
}

///|
pub fn MockTransport::inject_tls_error(
  self : MockTransport,
  msg : String,
) -> Unit {
  self.tls_err = Some(msg)
}

///|
pub impl @trait.Transport for MockTransport with fn read(self) {
  if self.read_err is Some(msg) {
    self.close()
    raise @trait.NetError::IoError(msg)
  }
  if self.closed && self.rx.is_empty() {
    return None
  }
  let chunk = self.rx.get() catch {
    @exec.QueueClosed => {
      self.closed = true
      return None
    }
    _ => raise @trait.NetError::Closed
  }
  match chunk {
    Some(b) => Some(b)
    None => {
      self.closed = true
      None
    }
  }
}

///|
pub impl @trait.Transport for MockTransport with fn write(self, data) {
  if self.write_err is Some(msg) {
    self.close()
    raise @trait.NetError::IoError(msg)
  }
  if self.closed || self.tx.is_closed() {
    raise @trait.NetError::Closed
  }
  if data.length() == 0 {
    return
  }
  // A full-width view can still alias reusable header or frame scratch.
  // The queue outlives write(), so it needs an independent snapshot.
  let copy = FixedArray::make(data.length(), b'\x00')
  copy.blit_from_bytesview(0, data)
  self.tx.put(Some(copy.unsafe_reinterpret_as_bytes()))
}

///|
pub impl @trait.Transport for MockTransport with fn start_tls(
  self,
  host~,
  tls_config~,
) {
  ignore(host)
  ignore(tls_config)
  if self.tls_err is Some(msg) {
    raise @trait.NetError::TlsError(msg)
  }
  if self.closed {
    raise @trait.NetError::Closed
  }
  self.tls_upgrades += 1
}

///|
pub impl @trait.Transport for MockTransport with fn close(self) {
  if !self.closed {
    self.closed = true
    self.tx.put(None)
    self.tx.close()
    self.rx.close()
  }
}

///|
pub impl @trait.Transport for MockTransport with fn is_closed(self) {
  self.closed
}

///|
pub extend MockTransport with @trait.Transport::{
  read,
  write,
  start_tls,
  close,
  is_closed,
}

///|
/// Mock async dialer wrapping a user-provided connection factory closure.
pub struct MockDialer {
  priv handler : async (String, Int32, @trait.TlsMode, @trait.TlsConfig) -> &@trait.Transport
}

///|
pub fn MockDialer::MockDialer(
  handler : async (String, Int32, @trait.TlsMode, @trait.TlsConfig) -> &@trait.Transport,
) -> MockDialer {
  { handler, }
}

///|
pub impl @trait.Dialer for MockDialer with fn dial(
  self,
  host,
  port,
  tls~,
  tls_config~,
) {
  (self.handler)(host, port, tls, tls_config) catch {
    @trait.NetError::ConnectFailed(m) => raise @trait.NetError::ConnectFailed(m)
    @trait.NetError::IoError(m) => raise @trait.NetError::IoError(m)
    @trait.NetError::TlsError(m) => raise @trait.NetError::TlsError(m)
    @trait.NetError::Closed => raise @trait.NetError::Closed
    @trait.NetError::InvalidAddress(m) =>
      raise @trait.NetError::InvalidAddress(m)
    @trait.IoError::IoError(msg~, ..) => raise @trait.NetError::IoError(msg)
    err => raise @trait.NetError::ConnectFailed(err.to_string())
  }
}

///|
pub extend MockDialer with @trait.Dialer::{dial}

///|
/// In-memory `@trait.Listener` backed by an `@exec.Queue`.
pub struct MockListener {
  priv port : Int32
  priv queue : @exec.Queue[(&@trait.Transport, String)?]
  priv mut closed : Bool
  priv on_close : () -> Unit
}

///|
pub fn MockListener::new(
  port : Int32,
  on_close~ : () -> Unit = () => (),
) -> MockListener {
  { port, queue: @exec.Queue(), closed: false, on_close, }
}

///|
pub fn MockListener::push_conn(
  self : MockListener,
  transport : &@trait.Transport,
  peer : String,
) -> Unit {
  if !self.closed {
    self.queue.put(Some((transport, peer)))
  }
}

///|
pub impl @trait.Listener for MockListener with fn local_port(self) {
  self.port
}

///|
pub impl @trait.Listener for MockListener with fn accept(self) {
  if self.closed && self.queue.is_empty() {
    return None
  }
  self.queue.get() catch {
    @exec.QueueClosed => None
    _ => None
  }
}

///|
pub impl @trait.Listener for MockListener with fn close(self) {
  if !self.closed {
    self.closed = true
    (self.on_close)()
    self.queue.put(None)
    self.queue.close()
  }
}

///|
pub extend MockListener with @trait.Listener::{local_port, accept, close}

///|
/// Pure MoonBit deterministic `Platform` connecting `MockTopology`,
/// `MockDriver`, `MockListener`, and `MockDialer` over in-memory pipes.
pub struct MockPlatform {
  priv desc_val : @trait.PlatformDesc
  priv topo : MockTopology
  priv listeners : Map[Int32, MockListener]
  priv mut next_port : Int32
  priv mut next_peer_port : Int32
}

///|
pub fn MockPlatform::new(
  desc? : @trait.PlatformDesc,
  topo? : MockTopology,
) -> MockPlatform {
  let d = match desc {
    Some(v) => v
    None =>
      { os_name: "mock", arch: "portable", reactor: Mock, version: "1.0", }
  }
  let t = match topo {
    Some(v) => v
    None => MockTopology::new()
  }
  {
    desc_val: d,
    topo: t,
    listeners: Map([]),
    next_port: 10000,
    next_peer_port: 40000,
  }
}

///|
pub impl @trait.Platform for MockPlatform with fn desc(self) {
  self.desc_val
}

///|
pub impl @trait.Platform for MockPlatform with fn probe_topo(self) {
  self.topo as &@trait.Topology
}

///|
pub impl @trait.Platform for MockPlatform with fn new_driver(self, cfg) {
  cfg.validate()
  MockDriver::new(desc=self.desc_val) as &@trait.IoDriver
}

///|
pub impl @trait.Platform for MockPlatform with fn new_dialer(self, _driver) {
  let dialer = MockDialer((host, port, tls, tls_config) => {
    match self.listeners.get(port) {
      Some(listener) => {
        if listener.closed {
          raise @trait.NetError::ConnectFailed(
            "listener closed on \{host}:\{port}",
          )
        }
        let (client, server) = mock_pipe_pair()
        let peer_port = self.next_peer_port
        self.next_peer_port += 1
        listener.push_conn(server as &@trait.Transport, "\{host}:\{peer_port}")
        if tls is On {
          let sni = match tls_config.server_name {
            Some(s) => s
            None => host
          }
          client.start_tls(host=sni, tls_config~)
        }
        client as &@trait.Transport
      }
      None =>
        raise @trait.NetError::ConnectFailed(
          "connection refused: \{host}:\{port}",
        )
    }
  })
  dialer as &@trait.Dialer
}

///|
pub impl @trait.Platform for MockPlatform with fn listen_tcp(
  self,
  _driver,
  _host,
  port,
  _cfg,
) {
  let bound_port = if port <= 0 {
    while self.listeners.contains(self.next_port) {
      self.next_port += 1
    }
    let p = self.next_port
    self.next_port += 1
    p
  } else {
    if self.listeners.contains(port) {
      raise @trait.IoError(
        kind=AddrInUse,
        code=-98,
        msg="mock port \{port} already in use",
      )
    }
    port
  }
  let listener = MockListener::new(bound_port, on_close=() => {
    self.listeners.remove(bound_port)
  })
  self.listeners[bound_port] = listener
  listener as &@trait.Listener
}

///|
pub extend MockPlatform with @trait.Platform::{
  desc,
  probe_topo,
  new_driver,
  new_dialer,
  listen_tcp,
}
