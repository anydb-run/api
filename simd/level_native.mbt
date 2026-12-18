///|
/// Detects the native CPU's best supported SIMD level via runtime CPUID/NEON.
pub fn detect_level() -> SimdLevel {
  match @imp.detect_level_code() {
    1 => Sse42
    2 => Avx2
    3 => Avx512
    4 => Neon
    _ => Scalar
  }
}

///|
fn set_backend_force_scalar(forced : Bool) -> Unit {
  @imp.set_force_scalar(forced)
}
