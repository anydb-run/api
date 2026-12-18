///|
/// Shared by all requests of a connection. Charge retained read_all data
/// until its handler returns, not every byte ever streamed on the connection.
pub struct BodyBudget {
  priv limit : Int32
  priv mut used : Int32
}

///|
pub fn BodyBudget::new(limit : Int32) -> BodyBudget {
  { limit, used: 0, }
}

///|
priv struct Input {
  budget : BodyBudget
  expected : Int32?
  pull : async () -> Bytes?
  mut received : Int32
  mut held : Int32
  mut ended : Bool
}

///|
impl @srv.BodyReader for Input with fn read_chunk(self) {
  if self.ended {
    return None
  }
  let data = (self.pull)() catch {
    @srv.HttpError::BodyTooLarge(_) as e => raise e
    @srv.HttpError::Closed => raise Closed
    @exec.TimeoutError => raise ReadTimeout
    _ => raise BadRequest("invalid request body")
  }
  guard !self.ended else { raise Closed }
  guard data is Some(chunk) else {
    if self.expected is Some(n) && n != self.received {
      raise BadRequest("short request body")
    }
    self.ended = true
    return None
  }
  if chunk.length() > self.budget.limit - self.received {
    raise BodyTooLarge(self.budget.limit)
  }
  self.received += chunk.length()
  if self.expected is Some(n) && self.received > n {
    raise BadRequest("long request body")
  }
  Some(chunk)
}

///|
impl @srv.BodyReader for Input with fn read_all(self, max_len~) {
  if self.expected is Some(n) && n - self.received > max_len {
    raise BodyTooLarge(max_len)
  }
  @srv.collect_body(self, max_len~, reserve=n => {
    if n > self.budget.limit - self.budget.used {
      raise BodyTooLarge(self.budget.limit)
    }
    self.held += n
    self.budget.used += n
  })
}
