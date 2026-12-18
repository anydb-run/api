///|
/// Coarse + high-precision monotonic & wall clock library inspired by Rust's
/// `coarsetime` and `hio` executor tick caching.
///
/// - Use `recent_ms()` / `recent_ns()` / `recent_wall_ms()` / `http_date_bytes()`
///   for timeouts, timer wheels, logs, caches, and HTTP `Date` headers.
/// - Use `mono_ns()` / `mono_us()` for benchmarks and sub-ms latency tracking.

///|
priv struct TickState {
  mut tick_initialized : Bool
  mut cached_mono_ns : Int64
  mut cached_mono_ms : Int64
  mut cached_wall_ms : Int64
  mut wall_anchor_mono_ms : Int64
  mut wall_anchor_epoch_ms : Int64
  mut wall_stale : Bool
  mut mock_active : Bool
  mut mock_mono_ns : Int64
  mut mock_wall_ms : Int64
  mut date_sec : Int64
  mut date_bytes : Bytes
}

///|
let state : TickState = {
  tick_initialized: false,
  cached_mono_ns: 0L,
  cached_mono_ms: 0L,
  cached_wall_ms: 0L,
  wall_anchor_mono_ms: 0L,
  wall_anchor_epoch_ms: 0L,
  wall_stale: true,
  mock_active: false,
  mock_mono_ns: 0L,
  mock_wall_ms: 0L,
  date_sec: -1L,
  date_bytes: b"",
}

///|
/// Sets a deterministic mock clock for tests across all targets.
pub fn set_mock_clock(mono_ns~ : Int64, wall_ms~ : Int64) -> Unit {
  state.mock_active = true
  state.mock_mono_ns = mono_ns
  state.mock_wall_ms = wall_ms
  state.tick_initialized = true
  state.cached_mono_ns = mono_ns
  state.cached_mono_ms = mono_ns / 1_000_000L
  state.cached_wall_ms = wall_ms
  state.wall_anchor_mono_ms = state.cached_mono_ms
  state.wall_anchor_epoch_ms = wall_ms
  state.wall_stale = false
}

///|
/// Clears the deterministic mock clock.
pub fn clear_mock_clock() -> Unit {
  state.mock_active = false
  state.tick_initialized = false
  state.wall_stale = true
  state.date_sec = -1L
  state.date_bytes = b""
}

///|
/// Returns high-precision monotonic nanoseconds (for benchmarks & latency profiling).
pub fn mono_ns() -> Int64 {
  if state.mock_active {
    state.mock_mono_ns
  } else {
    raw_mono_ns()
  }
}

///|
/// Returns high-precision monotonic microseconds (for latency logging & benchmarks).
pub fn mono_us() -> Int64 {
  if state.mock_active {
    state.mock_mono_ns / 1000L
  } else {
    raw_mono_us()
  }
}

///|
/// Returns high-precision monotonic milliseconds.
pub fn mono_ms() -> Int64 {
  mono_ns() / 1_000_000L
}

///|
/// Reads the OS coarse monotonic clock directly in nanoseconds.
pub fn coarse_mono_ns() -> Int64 {
  if state.mock_active {
    state.mock_mono_ns
  } else {
    raw_coarse_mono_ns()
  }
}

///|
/// Reads the OS coarse monotonic clock directly in milliseconds.
pub fn coarse_mono_ms() -> Int64 {
  coarse_mono_ns() / 1_000_000L
}

///|
/// Reads the OS coarse wall clock (Unix epoch milliseconds) directly.
pub fn coarse_wall_ms() -> Int64 {
  if state.mock_active {
    state.mock_wall_ms
  } else {
    raw_coarse_wall_ms()
  }
}

///|
/// Marks the lazily calibrated wall clock anchor stale (called after event loop
/// park/wakeup so the next `update()` resyncs against coarse wall clock).
pub fn mark_wall_stale() -> Unit {
  state.wall_stale = true
}

///|
/// Updates the cached monotonic and lazily calibrated wall clock once per
/// event-loop turn, returning the updated monotonic milliseconds.
pub fn update() -> Int64 {
  if state.mock_active {
    state.tick_initialized = true
    state.cached_mono_ns = state.mock_mono_ns
    state.cached_mono_ms = state.mock_mono_ns / 1_000_000L
    state.cached_wall_ms = state.mock_wall_ms
    return state.cached_mono_ms
  }
  let ns = raw_coarse_mono_ns()
  let ms = ns / 1_000_000L
  state.cached_mono_ns = ns
  state.cached_mono_ms = ms
  if !state.tick_initialized ||
    state.wall_stale ||
    ms - state.wall_anchor_mono_ms >= 1000L ||
    ms < state.wall_anchor_mono_ms {
    let wms = raw_coarse_wall_ms()
    state.wall_anchor_mono_ms = ms
    state.wall_anchor_epoch_ms = wms
    state.cached_wall_ms = wms
    state.wall_stale = false
    state.tick_initialized = true
  } else {
    state.cached_wall_ms = state.wall_anchor_epoch_ms +
      (ms - state.wall_anchor_mono_ms)
  }
  ms
}

///|
/// Returns the cached monotonic nanoseconds from the latest `update()` tick,
/// falling back to `coarse_mono_ns()` if no tick loop is active.
#inline
pub fn recent_ns() -> Int64 {
  if state.tick_initialized {
    state.cached_mono_ns
  } else {
    coarse_mono_ns()
  }
}

///|
/// Returns the cached monotonic milliseconds from the latest `update()` tick,
/// falling back to `coarse_mono_ms()` if no tick loop is active.
#inline
pub fn recent_ms() -> Int64 {
  if state.tick_initialized {
    state.cached_mono_ms
  } else {
    coarse_mono_ms()
  }
}

///|
/// Returns the cached Unix epoch milliseconds (lazily calibrated every 1s or
/// after wakeup), falling back to `coarse_wall_ms()` if no tick loop is active.
#inline
pub fn recent_wall_ms() -> Int64 {
  if state.tick_initialized {
    state.cached_wall_ms
  } else {
    coarse_wall_ms()
  }
}

///|
/// Returns the cached Unix epoch seconds.
#inline
pub fn recent_wall_sec() -> Int64 {
  let ms = recent_wall_ms()
  if ms >= 0L {
    ms / 1000L
  } else {
    (ms - 999L) / 1000L
  }
}

///|
let wday_bytes : FixedArray[Byte] = b"SunMonTueWedThuFriSat".to_fixedarray()

///|
let mon_bytes : FixedArray[Byte] = b"JanFebMarAprMayJunJulAugSepOctNovDec".to_fixedarray()

///|
fn floor_div(a : Int64, b : Int64) -> Int64 {
  let q = a / b
  let r = a % b
  if r < 0L {
    q - 1L
  } else {
    q
  }
}

///|
fn write_2digits(out : FixedArray[Byte], off : Int32, v : Int32) -> Unit {
  out.unsafe_set(off, (48 + v / 10).to_byte())
  out.unsafe_set(off + 1, (48 + v % 10).to_byte())
}

///|
/// Formats Unix epoch seconds `epoch_sec` as an RFC 7231 HTTP `Date` header
/// line (`"Date: Wdy, DD Mon YYYY HH:MM:SS GMT\r\n"`, 37 bytes).
pub fn format_http_date(epoch_sec : Int64) -> Bytes {
  let days = floor_div(epoch_sec, 86400L)
  let tod = (epoch_sec - days * 86400L).to_int()
  let hh = tod / 3600
  let mm = tod % 3600 / 60
  let ss = tod % 60
  let wday = (((days + 4L) % 7L + 7L) % 7L).to_int()
  // Howard Hinnant civil_from_days
  let z = days + 719468L
  let era = (if z >= 0L { z } else { z - 146096L }) / 146097L
  let doe = z - era * 146097L
  let yoe = (doe - doe / 1460L + doe / 36524L - doe / 146096L) / 365L
  let y = yoe + era * 400L
  let doy = doe - (365L * yoe + yoe / 4L - yoe / 100L)
  let mp = (5L * doy + 2L) / 153L
  let d = (doy - (153L * mp + 2L) / 5L + 1L).to_int()
  let m = (mp + (if mp < 10L { 3L } else { -9L })).to_int()
  let year = (y + (if m <= 2 { 1L } else { 0L })).to_int()
  let out = FixedArray::make(37, b'\x00')
  // "Date: "
  out.unsafe_set(0, b'D')
  out.unsafe_set(1, b'a')
  out.unsafe_set(2, b't')
  out.unsafe_set(3, b'e')
  out.unsafe_set(4, b':')
  out.unsafe_set(5, b' ')
  let wo = wday * 3
  out.unsafe_set(6, wday_bytes.unsafe_get(wo))
  out.unsafe_set(7, wday_bytes.unsafe_get(wo + 1))
  out.unsafe_set(8, wday_bytes.unsafe_get(wo + 2))
  out.unsafe_set(9, b',')
  out.unsafe_set(10, b' ')
  write_2digits(out, 11, d)
  out.unsafe_set(13, b' ')
  let mo = (m - 1) * 3
  out.unsafe_set(14, mon_bytes.unsafe_get(mo))
  out.unsafe_set(15, mon_bytes.unsafe_get(mo + 1))
  out.unsafe_set(16, mon_bytes.unsafe_get(mo + 2))
  out.unsafe_set(17, b' ')
  let yr = if year < 0 { 0 } else if year > 9999 { 9999 } else { year }
  write_2digits(out, 18, yr / 100)
  write_2digits(out, 20, yr % 100)
  out.unsafe_set(22, b' ')
  write_2digits(out, 23, hh)
  out.unsafe_set(25, b':')
  write_2digits(out, 26, mm)
  out.unsafe_set(28, b':')
  write_2digits(out, 29, ss)
  out.unsafe_set(31, b' ')
  out.unsafe_set(32, b'G')
  out.unsafe_set(33, b'M')
  out.unsafe_set(34, b'T')
  out.unsafe_set(35, b'\r')
  out.unsafe_set(36, b'\n')
  Bytes::from_array(out)
}

///|
/// Returns the 1-second cached RFC 7231 HTTP `Date` header bytes
/// (`"Date: Wdy, DD Mon YYYY HH:MM:SS GMT\r\n"`).
pub fn http_date_bytes() -> BytesView {
  let sec = recent_wall_sec()
  if sec != state.date_sec || state.date_bytes.is_empty() {
    state.date_sec = sec
    state.date_bytes = format_http_date(sec)
  }
  state.date_bytes[:]
}
