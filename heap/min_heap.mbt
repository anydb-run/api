///|
/// Binary min-heap priority queue with hole-sifting and O(N) Floyd heapify.
pub struct MinHeap[T] {
  priv items : Array[T]
  priv less : (T, T) -> Bool
}

///|
/// Create an empty `MinHeap` ordered by `Compare::compare`.
pub fn[T : Compare] MinHeap::MinHeap(capacity~ : Int32 = 0) -> MinHeap[T] {
  let items = if capacity > 0 { Array(capacity~) } else { [] }
  { items, less: (a, b) => a < b, }
}

///|
/// Create an empty `MinHeap` with a custom strict weak ordering `less(a, b)`.
pub fn[T] MinHeap::by(
  less : (T, T) -> Bool,
  capacity~ : Int32 = 0,
) -> MinHeap[T] {
  let items = if capacity > 0 { Array(capacity~) } else { [] }
  { items, less, }
}

///|
/// Build a `MinHeap` from `items` in O(N) time using Floyd's bottom-up heapify.
pub fn[T : Compare] MinHeap::from_array(items : Array[T]) -> MinHeap[T] {
  MinHeap::from_array_by(items, (a, b) => a < b)
}

///|
/// Build a `MinHeap` from `items` in O(N) time using custom comparator `less`.
pub fn[T] MinHeap::from_array_by(
  items : Array[T],
  less : (T, T) -> Bool,
) -> MinHeap[T] {
  let copy = items.copy()
  let h : MinHeap[T] = { items: copy, less, }
  let n = h.items.length()
  let mut i = n / 2 - 1
  while i >= 0 {
    h.sift_down(i)
    i -= 1
  }
  h
}

///|
/// Return the number of elements in the heap.
#inline
pub fn[T] MinHeap::length(self : MinHeap[T]) -> Int32 {
  self.items.length()
}

///|
/// Return whether the heap contains no elements.
#inline
pub fn[T] MinHeap::is_empty(self : MinHeap[T]) -> Bool {
  self.items.is_empty()
}

///|
/// Remove all elements from the heap.
pub fn[T] MinHeap::clear(self : MinHeap[T]) -> Unit {
  self.items.clear()
}

///|
/// Return the minimum element without removing it, or `None` if empty.
pub fn[T] MinHeap::peek(self : MinHeap[T]) -> T? {
  if self.items.is_empty() {
    None
  } else {
    Some(self.items[0])
  }
}

///|
fn[T] MinHeap::sift_up(self : MinHeap[T], start : Int32) -> Unit {
  let mut idx = start
  let item = self.items[idx]
  while idx > 0 {
    let parent = (idx - 1) >> 1
    let pval = self.items[parent]
    if (self.less)(item, pval) {
      self.items[idx] = pval
      idx = parent
    } else {
      break
    }
  }
  if idx != start {
    self.items[idx] = item
  }
}

///|
fn[T] MinHeap::sift_down(self : MinHeap[T], start : Int32) -> Unit {
  let n = self.items.length()
  if start >= n {
    return
  }
  let mut idx = start
  let item = self.items[idx]
  let half = n >> 1
  while idx < half {
    let left = (idx << 1) + 1
    let right = left + 1
    let mut best = left
    let mut best_val = self.items[left]
    if right < n {
      let rval = self.items[right]
      if (self.less)(rval, best_val) {
        best = right
        best_val = rval
      }
    }
    if (self.less)(best_val, item) {
      self.items[idx] = best_val
      idx = best
    } else {
      break
    }
  }
  if idx != start {
    self.items[idx] = item
  }
}

///|
/// Push `val` into the heap in O(log N) amortized time.
pub fn[T] MinHeap::push(self : MinHeap[T], val : T) -> Unit {
  let idx = self.items.length()
  self.items.push(val)
  self.sift_up(idx)
}

///|
/// Remove and return the minimum element in O(log N) time, or `None` if empty.
pub fn[T] MinHeap::pop(self : MinHeap[T]) -> T? {
  let n = self.items.length()
  if n == 0 {
    return None
  }
  let top = self.items[0]
  let last = self.items.pop().unwrap()
  if !self.items.is_empty() {
    self.items[0] = last
    self.sift_down(0)
  }
  Some(top)
}

///|
/// Replace the minimum element with `val` in a single O(log N) sift-down and return
/// the previous minimum. If the heap is empty, pushes `val` and returns `None`.
pub fn[T] MinHeap::replace_top(self : MinHeap[T], val : T) -> T? {
  if self.items.is_empty() {
    self.items.push(val)
    return None
  }
  let top = self.items[0]
  self.items[0] = val
  self.sift_down(0)
  Some(top)
}
