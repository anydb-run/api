///|
test "lru zero capacity disables caching" {
  let cache : @lru.Lru[String, Int32] = Lru(0)
  assert_eq(cache.capacity(), 0)
  assert_true(cache.is_empty())
  assert_eq(cache.put("a", 1), None)
  assert_eq(cache.get("a"), None)
  assert_false(cache.contains("a"))
  assert_eq(cache.length(), 0)
}

///|
test "lru get promotes, peek does not, and put evicts tail" {
  let cache : @lru.Lru[String, Int32] = Lru(2)
  assert_eq(cache.put("a", 1), None)
  assert_eq(cache.put("b", 2), None)
  assert_eq(cache.length(), 2)
  // peek("a") leaves "a" as LRU tail
  assert_eq(cache.peek("a"), Some(1))
  // get("a") promotes "a" to MRU, making "b" the LRU tail
  assert_eq(cache.get("a"), Some(1))
  assert_eq(cache.put("c", 3), Some(("b", 2)))
  assert_eq(cache.get("b"), None)
  assert_eq(cache.get("a"), Some(1))
  assert_eq(cache.get("c"), Some(3))
}

///|
test "lru update existing key, remove, free-slot reuse, pop_lru, clear" {
  let cache : @lru.Lru[Int32, String] = Lru(3)
  assert_eq(cache.put(1, "one"), None)
  assert_eq(cache.put(2, "two"), None)
  assert_eq(cache.put(3, "three"), None)
  // Update existing key promotes it without eviction
  assert_eq(cache.put(1, "ONE"), None)
  assert_eq(cache.length(), 3)
  assert_eq(cache.remove(2), Some("two"))
  assert_eq(cache.remove(2), None)
  assert_eq(cache.length(), 2)
  // Inserting 4 reuses freed slot and does not evict
  assert_eq(cache.put(4, "four"), None)
  assert_eq(cache.length(), 3)
  // LRU order is now 3 -> 1 -> 4 (3 is tail)
  assert_eq(cache.pop_lru(), Some((3, "three")))
  assert_eq(cache.pop_lru(), Some((1, "ONE")))
  assert_eq(cache.pop_lru(), Some((4, "four")))
  assert_eq(cache.pop_lru(), None)
  assert_true(cache.is_empty())
  ignore(cache.put(9, "nine"))
  cache.clear()
  assert_true(cache.is_empty())
  assert_eq(cache.get(9), None)
}

///|
test "lru evict_if_full reserves slot explicitly" {
  let cache : @lru.Lru[String, Int32] = Lru(2)
  ignore(cache.put("k1", 10))
  assert_eq(cache.evict_if_full(), None)
  ignore(cache.put("k2", 20))
  assert_eq(cache.evict_if_full(), Some(("k1", 10)))
  assert_eq(cache.length(), 1)
  assert_eq(cache.put("k3", 30), None)
  assert_eq(cache.length(), 2)
}

///|
test "lru peek_mru, peek_lru, get_or_insert, iter, and resize" {
  let cache : @lru.Lru[String, Int32] = Lru(3)
  assert_eq(cache.peek_mru(), None)
  assert_eq(cache.peek_lru(), None)
  let mut init_calls = 0
  let (v1, ev1) = cache.get_or_insert("a", () => {
    init_calls += 1
    1
  })
  assert_eq(v1, 1)
  assert_eq(ev1, None)
  let (v1_hit, _) = cache.get_or_insert("a", () => {
    init_calls += 1
    99
  })
  assert_eq(v1_hit, 1)
  assert_eq(init_calls, 1)
  ignore(cache.put("b", 2))
  ignore(cache.put("c", 3))
  // MRU -> LRU is c, b, a
  assert_eq(cache.peek_mru(), Some(("c", 3)))
  assert_eq(cache.peek_lru(), Some(("a", 1)))
  assert_eq(cache.iter().collect(), [("c", 3), ("b", 2), ("a", 1)])
  // Grow capacity preserves entries
  assert_eq(cache.resize(5), [])
  assert_eq(cache.capacity(), 5)
  assert_eq(cache.length(), 3)
  // Shrink to 1 evicts a then b
  let evicted = cache.resize(1)
  assert_eq(evicted, [("a", 1), ("b", 2)])
  assert_eq(cache.length(), 1)
  assert_eq(cache.peek_mru(), Some(("c", 3)))
  // Resize to 0 evicts remaining and disables caching
  assert_eq(cache.resize(0), [("c", 3)])
  assert_true(cache.is_empty())
  assert_eq(cache.put("d", 4), None)
}
