///|
/// No-op on native (native always reads OS clocks directly unless mock clock is active).
pub fn register_host(
  mono_ms~ : () -> Int64,
  mono_us~ : () -> Int64,
  wall_ms~ : () -> Int64,
) -> Unit {
  ignore(mono_ms)
  ignore(mono_us)
  ignore(wall_ms)
}

///|
/// No-op on native.
pub fn clear_host() -> Unit {
  ()
}

///|
/// Returns `true` if a non-native host clock bridge is registered (always `false` on native).
pub fn has_host() -> Bool {
  false
}

///|
/// No-op on native.
pub fn advance_virtual_ms(delta_ms : Int64) -> Unit {
  ignore(delta_ms)
}

///|
/// No-op on native.
pub fn set_virtual_ms(ms : Int64) -> Unit {
  ignore(ms)
}

///|
fn raw_coarse_mono_ns() -> Int64 {
  @imp.coarse_mono_ns()
}

///|
fn raw_mono_ns() -> Int64 {
  @imp.mono_ns()
}

///|
fn raw_mono_us() -> Int64 {
  @imp.mono_us()
}

///|
fn raw_coarse_wall_ms() -> Int64 {
  @imp.coarse_wall_ms()
}
