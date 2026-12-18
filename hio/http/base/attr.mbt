///|
priv struct AttrSeq {
  mut next : Int32
}

///|
let attr_seq : AttrSeq = { next: 0, }

///|
/// Typed key for heterogeneous values stored in `AttrMap` without `unsafe`.
pub struct AttrKey[T] {
  priv id : Int32
  priv mut slot : T?
}

///|
/// Allocate a fresh typed attribute key.
pub fn[T] AttrKey::AttrKey() -> AttrKey[T] {
  let id = attr_seq.next
  attr_seq.next = id + 1
  { id, slot: None, }
}

///|
/// Per-request heterogeneous attribute container backed by a lazily allocated small array.
pub struct AttrMap {
  priv mut items : Array[(Int32, () -> Unit)]?
}

///|
/// Create an empty `AttrMap` without eagerly allocating storage.
pub fn AttrMap::AttrMap() -> AttrMap {
  { items: None, }
}

///|
/// Store or overwrite a typed attribute value in this map.
pub fn[T] AttrMap::set(self : AttrMap, key : AttrKey[T], value : T) -> Unit {
  let loader = () => key.slot = Some(value)
  match self.items {
    None => self.items = Some([(key.id, loader)])
    Some(arr) => {
      for i in 0..<arr.length() {
        if arr.unsafe_get(i).0 == key.id {
          arr[i] = (key.id, loader)
          return
        }
      }
      arr.push((key.id, loader))
    }
  }
}

///|
/// Retrieve a typed attribute value from this map if present.
pub fn[T] AttrMap::get(self : AttrMap, key : AttrKey[T]) -> T? {
  match self.items {
    None => None
    Some(arr) => {
      for i in 0..<arr.length() {
        let pair = arr.unsafe_get(i)
        if pair.0 == key.id {
          key.slot = None
          (pair.1)()
          let out = key.slot
          key.slot = None
          return out
        }
      }
      None
    }
  }
}

///|
/// Check whether `key` has been set in this map.
pub fn[T] AttrMap::has(self : AttrMap, key : AttrKey[T]) -> Bool {
  match self.items {
    None => false
    Some(arr) => {
      for i in 0..<arr.length() {
        if arr.unsafe_get(i).0 == key.id {
          return true
        }
      }
      false
    }
  }
}

///|
/// Remove `key` from this map if present.
pub fn[T] AttrMap::remove(self : AttrMap, key : AttrKey[T]) -> Unit {
  if self.items is Some(arr) {
    for i in 0..<arr.length() {
      if arr.unsafe_get(i).0 == key.id {
        let last = arr.pop().unwrap()
        if i < arr.length() {
          arr[i] = last
        }
        return
      }
    }
  }
}
