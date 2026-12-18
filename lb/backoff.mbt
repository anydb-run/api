///|
/// Errors raised when constructing invalid load-balancer or backoff configurations.
#derive(Eq, Debug)
pub suberror LbError {
  InvalidBackoff(String)
  InvalidWeights(String)
}

///|
/// Format the error as a human-readable message.
pub fn LbError::message(self : LbError) -> String {
  match self {
    InvalidBackoff(msg) | InvalidWeights(msg) => msg
  }
}

///|
/// Jitter strategy applied to exponential backoff delays.
#derive(Eq, Debug)
pub(all) enum Jitter {
  None
  Full
  Equal
}

///|
/// Overflow-safe truncated exponential backoff calculator.
#derive(Eq, Debug)
pub struct Backoff {
  base_ms : Int32
  max_ms : Int32
  jitter : Jitter
}

///|
/// Create a `Backoff` configuration (`base_ms >= 0`, `max_ms >= base_ms`).
pub fn Backoff::Backoff(
  base_ms~ : Int32 = 1000,
  max_ms~ : Int32 = 30000,
  jitter~ : Jitter = None,
) -> Backoff raise LbError {
  if base_ms < 0 || max_ms < base_ms {
    raise InvalidBackoff(
      "invalid backoff bounds: base=\{base_ms}, max=\{max_ms}",
    )
  }
  { base_ms, max_ms, jitter, }
}

///|
/// Compute the delay in milliseconds for 0-based `attempt` (`attempt = 0` yields `base_ms`).
/// Caps bit-shift exponent at 30 and computes in 64-bit arithmetic to avoid overflow.
/// When `jitter` is `Full` or `Equal`, supplies randomness via optional `rand_uint64`.
pub fn Backoff::delay_ms(
  self : Backoff,
  attempt : Int32,
  rand_uint64? : () -> UInt64,
) -> Int32 {
  if self.base_ms <= 0 {
    return 0
  }
  let shift = if attempt <= 0 { 0 } else if attempt > 30 { 30 } else { attempt }
  let raw = self.base_ms.to_int64() << shift
  let cap = self.max_ms.to_int64()
  let ceiling = if raw > cap { cap } else { raw }
  if ceiling <= 0L {
    return 0
  }
  match (self.jitter, rand_uint64) {
    (Full, Some(rng)) => {
      let span = ceiling.reinterpret_as_uint64() + 1UL
      (rng() % span).to_int()
    }
    (Equal, Some(rng)) if ceiling > 1L => {
      let half = ceiling / 2L
      let rem = ceiling - half
      let span = rem.reinterpret_as_uint64() + 1UL
      (half + (rng() % span).reinterpret_as_int64()).to_int()
    }
    _ => ceiling.to_int()
  }
}
