// Async seed store trait and in-memory test/reference implementation

///|
/// Async one-shot challenge seed store contract.
/// `put(seed, ttl_s~)` persists an active 16-byte seed with expiration `ttl_s` in seconds.
/// `del(seed)` atomically consumes `seed`, returning `true` only if it existed and was not expired.
pub(open) trait Store {
  async fn put(Self, Bytes, ttl_s~ : Int32) -> Unit raise CaptchaError
  async fn del(Self, Bytes) -> Bool raise CaptchaError
}

///|
/// Default maximum number of active challenge seeds retained by `MemStore`.
pub const DEFAULT_MAX_SEEDS : Int32 = 4096

///|
/// In-memory `Store` implementation with TTL expiration and bounded capacity
/// for tests and single-node verification.
pub struct MemStore {
  priv active : Map[Bytes, Int64]
  priv max_entries : Int32
  priv now_ms : () -> Int64
  priv mut min_exp : Int64
}

///|
/// Creates an in-memory seed store with bounded capacity and TTL enforcement.
pub fn MemStore::MemStore(
  max_entries~ : Int32 = DEFAULT_MAX_SEEDS,
  now_ms~ : () -> Int64 = () => @time.recent_ms(),
) -> MemStore {
  {
    active: {},
    max_entries: if max_entries < 1 {
      1
    } else {
      max_entries
    },
    now_ms,
    min_exp: 0x7FFF_FFFF_FFFF_FFFFL,
  }
}

///|
pub impl Store for MemStore with fn put(self, seed, ttl_s~) {
  let now = (self.now_ms)()
  let ttl_ms = if ttl_s > 0 { ttl_s.to_int64() * 1000L } else { 0L }
  let exp = now + ttl_ms
  if !self.active.contains(seed) && self.active.length() >= self.max_entries {
    if now >= self.min_exp {
      let expired : Array[Bytes] = []
      let mut next_min = 0x7FFF_FFFF_FFFF_FFFFL
      for k, v in self.active {
        if v <= now {
          expired.push(k)
        } else if v < next_min {
          next_min = v
        }
      }
      for k in expired {
        self.active.remove(k)
      }
      self.min_exp = next_min
    }
    while self.active.length() >= self.max_entries {
      let mut oldest : Bytes? = None
      for k, _ in self.active {
        oldest = Some(k)
        break
      }
      match oldest {
        Some(k) => self.active.remove(k)
        None => break
      }
    }
  }
  if exp < self.min_exp {
    self.min_exp = exp
  }
  self.active.set(seed, exp)
}

///|
pub impl Store for MemStore with fn del(self, seed) {
  let now = (self.now_ms)()
  match self.active.get(seed) {
    Some(exp) => {
      self.active.remove(seed)
      exp > now
    }
    None => false
  }
}
