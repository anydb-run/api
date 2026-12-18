///|
/// M1 <-> M2 driver hook SPI and `is_hio_loop_active`.

///|
/// Driver-provided hooks registered by an active platform runtime (e.g. `hio/sys`
/// or `hio/mock`) so upper layers (`hio/net`) can integrate without importing
/// concrete OS packages.
pub(all) struct DriverHooks {
  is_active : () -> Bool
  dial : async (String, Int32, @trait.TlsMode, @trait.TlsConfig) -> &@trait.Transport raise @trait.NetError
  listen : (String, Int32, @trait.SockCfg) -> &@trait.Listener raise @trait.IoError
}

///|
priv struct HooksState {
  mut hooks : DriverHooks?
  mut checking_active : Bool
}

///|
let hooks_state : HooksState = { hooks: None, checking_active: false, }

///|
/// Registers the active platform driver hooks.
pub fn register_driver_hooks(hooks : DriverHooks) -> Unit {
  hooks_state.hooks = Some(hooks)
}

///|
/// Returns the currently registered driver hooks, if any.
pub fn driver_hooks() -> DriverHooks? {
  hooks_state.hooks
}

///|
/// Clears any registered driver hooks.
pub fn clear_driver_hooks() -> Unit {
  hooks_state.hooks = None
}

///|
/// Returns `true` when running inside `@exec.run_with_driver`, `@exec.run_test`,
/// or an active registered `DriverHooks` loop.
pub fn is_hio_loop_active() -> Bool {
  if scheduler.loop_active {
    return true
  }
  if hooks_state.checking_active {
    return false
  }
  match hooks_state.hooks {
    Some(h) => {
      hooks_state.checking_active = true
      defer {
        hooks_state.checking_active = false
      }
      (h.is_active)()
    }
    None => false
  }
}
