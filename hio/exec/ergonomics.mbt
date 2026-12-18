///|
/// High-level ergonomic async combinators shared across all targets.

///|
#derive(Eq, Debug)
pub(all) enum Either[A, B] {
  Left(A)
  Right(B)
}

///|
/// Run two heterogeneous async computations concurrently and return both results.
pub async fn[A, B] join2(a : async () -> A, b : async () -> B) -> (A, B) {
  let mut ra : A? = None
  let mut rb : B? = None
  with_task_group() <| tg => {
    tg.spawn_bg(() => ra = Some(a()))
    tg.spawn_bg(() => rb = Some(b()))
  }
  (ra.unwrap(), rb.unwrap())
}

///|
/// Run three heterogeneous async computations concurrently and return all results.
pub async fn[A, B, C] join3(
  a : async () -> A,
  b : async () -> B,
  c : async () -> C,
) -> (A, B, C) {
  let mut ra : A? = None
  let mut rb : B? = None
  let mut rc : C? = None
  with_task_group() <| tg => {
    tg.spawn_bg(() => ra = Some(a()))
    tg.spawn_bg(() => rb = Some(b()))
    tg.spawn_bg(() => rc = Some(c()))
  }
  (ra.unwrap(), rb.unwrap(), rc.unwrap())
}

///|
/// Race two heterogeneous async computations, returning the first to succeed and
/// cancelling the other.
pub async fn[A, B] race2(a : async () -> A, b : async () -> B) -> Either[A, B] {
  race([() => Left(a()), () => Right(b())])
}

///|
/// Map `f` concurrently over `items`, preserving order and honoring optional `max_concurrency`.
pub async fn[T, R] map_concurrent(
  items : ArrayView[T],
  max_concurrency? : Int32,
  f : async (T) -> R,
) -> Array[R] {
  let tasks : Array[async () -> R] = items.map(item => () => f(item))
  match max_concurrency {
    Some(n) => all(tasks[:], max_concurrency=n)
    None => all(tasks[:])
  }
}

///|
/// Retry an async operation with exponential backoff until `max_attempts` is exhausted
/// or `should_retry(err)` returns `false`. Stops immediately when cancelled.
pub async fn[T] retry(
  max_attempts~ : Int32 = 3,
  base_ms~ : Int32 = 50,
  max_ms~ : Int32 = 2000,
  should_retry~ : (Error) -> Bool = _ => true,
  f : async () -> T,
) -> T {
  let total = if max_attempts < 1 { 1 } else { max_attempts }
  let norm_base = if base_ms < 0 { 0 } else { base_ms }
  let norm_max = if max_ms < norm_base { norm_base } else { max_ms }
  let backoff = @lb.Backoff(base_ms=norm_base, max_ms=norm_max) catch {
    _ => abort("unreachable normalized backoff")
  }
  for attempt in 1..<=total {
    try {
      return f()
    } catch {
      err => {
        if is_being_cancelled() || attempt >= total || !should_retry(err) {
          raise err
        }
        let delay = backoff.delay_ms(attempt - 1)
        if delay > 0 {
          sleep(delay)
        } else {
          pause()
        }
      }
    }
  }
  abort("unreachable retry loop")
}
