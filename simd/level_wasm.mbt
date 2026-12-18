///|
/// Reports `WasmSimd128` on Wasm / Wasm-GC targets.
pub fn detect_level() -> SimdLevel {
  WasmSimd128
}

///|
fn set_backend_force_scalar(_forced : Bool) -> Unit {
  ()
}
