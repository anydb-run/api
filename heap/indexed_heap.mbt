///|
/// Handle to an entry stored inside an `IndexedHeap`.
/// Carries slot generation and heap epoch so stale handles never alias new entries.
#derive(Eq, Debug)
pub struct Handle {
  priv slot : Int32
  priv gen : Int32
  priv epoch : Int32
}

///|
priv struct IndexedSlot[T] {
  mut val : T?
  mut heap_pos : Int32
  mut gen : Int32
}

///|
/// Indexed binary min-heap supporting O(log N) `push`, `pop`, eager `remove`, and `update`.
/// Eliminates tombstone buildup in timeout schedulers and clears removed slots for GC.
pub struct IndexedHeap[T] {
  priv slots : Array[IndexedSlot[T]]
  priv heap : Array[Int32]
  priv free : Array[Int32]
  priv less : (T, T) -> Bool
  priv mut epoch : Int32
}

///|
/// Create an empty `IndexedHeap` ordered by `Compare::compare`.
pub fn[T : Compare] IndexedHeap::IndexedHeap(
  capacity~ : Int32 = 0,
) -> IndexedHeap[T] {
  IndexedHeap::by((a, b) => a < b, capacity~)
}

///|
/// Create an empty `IndexedHeap` with a custom strict weak ordering `less(a, b)`.
pub fn[T] IndexedHeap::by(
  less : (T, T) -> Bool,
  capacity~ : Int32 = 0,
) -> IndexedHeap[T] {
  {
    slots: if capacity > 0 {
      Array(capacity~)
    } else {
      []
    },
    heap: if capacity > 0 {
      Array(capacity~)
    } else {
      []
    },
    free: [],
    less,
    epoch: 0,
  }
}

///|
/// Return the number of elements in the heap.
#inline
pub fn[T] IndexedHeap::length(self : IndexedHeap[T]) -> Int32 {
  self.heap.length()
}

///|
/// Return whether the heap contains no elements.
#inline
pub fn[T] IndexedHeap::is_empty(self : IndexedHeap[T]) -> Bool {
  self.heap.is_empty()
}

///|
/// Remove all elements and invalidate all outstanding handles.
pub fn[T] IndexedHeap::clear(self : IndexedHeap[T]) -> Unit {
  self.slots.clear()
  self.heap.clear()
  self.free.clear()
  self.epoch += 1
}

///|
fn[T] IndexedHeap::is_valid(self : IndexedHeap[T], h : Handle) -> Bool {
  h.epoch == self.epoch &&
  h.slot >= 0 &&
  h.slot < self.slots.length() &&
  self.slots[h.slot].heap_pos >= 0 &&
  self.slots[h.slot].gen == h.gen
}

///|
/// Return whether `handle` refers to a live element in the heap.
pub fn[T] IndexedHeap::contains(self : IndexedHeap[T], handle : Handle) -> Bool {
  self.is_valid(handle)
}

///|
/// Return the value associated with `handle`, or `None` if invalid or removed.
pub fn[T] IndexedHeap::get(self : IndexedHeap[T], handle : Handle) -> T? {
  if self.is_valid(handle) {
    self.slots[handle.slot].val
  } else {
    None
  }
}

///|
/// Return the minimum element and its handle without removing it, or `None` if empty.
pub fn[T] IndexedHeap::peek(self : IndexedHeap[T]) -> (Handle, T)? {
  if self.heap.is_empty() {
    return None
  }
  let slot_id = self.heap[0]
  let entry = self.slots[slot_id]
  match entry.val {
    Some(v) => Some(({ slot: slot_id, gen: entry.gen, epoch: self.epoch, }, v))
    None => None
  }
}

///|
fn[T] IndexedHeap::slot_val(self : IndexedHeap[T], slot_id : Int32) -> T {
  self.slots[slot_id].val.unwrap()
}

///|
fn[T] IndexedHeap::sift_up(self : IndexedHeap[T], start : Int32) -> Unit {
  let mut idx = start
  let slot_id = self.heap[idx]
  let val = self.slot_val(slot_id)
  while idx > 0 {
    let parent = (idx - 1) >> 1
    let p_slot = self.heap[parent]
    let p_val = self.slot_val(p_slot)
    if (self.less)(val, p_val) {
      self.heap[idx] = p_slot
      self.slots[p_slot].heap_pos = idx
      idx = parent
    } else {
      break
    }
  }
  if idx != start {
    self.heap[idx] = slot_id
    self.slots[slot_id].heap_pos = idx
  }
}

///|
fn[T] IndexedHeap::sift_down(self : IndexedHeap[T], start : Int32) -> Unit {
  let n = self.heap.length()
  if start >= n {
    return
  }
  let mut idx = start
  let slot_id = self.heap[idx]
  let val = self.slot_val(slot_id)
  let half = n >> 1
  while idx < half {
    let left = (idx << 1) + 1
    let right = left + 1
    let mut best = left
    let mut best_slot = self.heap[left]
    let mut best_val = self.slot_val(best_slot)
    if right < n {
      let r_slot = self.heap[right]
      let r_val = self.slot_val(r_slot)
      if (self.less)(r_val, best_val) {
        best = right
        best_slot = r_slot
        best_val = r_val
      }
    }
    if (self.less)(best_val, val) {
      self.heap[idx] = best_slot
      self.slots[best_slot].heap_pos = idx
      idx = best
    } else {
      break
    }
  }
  if idx != start {
    self.heap[idx] = slot_id
    self.slots[slot_id].heap_pos = idx
  }
}

///|
/// Insert `val` into the indexed heap and return an opaque `Handle` for O(log N) remove/update.
pub fn[T] IndexedHeap::push(self : IndexedHeap[T], val : T) -> Handle {
  let pos = self.heap.length()
  let (slot_id, gen) = match self.free.pop() {
    Some(id) => {
      let s = self.slots[id]
      s.val = Some(val)
      s.heap_pos = pos
      s.gen += 1
      (id, s.gen)
    }
    None => {
      let id = self.slots.length()
      self.slots.push({ val: Some(val), heap_pos: pos, gen: 1, })
      (id, 1)
    }
  }
  self.heap.push(slot_id)
  self.sift_up(pos)
  { slot: slot_id, gen, epoch: self.epoch, }
}

///|
fn[T] IndexedHeap::unlink_at(
  self : IndexedHeap[T],
  pos : Int32,
) -> (Handle, T)? {
  let n = self.heap.length()
  if pos < 0 || pos >= n {
    return None
  }
  let slot_id = self.heap[pos]
  let entry = self.slots[slot_id]
  let old_val = entry.val
  let gen = entry.gen
  let last_slot = self.heap.pop().unwrap()
  if pos < self.heap.length() {
    self.heap[pos] = last_slot
    self.slots[last_slot].heap_pos = pos
    self.sift_down(pos)
    // If sift_down didn't move last_slot down, check whether it needs to bubble up.
    if self.heap[pos] == last_slot {
      self.sift_up(pos)
    }
  }
  entry.val = None
  entry.heap_pos = -1
  entry.gen += 1
  self.free.push(slot_id)
  match old_val {
    Some(v) => Some(({ slot: slot_id, gen, epoch: self.epoch, }, v))
    None => None
  }
}

///|
/// Remove and return `(handle, min_value)` in O(log N) time, or `None` if empty.
pub fn[T] IndexedHeap::pop(self : IndexedHeap[T]) -> (Handle, T)? {
  if self.heap.is_empty() {
    return None
  }
  self.unlink_at(0)
}

///|
/// Eagerly remove the entry identified by `handle` in O(log N) time.
/// Returns `None` if the handle is already removed or stale.
pub fn[T] IndexedHeap::remove(self : IndexedHeap[T], handle : Handle) -> T? {
  if !self.is_valid(handle) {
    return None
  }
  let pos = self.slots[handle.slot].heap_pos
  match self.unlink_at(pos) {
    Some((_, v)) => Some(v)
    None => None
  }
}

///|
/// Update the value stored at `handle` in O(log N) time and return the previous value.
/// Returns `None` if the handle is no longer active.
pub fn[T] IndexedHeap::update(
  self : IndexedHeap[T],
  handle : Handle,
  val : T,
) -> T? {
  if !self.is_valid(handle) {
    return None
  }
  let entry = self.slots[handle.slot]
  let old = entry.val
  let pos = entry.heap_pos
  entry.val = Some(val)
  self.sift_down(pos)
  if entry.heap_pos == pos {
    self.sift_up(pos)
  }
  old
}
