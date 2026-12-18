///|
priv struct PeerHealth {
  mut fail_cnt : Int32
  mut cool_until_ms : Int64
}

///|
/// Equivalent peer pool supporting priority tiers, weighted load balancing,
/// fast O(1)/O(N) paths for homogeneous tiers, and exponential failure cooldowns
/// backed by `@lb`.
pub struct PeerSet {
  priv peers : Array[Peer]
  priv health : Array[PeerHealth]
  priv swrr : @lb.Swrr
  priv backoff : @lb.Backoff
  priv balance : Balance
  priv all_same_priority : Bool
  priv mut cooled_cnt : Int32
}

///|
/// Create a `PeerSet` from `peers`, validating bounds, uniqueness, and cooldown config.
pub fn PeerSet::PeerSet(
  peers : Array[Peer],
  balance~ : Balance = Order,
  base_cooldown_ms~ : Int32 = 1000,
  max_cooldown_ms~ : Int32 = 30000,
) -> PeerSet raise PeerError {
  if peers.is_empty() {
    raise InvalidPeerConfig("expected at least one peer")
  }
  let backoff = @lb.Backoff(base_ms=base_cooldown_ms, max_ms=max_cooldown_ms) catch {
    err => raise InvalidPeerConfig(err.message())
  }
  let seen : Map[String, Bool] = Map([])
  let normalized : Array[Peer] = []
  let health : Array[PeerHealth] = []
  let weights : Array[Int32] = []
  let mut all_same_priority = true
  let first_prio = peers[0].priority
  for p in peers {
    if p.host == "" ||
      p.port < 1 ||
      p.port > 65535 ||
      p.weight < 1 ||
      p.weight > 65535 ||
      p.priority < 0 ||
      p.priority > 255 {
      raise InvalidPeerConfig("invalid peer \{p.host}:\{p.port}")
    }
    let key = "\{p.host}:\{p.port}"
    if seen.contains(key) {
      raise InvalidPeerConfig("duplicate peer \{key}")
    }
    seen[key] = true
    if p.priority != first_prio {
      all_same_priority = false
    }
    normalized.push(p)
    health.push({ fail_cnt: 0, cool_until_ms: 0L, })
    weights.push(p.weight)
  }
  let swrr = @lb.Swrr(weights) catch {
    err => raise InvalidPeerConfig(err.message())
  }
  {
    peers: normalized,
    health,
    swrr,
    backoff,
    balance,
    all_same_priority,
    cooled_cnt: 0,
  }
}

///|
/// Return the number of peers in the set.
pub fn PeerSet::length(self : PeerSet) -> Int32 {
  self.peers.length()
}

///|
/// Return the peer at `idx`.
#alias("_[_]")
pub fn PeerSet::at(self : PeerSet, idx : Int32) -> Peer {
  self.peers[idx]
}

///|
/// Return the peer at `idx`, or `None` if out of bounds.
pub fn PeerSet::get(self : PeerSet, idx : Int32) -> Peer? {
  if idx >= 0 && idx < self.peers.length() {
    Some(self.peers[idx])
  } else {
    None
  }
}

///|
/// Record a failure on peer `idx` and advance its exponential cooldown window.
pub fn PeerSet::mark_fail(self : PeerSet, idx : Int32) -> Unit {
  if idx < 0 || idx >= self.health.length() {
    return
  }
  let h = self.health[idx]
  h.fail_cnt += 1
  if self.backoff.base_ms <= 0 {
    h.cool_until_ms = 0L
    return
  }
  if h.cool_until_ms == 0L {
    self.cooled_cnt += 1
  }
  let delay = self.backoff.delay_ms(h.fail_cnt - 1).to_int64()
  h.cool_until_ms = @time.recent_ms() + delay
}

///|
/// Reset failure count and cooldown for peer `idx` after a successful operation.
pub fn PeerSet::mark_ok(self : PeerSet, idx : Int32) -> Unit {
  if idx < 0 || idx >= self.health.length() {
    return
  }
  let h = self.health[idx]
  h.fail_cnt = 0
  if h.cool_until_ms > 0L {
    h.cool_until_ms = 0L
    if self.cooled_cnt > 0 {
      self.cooled_cnt -= 1
    }
  }
}

///|
fn PeerSet::sort_order_by_priority(
  self : PeerSet,
  indices : Array[Int32],
) -> Unit {
  if !self.all_same_priority {
    indices.sort_by((a, b) => self.peers[a].priority - self.peers[b].priority)
  }
}

///|
fn PeerSet::order_random(self : PeerSet, healthy : Array[Int32]) -> Unit {
  self.sort_order_by_priority(healthy)
  let mut start = 0
  while start < healthy.length() {
    let tier = self.peers[healthy[start]].priority
    let mut end = start + 1
    while end < healthy.length() && self.peers[healthy[end]].priority == tier {
      end += 1
    }
    if self.swrr.is_all_unit_weight() {
      @lb.uniform_shuffle(healthy, limit => @random.int32(limit~), start~, end~)
    } else {
      @lb.weighted_shuffle(
        healthy,
        i => self.peers[i].weight,
        limit => @random.int64(limit~),
        start~,
        end~,
      )
    }
    start = end
  }
}

///|
fn PeerSet::order_round_robin(self : PeerSet, healthy : Array[Int32]) -> Unit {
  self.sort_order_by_priority(healthy)
  let mut start = 0
  while start < healthy.length() {
    let tier = self.peers[healthy[start]].priority
    let mut end = start + 1
    while end < healthy.length() && self.peers[healthy[end]].priority == tier {
      end += 1
    }
    self.swrr.order_subset(healthy, start~, end~)
    start = end
  }
}

///|
/// Return peer indices in preferred dial order (healthy peers first, cooled peers last).
pub fn PeerSet::select(self : PeerSet) -> Array[Int32] {
  let n = self.peers.length()
  if self.cooled_cnt == 0 && self.all_same_priority {
    match self.balance {
      Order => return Array::makei(n, i => i)
      RoundRobin if self.swrr.is_all_unit_weight() => {
        let start = self.swrr.next().unwrap_or(0)
        return Array::makei(n, i => (start + i) % n)
      }
      _ => ()
    }
  }
  let now = @time.recent_ms()
  let healthy : Array[Int32] = []
  let cooled : Array[Int32] = []
  for i in 0..<n {
    let h = self.health[i]
    if h.cool_until_ms > now {
      cooled.push(i)
    } else {
      if h.cool_until_ms > 0L {
        h.cool_until_ms = 0L
        if self.cooled_cnt > 0 {
          self.cooled_cnt -= 1
        }
      }
      healthy.push(i)
    }
  }
  match self.balance {
    Order => self.sort_order_by_priority(healthy)
    Random => self.order_random(healthy)
    RoundRobin => self.order_round_robin(healthy)
  }
  cooled.sort_by((a, b) => {
    let p_cmp = self.peers[a].priority - self.peers[b].priority
    if p_cmp != 0 {
      p_cmp
    } else {
      let da = self.health[a].cool_until_ms
      let db = self.health[b].cool_until_ms
      if da < db {
        -1
      } else if da > db {
        1
      } else {
        0
      }
    }
  })
  for idx in cooled {
    healthy.push(idx)
  }
  healthy
}
