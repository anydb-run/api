///|
/// Nginx Smooth Weighted Round-Robin (SWRR) scheduler with O(1) unit-weight fast path.
pub struct Swrr {
  priv weights : Array[Int32]
  priv current : Array[Int64]
  priv all_unit_weight : Bool
  priv mut rr_cursor : Int32
}

///|
/// Create a `Swrr` scheduler from positive node weights (`w >= 1`).
pub fn Swrr::Swrr(weights : Array[Int32]) -> Swrr raise LbError {
  if weights.is_empty() {
    raise InvalidWeights("Swrr requires at least one weight")
  }
  let mut all_unit = true
  let norm : Array[Int32] = Array(capacity=weights.length())
  let cur : Array[Int64] = Array(capacity=weights.length())
  for w in weights {
    if w < 1 {
      raise InvalidWeights("Swrr weight must be >= 1, got \{w}")
    }
    if w != 1 {
      all_unit = false
    }
    norm.push(w)
    cur.push(0L)
  }
  { weights: norm, current: cur, all_unit_weight: all_unit, rr_cursor: 0, }
}

///|
/// Returns `true` when every node has weight `1`.
pub fn Swrr::is_all_unit_weight(self : Swrr) -> Bool {
  self.all_unit_weight
}

///|
/// Reset accumulated dynamic weights and the unit-weight cursor.
pub fn Swrr::reset(self : Swrr) -> Unit {
  for i in 0..<self.current.length() {
    self.current[i] = 0L
  }
  self.rr_cursor = 0
}

///|
/// Select the next node index, optionally filtered by `eligible(idx)`.
pub fn Swrr::next(self : Swrr, eligible? : (Int32) -> Bool) -> Int32? {
  let n = self.weights.length()
  if self.all_unit_weight {
    match eligible {
      None => {
        let winner = self.rr_cursor % n
        self.rr_cursor = (winner + 1) % n
        return Some(winner)
      }
      Some(pred) => {
        for offset in 0..<n {
          let idx = (self.rr_cursor + offset) % n
          if pred(idx) {
            self.rr_cursor = (idx + 1) % n
            return Some(idx)
          }
        }
        return None
      }
    }
  }
  let mut total = 0L
  let mut best = -1
  for idx in 0..<n {
    let ok = match eligible {
      Some(pred) => pred(idx)
      None => true
    }
    if ok {
      let w = self.weights[idx].to_int64()
      total += w
      self.current[idx] += w
      if best < 0 || self.current[idx] > self.current[best] {
        best = idx
      }
    }
  }
  if best < 0 {
    return None
  }
  self.current[best] -= total
  Some(best)
}

///|
/// Order `indices[start..<end]` in place using SWRR: the winning node is placed at `start`
/// and remaining nodes follow in descending current-weight order for failover attempts.
pub fn Swrr::order_subset(
  self : Swrr,
  indices : Array[Int32],
  start~ : Int32 = 0,
  end? : Int32,
) -> Unit {
  let lo = if start < 0 { 0 } else { start }
  let stop = match end {
    Some(e) => if e > indices.length() { indices.length() } else { e }
    None => indices.length()
  }
  let count = stop - lo
  if count <= 1 {
    if count == 1 && self.all_unit_weight {
      self.rr_cursor = (indices[lo] + 1) % self.weights.length()
    }
    return
  }
  if self.all_unit_weight {
    let mut win_pos = lo
    for i in lo..<stop {
      if indices[i] >= self.rr_cursor {
        win_pos = i
        break
      }
    }
    if win_pos != lo {
      let tmp : Array[Int32] = Array(capacity=count)
      for i in win_pos..<stop {
        tmp.push(indices[i])
      }
      for i in lo..<win_pos {
        tmp.push(indices[i])
      }
      for k in 0..<count {
        indices[lo + k] = tmp[k]
      }
    }
    self.rr_cursor = (indices[lo] + 1) % self.weights.length()
    return
  }
  let mut total_weight = 0L
  let mut best_pos = lo
  for i in lo..<stop {
    let idx = indices[i]
    let w = self.weights[idx].to_int64()
    total_weight += w
    self.current[idx] += w
    if self.current[idx] > self.current[indices[best_pos]] {
      best_pos = i
    }
  }
  let winner_idx = indices[best_pos]
  self.current[winner_idx] -= total_weight
  if best_pos != lo {
    indices[best_pos] = indices[lo]
    indices[lo] = winner_idx
  }
  let tail_start = lo + 1
  let tail_len = stop - tail_start
  if tail_len <= 16 {
    for i in (tail_start + 1)..<stop {
      let key = indices[i]
      let key_w = self.current[key]
      let mut j = i - 1
      while j >= tail_start && self.current[indices[j]] < key_w {
        indices[j + 1] = indices[j]
        j -= 1
      }
      indices[j + 1] = key
    }
  } else {
    let tmp = Array::makei(tail_len, k => indices[tail_start + k])
    tmp.sort_by((a, b) => {
      let ca = self.current[a]
      let cb = self.current[b]
      if ca > cb {
        -1
      } else if ca < cb {
        1
      } else {
        0
      }
    })
    for k in 0..<tail_len {
      indices[tail_start + k] = tmp[k]
    }
  }
}
