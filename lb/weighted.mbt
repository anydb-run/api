///|
/// Uniform Fisher-Yates shuffle over `indices[start..<end]`.
/// `rand_int(limit)` must return an integer in `0..<limit`.
pub fn uniform_shuffle(
  indices : Array[Int32],
  rand_int : (Int32) -> Int32,
  start~ : Int32 = 0,
  end? : Int32,
) -> Unit {
  let lo = if start < 0 { 0 } else { start }
  let stop = match end {
    Some(e) => if e > indices.length() { indices.length() } else { e }
    None => indices.length()
  }
  if stop - lo <= 1 {
    return
  }
  for i in lo..<(stop - 1) {
    let span = stop - i
    let j = i + rand_int(span)
    if j != i {
      let tmp = indices[i]
      indices[i] = indices[j]
      indices[j] = tmp
    }
  }
}

///|
/// Weighted sampling without replacement over `indices[start..<end]`.
/// `rand_int64(limit)` must return an integer in `0..<limit`.
pub fn weighted_shuffle(
  indices : Array[Int32],
  weight_of : (Int32) -> Int32,
  rand_int64 : (Int64) -> Int64,
  start~ : Int32 = 0,
  end? : Int32,
) -> Unit {
  let lo = if start < 0 { 0 } else { start }
  let stop = match end {
    Some(e) => if e > indices.length() { indices.length() } else { e }
    None => indices.length()
  }
  if stop - lo <= 1 {
    return
  }
  let mut total = 0L
  for i in lo..<stop {
    let w = weight_of(indices[i]).to_int64()
    if w > 0L {
      total += w
    }
  }
  for i in lo..<(stop - 1) {
    if total <= 0L {
      break
    }
    let pick = rand_int64(total)
    let mut acc = 0L
    let mut chosen = i
    let mut chosen_w = 0L
    for j in i..<stop {
      let w = weight_of(indices[j]).to_int64()
      if w > 0L {
        acc += w
        if pick < acc {
          chosen = j
          chosen_w = w
          break
        }
      }
    }
    let chosen_idx = indices[chosen]
    indices[chosen] = indices[i]
    indices[i] = chosen_idx
    if chosen_w > 0L {
      total -= chosen_w
    }
  }
}
