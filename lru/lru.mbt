///|
/// O(1) array-backed intrusive doubly-linked-list LRU cache.

///|
priv struct LruNode[K, V] {
  mut key : K?
  mut val : V?
  mut prev : Int32
  mut next : Int32
}

///|
/// Least-recently-used key-value cache with O(1) amortized `get`, `put`, and `remove`.
/// Uses an array-indexed doubly-linked list plus free-slot reuse to avoid node allocations
/// after warm-up, while clearing `K?`/`V?` slots on removal so GC can reclaim evicted values.
pub struct Lru[K, V] {
  priv mut cap : Int32
  priv nodes : Array[LruNode[K, V]]
  priv free : Array[Int32]
  priv index : Map[K, Int32]
  priv mut head : Int32 // MRU
  priv mut tail : Int32 // LRU
  priv mut count : Int32
}

///|
/// Creates an LRU cache with maximum `capacity`.
/// Non-positive capacity disables caching (`get` returns `None`, `put` returns `None`).
pub fn[K : Eq + Hash, V] Lru::Lru(capacity : Int32) -> Lru[K, V] {
  let normalized = if capacity < 0 { 0 } else { capacity }
  {
    cap: normalized,
    nodes: [],
    free: [],
    index: Map([]),
    head: -1,
    tail: -1,
    count: 0,
  }
}

///|
/// Returns the configured maximum capacity.
pub fn[K, V] Lru::capacity(self : Lru[K, V]) -> Int32 {
  self.cap
}

///|
/// Returns the current number of entries stored in the cache.
pub fn[K, V] Lru::length(self : Lru[K, V]) -> Int32 {
  self.count
}

///|
/// Returns `true` when the cache holds zero entries.
pub fn[K, V] Lru::is_empty(self : Lru[K, V]) -> Bool {
  self.count == 0
}

///|
fn[K, V] Lru::detach(self : Lru[K, V], idx : Int32) -> Unit {
  let node = self.nodes[idx]
  let p = node.prev
  let n = node.next
  if p >= 0 {
    self.nodes[p].next = n
  } else {
    self.head = n
  }
  if n >= 0 {
    self.nodes[n].prev = p
  } else {
    self.tail = p
  }
  node.prev = -1
  node.next = -1
}

///|
fn[K, V] Lru::push_front(self : Lru[K, V], idx : Int32) -> Unit {
  let node = self.nodes[idx]
  node.prev = -1
  node.next = self.head
  if self.head >= 0 {
    self.nodes[self.head].prev = idx
  } else {
    self.tail = idx
  }
  self.head = idx
}

///|
fn[K : Eq + Hash, V] Lru::unlink_and_recycle(
  self : Lru[K, V],
  idx : Int32,
) -> (K, V)? {
  let node = self.nodes[idx]
  match (node.key, node.val) {
    (Some(k), Some(v)) => {
      self.detach(idx)
      self.index.remove(k)
      node.key = None
      node.val = None
      self.free.push(idx)
      self.count -= 1
      Some((k, v))
    }
    _ => None
  }
}

///|
/// Returns `true` if `key` is present without modifying recency order.
pub fn[K : Eq + Hash, V] Lru::contains(self : Lru[K, V], key : K) -> Bool {
  if self.cap <= 0 {
    return false
  }
  self.index.contains(key)
}

///|
/// Looks up `key` without promoting it to most-recently-used.
pub fn[K : Eq + Hash, V] Lru::peek(self : Lru[K, V], key : K) -> V? {
  if self.cap <= 0 {
    return None
  }
  match self.index.get(key) {
    Some(idx) => self.nodes[idx].val
    None => None
  }
}

///|
/// Looks up `key` and, if present, promotes it to most-recently-used in O(1).
pub fn[K : Eq + Hash, V] Lru::get(self : Lru[K, V], key : K) -> V? {
  if self.cap <= 0 {
    return None
  }
  match self.index.get(key) {
    Some(idx) => {
      if idx != self.head {
        self.detach(idx)
        self.push_front(idx)
      }
      self.nodes[idx].val
    }
    None => None
  }
}

///|
/// Removes and returns the least-recently-used `(key, val)` pair, if any.
pub fn[K : Eq + Hash, V] Lru::pop_lru(self : Lru[K, V]) -> (K, V)? {
  if self.tail < 0 {
    return None
  }
  self.unlink_and_recycle(self.tail)
}

///|
/// If `len() >= cap()`, evicts and returns the least-recently-used `(key, val)` pair.
/// Useful when eviction cleanup must happen before inserting the new item.
pub fn[K : Eq + Hash, V] Lru::evict_if_full(self : Lru[K, V]) -> (K, V)? {
  if self.cap <= 0 || self.count < self.cap || self.tail < 0 {
    return None
  }
  self.unlink_and_recycle(self.tail)
}

///|
/// Inserts or updates `key` with `val`, promoting it to most-recently-used.
/// Returns the evicted `(old_key, old_val)` if inserting a new key exceeded capacity.
pub fn[K : Eq + Hash, V] Lru::put(
  self : Lru[K, V],
  key : K,
  val : V,
) -> (K, V)? {
  if self.cap <= 0 {
    return None
  }
  if self.index.get(key) is Some(idx) {
    self.nodes[idx].val = Some(val)
    if idx != self.head {
      self.detach(idx)
      self.push_front(idx)
    }
    return None
  }
  let evicted = self.evict_if_full()
  let idx = match self.free.pop() {
    Some(slot) => {
      let node = self.nodes[slot]
      node.key = Some(key)
      node.val = Some(val)
      node.prev = -1
      node.next = -1
      slot
    }
    None => {
      let slot = self.nodes.length()
      self.nodes.push({ key: Some(key), val: Some(val), prev: -1, next: -1, })
      slot
    }
  }
  self.index[key] = idx
  self.push_front(idx)
  self.count += 1
  evicted
}

///|
/// Removes `key` from the cache if present and returns its stored value.
pub fn[K : Eq + Hash, V] Lru::remove(self : Lru[K, V], key : K) -> V? {
  if self.cap <= 0 {
    return None
  }
  match self.index.get(key) {
    Some(idx) =>
      match self.unlink_and_recycle(idx) {
        Some((_, v)) => Some(v)
        None => None
      }
    None => None
  }
}

///|
/// Returns the most-recently-used `(key, val)` pair without modifying recency.
pub fn[K, V] Lru::peek_mru(self : Lru[K, V]) -> (K, V)? {
  if self.head < 0 {
    return None
  }
  let node = self.nodes[self.head]
  match (node.key, node.val) {
    (Some(k), Some(v)) => Some((k, v))
    _ => None
  }
}

///|
/// Returns the least-recently-used `(key, val)` pair without modifying recency.
pub fn[K, V] Lru::peek_lru(self : Lru[K, V]) -> (K, V)? {
  if self.tail < 0 {
    return None
  }
  let node = self.nodes[self.tail]
  match (node.key, node.val) {
    (Some(k), Some(v)) => Some((k, v))
    _ => None
  }
}

///|
/// Looks up `key` or inserts `init()`, promoting the entry to MRU.
/// Returns `(val, evicted)` where `evicted` is present if insertion evicted the tail entry.
pub fn[K : Eq + Hash, V] Lru::get_or_insert(
  self : Lru[K, V],
  key : K,
  init : () -> V,
) -> (V, (K, V)?) {
  match self.get(key) {
    Some(v) => (v, None)
    None => {
      let val = init()
      let evicted = self.put(key, val)
      (val, evicted)
    }
  }
}

///|
/// Iterates stored `(key, val)` pairs from most-recently-used to least-recently-used.
pub fn[K, V] Lru::iter(self : Lru[K, V]) -> Iter[(K, V)] {
  let mut cur = self.head
  Iter(
    () => {
      if cur < 0 {
        None
      } else {
        let node = self.nodes[cur]
        cur = node.next
        match (node.key, node.val) {
          (Some(k), Some(v)) => Some((k, v))
          _ => None
        }
      }
    },
    size_hint=self.count,
  )
}

///|
/// Updates cache capacity to `new_capacity`, evicting excess LRU tail entries in order.
pub fn[K : Eq + Hash, V] Lru::resize(
  self : Lru[K, V],
  new_capacity : Int32,
) -> Array[(K, V)] {
  let normalized = if new_capacity < 0 { 0 } else { new_capacity }
  self.cap = normalized
  let evicted : Array[(K, V)] = []
  while self.count > normalized {
    match self.pop_lru() {
      Some(pair) => evicted.push(pair)
      None => break
    }
  }
  if normalized == 0 {
    self.clear()
  }
  evicted
}

///|
/// Removes all entries and resets internal storage.
pub fn[K, V] Lru::clear(self : Lru[K, V]) -> Unit {
  self.nodes.clear()
  self.free.clear()
  self.index.clear()
  self.head = -1
  self.tail = -1
  self.count = 0
}
