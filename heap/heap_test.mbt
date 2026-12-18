///|
test "MinHeap push, pop, peek, from_array, replace_top" {
  let h : @heap.MinHeap[Int32] = MinHeap()
  assert_true(h.is_empty())
  assert_eq(h.pop(), None)
  assert_eq(h.peek(), None)
  for x in [5, 1, 9, 3, 7, 2, 8] {
    h.push(x)
  }
  assert_eq(h.length(), 7)
  assert_eq(h.peek(), Some(1))
  assert_eq(h.replace_top(4), Some(1))
  let out : Array[Int32] = []
  while h.pop() is Some(v) {
    out.push(v)
  }
  assert_eq(out, [2, 3, 4, 5, 7, 8, 9])
  // Floyd O(N) build
  let built = @heap.MinHeap::from_array([40, 10, 30, 20, 50, 5])
  let sorted : Array[Int32] = []
  while built.pop() is Some(v) {
    sorted.push(v)
  }
  assert_eq(sorted, [5, 10, 20, 30, 40, 50])
  built.clear()
  assert_true(built.is_empty())
  assert_eq(built.replace_top(99), None)
  assert_eq(built.pop(), Some(99))
}

///|
test "IndexedHeap eager remove, update, and stale handle protection" {
  let h : @heap.IndexedHeap[Int32] = IndexedHeap()
  let h1 = h.push(30)
  let h2 = h.push(10)
  let h3 = h.push(20)
  let h4 = h.push(40)
  assert_eq(h.length(), 4)
  assert_eq(h.peek(), Some((h2, 10)))
  assert_true(h.contains(h3))
  // Eagerly remove middle element and verify stale handle rejects
  assert_eq(h.remove(h3), Some(20))
  assert_false(h.contains(h3))
  assert_eq(h.remove(h3), None)
  assert_eq(h.get(h3), None)
  // Reuse freed slot; old h3 handle must remain invalid
  let h5 = h.push(5)
  assert_eq(h.remove(h3), None)
  assert_eq(h.peek(), Some((h5, 5)))
  // Update h4 from 40 -> 2 (bubbles to root) and h5 from 5 -> 25 (sinks down)
  assert_eq(h.update(h4, 2), Some(40))
  assert_eq(h.peek(), Some((h4, 2)))
  assert_eq(h.update(h5, 25), Some(5))
  let out : Array[Int32] = []
  while h.pop() is Some((_, v)) {
    out.push(v)
  }
  assert_eq(out, [2, 10, 25, 30])
  assert_eq(h.remove(h1), None)
  // Clear epoch invalidates previous handles even after new pushes
  let h6 = h.push(1)
  h.clear()
  let _ = h.push(2)
  assert_eq(h.remove(h6), None)
}

///|
test "IndexedHeap stress test with custom comparator" {
  let h : @heap.IndexedHeap[(Int32, Int32)] = @heap.IndexedHeap::by((a, b) => {
    a.0 < b.0 || (a.0 == b.0 && a.1 < b.1)
  })
  let handles : Array[@heap.Handle] = []
  for i in 0..<250 {
    let key = i * 73 % 199
    handles.push(h.push((key, i)))
  }
  // Remove every third element
  for i in 0..<250 {
    if i % 3 == 0 {
      assert_true(h.remove(handles[i]) is Some(_))
    } else if i % 5 == 0 {
      let updated_key = i * 17 % 101
      assert_true(h.update(handles[i], (updated_key, i)) is Some(_))
    }
  }
  let mut prev : (Int32, Int32)? = None
  while h.pop() is Some((_, cur)) {
    if prev is Some(p) {
      assert_true(p.0 < cur.0 || (p.0 == cur.0 && p.1 < cur.1))
    }
    prev = Some(cur)
  }
}
