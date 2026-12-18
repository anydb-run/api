///|
fn setting_integer(src : Bytes, off : Int32) -> (Int64, Int32) raise {
  guard off < src.length() else { fail("missing setting") }
  let head = src[off].to_int()
  let end = off + (1 << (head >> 6))
  guard end <= src.length() else { fail("truncated setting") }
  let mut n = (head & 63).to_int64()
  for i in (off + 1)..<end {
    n = (n << 8) | src[i].to_int64()
  }
  (n, end)
}

///|
fn validate_settings(data : Bytes) -> Unit raise {
  let seen : Map[Int64, Bool] = Map([])
  let mut pos = 0
  while pos < data.length() {
    let (id, offset) = setting_integer(data, pos)
    guard !(id is (2L | 3L | 4L | 5L)) && !seen.contains(id) else {
      fail("invalid HTTP/3 setting")
    }
    seen[id] = true
    let (_, end) = setting_integer(data, offset)
    pos = end
  }
}

///|
async fn Reader::control(self : Reader, budget : Budget) -> Unit {
  let typ = self.integer()
  if typ == 1L {
    fail("unexpected client push stream")
  }
  if !(typ is (0L | 2L | 3L)) {
    return
  }
  let mask = 1 << typ.to_int()
  guard (budget.critical & mask) == 0 else { fail("duplicate critical stream") }
  budget.critical = budget.critical | mask
  if typ == 0L {
    guard self.integer() == 4L else { fail("missing SETTINGS") }
    let len = self.integer()
    guard len <= 4096L else { fail("SETTINGS limit") }
    let settings = Buffer()
    self.take(len.to_int(), Some(settings))
    validate_settings(settings.to_bytes())
    while self.ready() {
      let kind = self.integer()
      guard !(kind is (0L | 1L | 2L | 4L | 5L | 6L | 8L | 9L)) else {
        fail("invalid control frame")
      }
      let len = self.integer()
      guard len <= 4096L else { fail("control frame limit") }
      self.take(len.to_int(), None)
    }
  } else {
    // Neither direction uses a dynamic table. The only encoder instruction
    // accepted here is Set Dynamic Table Capacity to zero.
    while self.ready() {
      guard typ == 2L && self.byte() == 32 else {
        fail("unexpected QPACK instruction")
      }
    }
  }
  fail("critical stream closed")
}
