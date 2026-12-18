///|
/// Default maximum number of calls in one RPC batch.
pub const DEFAULT_BATCH_LIMIT : Int32 = 64

///|
/// Default maximum byte length of one encoded call argument or extension payload (1 MiB).
pub const DEFAULT_MAX_ARG_LEN : Int32 = 1024 * 1024

///|
/// Default maximum total byte length of all arguments and extension payloads in a batch (16 MiB).
pub const DEFAULT_MAX_BODY_LEN : Int32 = 16 * 1024 * 1024

///|
/// Wire extension tag byte for `ExtraKind::CaptchaAnswer`.
pub const EXTRA_CAPTCHA_ANSWER : Byte = b'\x01'

///|
/// Assigned request extension tags.
#derive(Eq, Debug)
pub(all) enum ExtraKind {
  CaptchaAnswer
}

///|
/// Return the wire tag byte for this `ExtraKind`.
pub fn ExtraKind::to_byte(self : ExtraKind) -> Byte {
  match self {
    CaptchaAnswer => EXTRA_CAPTCHA_ANSWER
  }
}

///|
/// A single batch extension carrying a nonzero `kind` byte and raw payload.
#icode._
#derive(Eq, Debug)
pub(all) struct CallExtra {
  kind : Byte
  data : Bytes
}

///|
/// Create a `CallExtra` with a known `ExtraKind` tag and payload bytes.
pub fn CallExtra::CallExtra(kind : ExtraKind, data : Bytes) -> CallExtra {
  { kind: kind.to_byte(), data, }
}

///|
/// Batched `PUT` request payload containing parallel call vectors and extensions.
#icode._
#derive(Eq, Debug)
pub(all) struct CallLi {
  id_li : Array[UInt32]
  uri_li : Array[String]
  arg_li : Array[Bytes]
  extra_li : Array[CallExtra]
}

///|
/// Construct a `CallLi` batch payload.
pub fn CallLi::CallLi(
  id_li : Array[UInt32],
  uri_li : Array[String],
  arg_li : Array[Bytes],
  extra_li~ : Array[CallExtra] = [],
) -> CallLi {
  { id_li, uri_li, arg_li, extra_li, }
}

///|
/// Validate `CallLi` invariants and size limits against batch policy.
/// Returns `None` if valid, or the wire `State` (`ArgsInvalid` / `BatchLimit`) on violation.
pub fn CallLi::check(
  self : CallLi,
  batch_limit~ : Int32 = DEFAULT_BATCH_LIMIT,
  max_arg_len~ : Int32 = DEFAULT_MAX_ARG_LEN,
  max_body_len~ : Int32 = DEFAULT_MAX_BODY_LEN,
) -> State? {
  let cnt = self.id_li.length()
  if cnt == 0 || self.uri_li.length() != cnt || self.arg_li.length() != cnt {
    return Some(ArgsInvalid)
  }
  if cnt > batch_limit {
    return Some(BatchLimit)
  }
  for uri in self.uri_li {
    if uri.is_empty() {
      return Some(ArgsInvalid)
    }
  }
  if cnt <= 16 {
    for i in 0..<cnt {
      let id = self.id_li.unsafe_get(i)
      if id == 0U {
        return Some(ArgsInvalid)
      }
      for j in 0..<i {
        if self.id_li.unsafe_get(j) == id {
          return Some(ArgsInvalid)
        }
      }
    }
  } else {
    let seen_ids : Map[UInt32, Unit] = Map([], capacity=cnt)
    for id in self.id_li {
      if id == 0U || seen_ids.contains(id) {
        return Some(ArgsInvalid)
      }
      seen_ids[id] = ()
    }
  }
  let mut left = max_body_len
  for arg in self.arg_li {
    let n = arg.length()
    if n > max_arg_len || n > left {
      return Some(BatchLimit)
    }
    left -= n
  }
  if !self.extra_li.is_empty() {
    let seen_extra = FixedArray::make(256, false)
    seen_extra[0] = true
    for extra in self.extra_li {
      let kind_idx = extra.kind.to_int()
      if seen_extra[kind_idx] {
        return Some(ArgsInvalid)
      }
      seen_extra[kind_idx] = true
      let n = extra.data.length()
      if n > max_arg_len || n > left {
        return Some(BatchLimit)
      }
      left -= n
      if extra.kind == EXTRA_CAPTCHA_ANSWER && (n == 0 || cnt != 1) {
        return Some(ArgsInvalid)
      }
    }
  }
  None
}
