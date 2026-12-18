///|
priv struct HostHooks {
  mut mono_ms_fn : (() -> Int64)?
  mut mono_us_fn : (() -> Int64)?
  mut wall_ms_fn : (() -> Int64)?
  mut virtual_mono_ns : Int64
  mut virtual_wall_ms : Int64
}

///|
let host_hooks : HostHooks = {
  mono_ms_fn: None,
  mono_us_fn: None,
  wall_ms_fn: None,
  virtual_mono_ns: 0L,
  virtual_wall_ms: 1700000000000L,
}

///|
/// Registers host clock callbacks for non-native runtimes (e.g., Cloudflare Workers).
pub fn register_host(
  mono_ms~ : () -> Int64,
  mono_us~ : () -> Int64,
  wall_ms~ : () -> Int64,
) -> Unit {
  host_hooks.mono_ms_fn = Some(mono_ms)
  host_hooks.mono_us_fn = Some(mono_us)
  host_hooks.wall_ms_fn = Some(wall_ms)
}

///|
/// Clears host clock callbacks (for tests).
pub fn clear_host() -> Unit {
  host_hooks.mono_ms_fn = None
  host_hooks.mono_us_fn = None
  host_hooks.wall_ms_fn = None
}

///|
/// Returns `true` if a non-native host clock bridge is registered.
pub fn has_host() -> Bool {
  host_hooks.mono_ms_fn is Some(_)
}

///|
/// Advances the non-host virtual clock by `delta_ms` milliseconds.
pub fn advance_virtual_ms(delta_ms : Int64) -> Unit {
  if delta_ms > 0L {
    host_hooks.virtual_mono_ns += delta_ms * 1_000_000L
    host_hooks.virtual_wall_ms += delta_ms
  }
}

///|
/// Sets the non-host virtual monotonic clock in milliseconds (when advancing).
pub fn set_virtual_ms(ms : Int64) -> Unit {
  let ns = ms * 1_000_000L
  if ns > host_hooks.virtual_mono_ns {
    let delta_ms = (ns - host_hooks.virtual_mono_ns) / 1_000_000L
    host_hooks.virtual_mono_ns = ns
    host_hooks.virtual_wall_ms += delta_ms
  }
}

///|
fn raw_coarse_mono_ns() -> Int64 {
  match host_hooks.mono_ms_fn {
    Some(f) => f() * 1_000_000L
    None => host_hooks.virtual_mono_ns
  }
}

///|
fn raw_mono_ns() -> Int64 {
  match host_hooks.mono_us_fn {
    Some(f) => f() * 1000L
    None =>
      match host_hooks.mono_ms_fn {
        Some(f) => f() * 1_000_000L
        None => host_hooks.virtual_mono_ns
      }
  }
}

///|
fn raw_mono_us() -> Int64 {
  match host_hooks.mono_us_fn {
    Some(f) => f()
    None =>
      match host_hooks.mono_ms_fn {
        Some(f) => f() * 1000L
        None => host_hooks.virtual_mono_ns / 1000L
      }
  }
}

///|
fn raw_coarse_wall_ms() -> Int64 {
  match host_hooks.wall_ms_fn {
    Some(f) => f()
    None => host_hooks.virtual_wall_ms
  }
}
